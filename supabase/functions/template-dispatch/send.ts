import { WHATSAPP_API_VERSION } from "../_shared/whatsapp.ts";

import { checkMedia, components, headerSchema } from "./parts.ts";
export type Job = {
  sender: string;
  recipient: string;
  name: string;
  language: string;
  variables: Record<string, string>;
  token: string | null;
  org: string;
};
export async function send(
  job: Job,
  id: string,
  fallback: string,
  post = fetch,
  hosts = "{}",
) {
  const token = job.token || fallback;
  if (!token || !/^\d+$/.test(job.sender)) {
    return { result: "rejected", mid: null };
  }
  let parts;
  try {
    parts = components(job.variables);
    if (
      job.variables._header &&
      !await checkMedia(
        headerSchema.parse(JSON.parse(job.variables._header)),
        job.org,
        job.sender,
        token,
        hosts,
        post,
      )
    ) {
      return { result: "rejected", mid: null };
    }
  } catch {
    // No /messages call was attempted, so release rather than hold the credit.
    return { result: "rejected", mid: null };
  }
  try {
    const res = await post(
      "https://graph.facebook.com/" + WHATSAPP_API_VERSION + "/" + job.sender +
        "/messages",
      {
        method: "POST",
        redirect: "error",
        signal: AbortSignal.timeout(12000),
        headers: {
          Authorization: "Bearer " + token,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          messaging_product: "whatsapp",
          to: job.recipient.slice(1),
          type: "template",
          biz_opaque_callback_data: "devapi:" + id,
          template: {
            name: job.name,
            language: { code: job.language },
            ...(parts.length ? { components: parts } : {}),
          },
        }),
      },
    );
    const body = await res.json();
    const mid = body?.messages?.[0]?.id;
    if (res.ok && typeof mid === "string" && mid.trim() && mid.length <= 512) {
      return { result: "accepted", mid };
    }
    if (
      [400, 401, 403, 404, 422].includes(res.status) &&
      Number.isInteger(body?.error?.code) && !body.error.is_transient
    ) return { result: "rejected", mid: null };
  } catch {
    /* Transport failures cannot prove that Meta did not accept the send. */
  }
  return { result: "uncertain", mid: null };
}
