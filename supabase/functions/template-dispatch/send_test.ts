import { pack } from "./parts.ts";
import { send } from "./send.ts";
const job = {
  org: "demo",
  sender: "123",
  recipient: "+12025550101",
  name: "test",
  token: "test",
  language: "en",
  variables: { "2": "B", "1": "A" },
};
Deno.test("approved payload and correlation", async () => {
  let body = "";
  const result = await send(job, "id", "", (_, init) => {
    body = String(init?.body);
    return Promise.resolve(Response.json({ messages: [{ id: "mid" }] }));
  });
  const b = JSON.parse(body);
  if (
    result.mid !== "mid" || b.biz_opaque_callback_data !== "devapi:id" ||
    b.template.components[0].parameters[0].text !== "A" ||
    b.to !== "12025550101"
  ) throw Error("bad payload");
});
Deno.test("no retries on ambiguous outcomes", async () => {
  for (const status of [400, 429, 500, 200, 0]) {
    let calls = 0;
    const result = await send(job, "id", "", () => {
      calls++;
      if (!status) throw Error("timeout");
      return Promise.resolve(Response.json({ error: { code: 1 } }, { status }));
    });
    if (
      result.result !== (status === 400 ? "rejected" : "uncertain") ||
      calls !== 1
    ) throw Error("unexpected classification");
  }
});
Deno.test("dispatch rechecks sender media before posting and never posts inaccessible media", async () => {
  for (const allowed of [true, false]) {
    const calls: string[] = [];
    const outcome = await send(
      {
        ...job,
        variables: pack({ "1": "item" }, { type: "document", id: "555" }, {
          "0": { type: "quick_reply", payload: "ok" },
        }),
      },
      "id",
      "",
      (url, init) => {
        calls.push(String(url));
        if (calls.length === 1) {
          return Promise.resolve(
            Response.json({
              id: "555",
              mime_type: "application/pdf",
              file_size: 100,
            }, { status: allowed ? 200 : 403 }),
          );
        }
        const b = JSON.parse(String(init?.body));
        if (
          !String(url).endsWith("/messages") ||
          b.template.components[0].parameters[0].document.id !== "555" ||
          b.template.components[2].parameters[0].payload !== "ok"
        ) throw Error("wrong components");
        return Promise.resolve(
          Response.json({ messages: [{ id: "message1" }] }),
        );
      },
    );
    if (
      calls.length !== (allowed ? 2 : 1) ||
      outcome.result !== (allowed ? "accepted" : "rejected")
    ) throw Error("wrong result");
  }
});
