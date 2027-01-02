import { WHATSAPP_API_VERSION } from "../_shared/whatsapp.ts";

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
) {
  const token = job.token || fallback;
  if (!token || !/^\d+$/.test(job.sender)) {
    return { result: "rejected", mid: null };
  }
  const parameters = Object.keys(job.variables).sort((a, b) =>
    Number(a) - Number(b)
  ).map((k) => ({ type: "text", text: job.variables[k] }));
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
            ...(parameters.length
              ? { components: [{ type: "body", parameters }] }
              : {}),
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
