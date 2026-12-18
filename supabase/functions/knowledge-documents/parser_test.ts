import { strict as assert } from "node:assert";
import { strToU8, zipSync } from "npm:fflate@0.8.2";
import { extractDocument } from "./parser.ts";
export function samplePDF() {
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    "<< /Length 54 >>\nstream\nBT /F1 12 Tf 30 250 Td (Shop hours: 11 AM to 7 PM) Tj ET\nendstream",
  ];
  let text = "%PDF-1.4\n";
  const offsets = [0];
  objects.forEach((o, i) => {
    offsets.push(text.length);
    text += (i + 1) + " 0 obj\n" + o + "\nendobj\n";
  });
  const start = text.length;
  text += "xref\n0 6\n0000000000 65535 f \n" +
    offsets.slice(1).map((n) => String(n).padStart(10, "0") + " 00000 n \n")
      .join("");
  text += "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n" + start + "\n%%EOF";
  return strToU8(text);
}
Deno.test("extract text, Markdown, DOCX and text-based PDF with source labels and no provider", async () => {
  const start = performance.now();
  for (const extension of ["txt", "md"]) {
    const parts = await extractDocument(
      strToU8("Opening hours\n\n11 AM to 7 PM"),
      extension,
    );
    assert.equal(parts.length, 1);
    assert.match(parts[0].label, /Section 1 – Section 2/);
  }
  const docx = zipSync({
    "word/document.xml": strToU8(
      "<w:document><w:body><w:p><w:r><w:t>Shop &amp; doctor hours</w:t></w:r></w:p></w:body></w:document>",
    ),
  });
  assert.equal(
    (await extractDocument(docx, "docx"))[0].text,
    "Shop & doctor hours",
  );
  const pdf = await extractDocument(samplePDF(), "pdf");
  assert.equal(pdf[0].label, "Page 1");
  assert.match(pdf[0].text, /11 AM to 7 PM/);
  console.log("Parser fixture wall ms", Math.round(performance.now() - start));
});
Deno.test("reject binary, unsupported, corrupt, empty, expansion bombs and overlong text", async () => {
  for (
    const [data, ext] of [
      [strToU8("not a pdf"), "pdf"],
      [new Uint8Array([0, 1]), "txt"],
      [strToU8("text"), "html"],
      [new Uint8Array([80, 75, 0]), "docx"],
      [strToU8(""), "txt"],
      [strToU8("x".repeat(200001)), "txt"],
      [zipSync({ "word/document.xml": strToU8("x".repeat(1000000)) }), "docx"],
    ] as const
  ) await assert.rejects(() => extractDocument(data, ext));
});
