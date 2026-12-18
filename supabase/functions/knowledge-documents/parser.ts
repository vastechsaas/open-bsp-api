import { getDocumentProxy } from "npm:unpdf@3.1.0";
import { unzipSync } from "npm:fflate@0.8.2";

export const MAX_BYTES = 10 * 1024 * 1024;
export const MAX_TEXT = 200000;
export type Section = { ordinal: number; label: string; text: string };
export class DocumentError extends Error {
  constructor(public code: string) {
    super(code);
  }
}
const fail = (code: string): never => {
  throw new DocumentError(code);
};
const clean = (text: string) =>
  text.replaceAll(String.fromCharCode(0), "").replace(/\r\n?/g, "\n").trim();
const decode = (data: Uint8Array) =>
  new TextDecoder("utf-8", { fatal: true }).decode(data);
function sections(parts: { label: string; text: string }[]): Section[] {
  if (parts.reduce((n, p) => n + p.text.length, 0) > MAX_TEXT) {
    fail("text_limit");
  }
  const result: Section[] = [];
  for (const part of parts) {
    const text = clean(part.text);
    for (let start = 0; start < text.length; start += 6000) {
      const piece = text.slice(start, start + 6000);
      const last = result[result.length - 1];
      if (last && last.text.length + piece.length + 2 <= 6000) {
        last.text += "\n\n" + piece;
        if (!last.label.endsWith(part.label)) {
          last.label = last.label.split(" – ")[0] + " – " + part.label;
        }
      } else {result.push({
          ordinal: result.length + 1,
          label: part.label,
          text: piece,
        });}
    }
  }
  if (!result.length) fail("no_readable_text");
  if (result.reduce((n, s) => n + s.text.length, 0) > MAX_TEXT) {
    fail("text_limit");
  }
  if (result.length > 50) fail("section_limit");
  return result;
}
function xmlText(xml: string) {
  return xml.replace(
    /&#x([0-9a-f]+);|&#(\d+);|&(amp|lt|gt|quot|apos);/gi,
    (_m, hex, decimal, name) =>
      hex || decimal
        ? String.fromCodePoint(
          Math.min(0x10ffff, Number.parseInt(hex || decimal, hex ? 16 : 10)),
        )
        : ({
          amp: "&",
          lt: "<",
          gt: ">",
          quot: '"',
          apos: "'",
        }[name.toLowerCase() as "amp"]),
  );
}
export async function extractDocument(
  data: Uint8Array,
  extension: string,
): Promise<Section[]> {
  if (!data.length || data.length > MAX_BYTES) fail("file_limit");
  try {
    if (extension === "pdf") {
      if (new TextDecoder().decode(data.subarray(0, 5)) !== "%PDF-") {
        fail("invalid_file");
      }
      const pdf = await getDocumentProxy(data, {
        verbosity: 0,
        useSystemFonts: false,
        disableFontFace: true,
        maxImageSize: 0,
        useWorkerFetch: false,
        isOffscreenCanvasSupported: false,
        isImageDecoderSupported: false,
      });
      try {
        if (pdf.numPages > 100) fail("page_limit");
        const parts = [];
        let length = 0;
        for (let i = 1; i <= pdf.numPages; i++) {
          const page = await pdf.getPage(i);
          const content = await page.getTextContent();
          const text = content.items.map((item) =>
            "str" in item ? item.str + (item.hasEOL ? "\n" : " ") : ""
          ).join("");
          length += text.length;
          if (length > MAX_TEXT) fail("text_limit");
          parts.push({ label: "Page " + i, text });
          page.cleanup();
        }
        return sections(parts);
      } finally {
        await pdf.loadingTask.destroy();
      }
    }
    if (extension === "docx") {
      if (data[0] !== 0x50 || data[1] !== 0x4b) fail("invalid_file");
      // Only inflate the main document, never images/macros/embedded resources.
      // Bound declared and actual expansion before processing untrusted XML.
      const files = unzipSync(data, {
        filter: (file) => {
          if (file.name !== "word/document.xml") return false;
          if (
            file.originalSize > 4 * 1024 * 1024 ||
            file.originalSize > Math.max(1024, file.size * 200)
          ) fail("expanded_limit");
          return true;
        },
      });
      const xmlBytes = files["word/document.xml"];
      if (!xmlBytes || xmlBytes.length > 4 * 1024 * 1024) fail("invalid_docx");
      const xml = decode(xmlBytes);
      if (/<!DOCTYPE|<!ENTITY/i.test(xml)) fail("invalid_docx");
      const paragraphs = [
        ...xml.matchAll(/<w:p(?:\s[^>]*)?>([\s\S]*?)<\/w:p>/g),
      ];
      return sections(paragraphs.map((p, i) => ({
        label: "Paragraph " + (i + 1),
        text: [...p[1].matchAll(/<w:t(?:\s[^>]*)?>([\s\S]*?)<\/w:t>/g)].map((
          t,
        ) => xmlText(t[1])).join(""),
      })));
    }
    if (!["txt", "md"].includes(extension)) fail("unsupported_file");
    const text = decode(data);
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (code < 9 || (code > 13 && code < 32)) fail("invalid_text");
    }
    return sections(
      text.split(/\n\s*\n/).map((text, i) => ({
        label: "Section " + (i + 1),
        text,
      })),
    );
  } catch (e) {
    if (e instanceof DocumentError) throw e;
    return fail(
      e instanceof Error && e.name === "PasswordException"
        ? "encrypted_pdf"
        : "invalid_file",
    );
  }
}
