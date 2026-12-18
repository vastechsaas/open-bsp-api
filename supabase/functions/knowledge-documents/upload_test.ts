import { strict as assert } from "node:assert";
import { handle } from "./index.ts";

Deno.test("stored duplicate upload proceeds to checksum confirmation without overwrite or a second token", async () => {
  const names = [
    "SUPABASE_URL",
    "SUPABASE_ANON_KEY",
    "SUPABASE_SERVICE_ROLE_KEY",
  ];
  const before = names.map((n) => Deno.env.get(n)), original = globalThis.fetch;
  const org = crypto.randomUUID(),
    version = crypto.randomUUID(),
    uid = crypto.randomUUID(),
    path = "organizations/" + org + "/knowledge/" + version + ".txt";
  const bytes = new TextEncoder().encode("Synthetic FAQ content");
  const sha = Array.from(
    new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
    (x) => x.toString(16).padStart(2, "0"),
  ).join("");
  let duplicate = true, signedCalls = 0, confirmed = false;
  try {
    Deno.env.set(names[0], "https://fixture.invalid");
    Deno.env.set(names[1], "fixture-anon");
    Deno.env.set(names[2], "fixture-service");
    globalThis.fetch = async (input, init) => {
      const req = new Request(input, init), u = new URL(req.url);
      if (u.pathname === "/auth/v1/user") {
        return Response.json({ id: uid, aud: "authenticated" });
      }
      if (u.pathname.endsWith("/rpc/require_knowledge_admin")) {
        return Response.json(null);
      }
      if (u.pathname.endsWith("/rpc/is_organization_active")) {
        return Response.json(true);
      }
      if (u.pathname.endsWith("/rpc/manage_knowledge_document")) {
        return Response.json({
          document: crypto.randomUUID(),
          version,
          path,
          state: "uploading",
          duplicate,
        });
      }
      if (u.pathname.includes("/object/upload/sign/")) {
        signedCalls++;
        return Response.json({
          statusCode: "409",
          error: "Duplicate",
          message: "The resource already exists",
        }, { status: 409 });
      }
      if (u.pathname.endsWith("/knowledge_document_versions")) {
        return Response.json({
          id: version,
          path,
          state: "uploading",
          bytes: bytes.length,
          sha256: sha,
        });
      }
      if (u.pathname.includes("/storage/v1/object/")) {
        assert.equal(req.method, "GET");
        return new Response(bytes);
      }
      if (u.pathname.endsWith("/rpc/knowledge_document_worker")) {
        const body = await req.json();
        assert.equal(body.p_action, "confirm");
        assert.equal(body.p_data.sha256, sha);
        confirmed = true;
        return Response.json({ ok: true });
      }
      throw Error("Unexpected fixture request");
    };
    const request = (action: string) =>
      new Request("https://fixture.invalid/functions/v1/knowledge-documents", {
        method: "POST",
        headers: {
          Authorization: "Bearer fixture-user",
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          org,
          action,
          version,
          payload: action === "upload"
            ? {
              title: "Fixture",
              extension: "txt",
              bytes: bytes.length,
              sha256: sha,
            }
            : {},
        }),
      });
    const repeated = await handle(request("upload"));
    assert.equal(repeated.status, 200);
    const result = await repeated.json();
    assert.equal(result.version, version);
    assert(!result.token);
    assert.equal(signedCalls, 1);
    assert.equal((await handle(request("confirm"))).status, 200);
    assert(confirmed);
    duplicate = false;
    assert.equal((await handle(request("upload"))).status, 503);
  } finally {
    globalThis.fetch = original;
    for (const [i, n] of names.entries()) {
      if (before[i] === undefined) Deno.env.delete(n);
      else Deno.env.set(n, before[i]!);
    }
  }
});
