import { z } from "zod";
import { WHATSAPP_API_VERSION } from "../_shared/whatsapp.ts";

const type = z.enum(["image", "video", "document"]);
export const headerSchema = z.union([
  z.strictObject({ type, id: z.string().regex(/^[1-9]\d{0,29}$/) }),
  z.strictObject({ type, link: z.string().max(900).url() }),
]);
export const buttonsSchema = z.record(
  z.string().regex(/^[0-9]$/),
  z.discriminatedUnion("type", [
    z.strictObject({
      type: z.literal("url"),
      suffix: z.string().regex(/^[A-Za-z0-9_-]{1,128}$/),
    }),
    z.strictObject({
      type: z.literal("quick_reply"),
      payload: z.string().trim().min(1).max(128).regex(/^\P{Cc}+$/u),
    }),
  ]),
);
type Header = z.infer<typeof headerSchema>;
type Buttons = z.infer<typeof buttonsSchema>;
export function pack(
  vars: Record<string, string>,
  header?: Header,
  buttons?: Buttons,
) {
  return {
    ...vars,
    ...(header ? { _header: JSON.stringify(header) } : {}),
    ...(buttons && Object.keys(buttons).length
      ? {
        _buttons: JSON.stringify(
          Object.fromEntries(Object.entries(buttons).sort()),
        ),
      }
      : {}),
  };
}
export function components(vars: Record<string, string>) {
  const parts: unknown[] = [];
  if (vars._header) {
    const h = headerSchema.parse(JSON.parse(vars._header));
    parts.push({
      type: "header",
      parameters: [{
        type: h.type,
        [h.type]: "id" in h ? { id: h.id } : { link: h.link },
      }],
    });
  }
  const body = Object.keys(vars).filter((k) => /^\d+$/.test(k)).sort((a, b) =>
    Number(a) - Number(b)
  ).map((k) => ({ type: "text", text: vars[k] }));
  if (body.length) parts.push({ type: "body", parameters: body });
  if (vars._buttons) {
    const buttons = buttonsSchema.parse(JSON.parse(vars._buttons));
    for (const [index, b] of Object.entries(buttons)) {
      parts.push({
        type: "button",
        sub_type: b.type,
        index,
        parameters: [
          b.type === "url"
            ? { type: "text", text: b.suffix }
            : { type: "payload", payload: b.payload },
        ],
      });
    }
  }
  return parts;
}

const limits = {
  image: { types: ["image/jpeg", "image/png"], max: 5 },
  video: { types: ["video/mp4"], max: 16 },
  document: { types: ["application/pdf"], max: 100 },
};
function valid(h: Header, mime: string, size: number) {
  const rule = limits[h.type];
  return rule.types.includes(mime) && Number.isSafeInteger(size) && size > 0 &&
    size <= rule.max * 1024 * 1024;
}

// Only operator-provisioned public CDN origins, never redirects or merchant-provided hosts.
export async function checkMedia(
  h: Header,
  org: string,
  sender: string,
  token: string,
  hosts: string,
  get = fetch,
) {
  const options = {
    signal: AbortSignal.timeout(5000),
    redirect: "error" as const,
  };
  if ("id" in h) {
    if (!token || !/^\d+$/.test(sender)) return false;
    const res = await get(
      "https://graph.facebook.com/" + WHATSAPP_API_VERSION + "/" + h.id +
        "?phone_number_id=" + sender,
      { ...options, headers: { Authorization: "Bearer " + token } },
    );
    if (!res.ok) {
      await res.body?.cancel();
      if (res.status === 429 || res.status >= 500) {
        throw Error("media unavailable");
      }
      return false;
    }
    const m = await res.json();
    return m.id === h.id && valid(h, m.mime_type, Number(m.file_size));
  }
  const u = new URL(h.link);
  const allowed = JSON.parse(hosts || "{}")[org];
  if (
    u.protocol !== "https:" || u.port || u.username || u.password || u.hash ||
    !/^[a-z0-9.-]+\.[a-z]{2,}$/.test(u.hostname) ||
    u.hostname.endsWith(".local") ||
    !Array.isArray(allowed) || !allowed.includes(u.hostname)
  ) return false;
  const res = await get(u, { ...options, method: "HEAD" });
  await res.body?.cancel();
  if (res.status === 429 || res.status >= 500) throw Error("media unavailable");
  return res.status === 200 &&
    valid(
      h,
      res.headers.get("content-type")?.split(";")[0].trim().toLowerCase() || "",
      Number(res.headers.get("content-length")),
    );
}
