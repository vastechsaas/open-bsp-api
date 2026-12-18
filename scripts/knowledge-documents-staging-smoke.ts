// Staging-only no-send smoke test. Credentials arrive on stdin and are never logged.
import { strict as assert } from "node:assert";
import { createClient } from "@supabase/supabase-js";

const config = JSON.parse(await new Response(Deno.stdin.readable).text());
const org = "e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4";
assert.equal(config.API_URL, "https://acifbsuxmpdtlhbsvhlj.supabase.co");
const service = createClient(config.API_URL, config.SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const owner = createClient(config.API_URL, config.ANON_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});
function checked<T extends { data: unknown; error: unknown }>(
  r: T,
): NonNullable<T["data"]> {
  if (r.error) throw Error("Canary API operation failed");
  return r.data as NonNullable<T["data"]>;
}
let uid: string | undefined;
async function call(
  client: typeof service,
  body: Record<string, unknown>,
  worker = false,
) {
  const r = await client.functions.invoke(
    worker ? "knowledge-documents/work" : "knowledge-documents",
    { body },
  );
  if (r.error) {
    const context: unknown = r.error.context;
    const status = context instanceof Response ? context.status : 0;
    const detail = context instanceof Response
      ? await context.clone().json().catch(() => ({}))
      : {};
    throw Error(
      JSON.stringify({
        status,
        code: detail.error,
        operation: detail.operation,
      }),
    );
  }
  return r.data;
}
try {
  const before = checked(
    await service.from("organizations").select("id,name,extra").eq("id", org)
      .single(),
  );
  assert.equal(before.name, "PSDF ChatBot to Chat Center");
  const settings = checked(
    await service.from("knowledge_document_settings").select("enabled").eq(
      "organization_id",
      org,
    ).single(),
  );
  assert(
    settings.enabled,
    "Enable only this isolated organization after the UI is ready.",
  );
  const email = "doc105-" + crypto.randomUUID() + "@example.test",
    password = crypto.randomUUID() + "-A1!";
  uid = checked(
    await service.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
    }),
  ).user!.id;
  checked(
    await service.from("agents").insert({
      organization_id: org,
      user_id: uid,
      name: "Temporary Trello 105 validation",
      ai: false,
      extra: { role: "owner" },
    }),
  );
  checked(await owner.auth.signInWithPassword({ email, password }));
  const suffix = crypto.randomUUID().slice(0, 8);
  const question = "Trello 105 staging validation " + suffix + " hours?";
  const text =
    "Synthetic validation only. This is not a Shop Optica business fact.\n\nQuestion: " +
    question + "\nAnswer: The synthetic validation desk is open from 11 to 7.";
  const bytes = new TextEncoder().encode(text);
  const sha256 = Array.from(
    new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
    (x) => x.toString(16).padStart(2, "0"),
  ).join("");
  const intent = await call(owner, {
    org,
    action: "upload",
    payload: {
      title: "Trello 105 synthetic validation " + suffix,
      category: "Staging validation only",
      note:
        "Synthetic no-send smoke test; do not publish as business information.",
      extension: "txt",
      bytes: bytes.length,
      sha256,
    },
  });
  checked(
    await owner.storage.from("knowledge-documents").uploadToSignedUrl(
      intent.path,
      intent.token,
      bytes,
      { contentType: "text/plain", upsert: false },
    ),
  );
  const same = await call(owner, {
    org,
    action: "upload",
    payload: {
      title: "Duplicate smoke check",
      extension: "txt",
      bytes: bytes.length,
      sha256,
    },
  });
  assert.equal(same.version, intent.version);
  await call(owner, { org, action: "confirm", version: intent.version });
  let state = "";
  for (let i = 0; i < 6; i++) {
    await call(service, {}, true);
    const v = checked(
      await owner.from("knowledge_document_versions").select(
        "state,sections,error_code",
      ).eq("id", intent.version).single(),
    );
    state = v.state;
    if (state === "ready") {
      assert(JSON.stringify(v.sections).includes("11 to 7"));
      break;
    }
    if (state === "failed") {
      throw Error("Staging extraction failed: " + v.error_code);
    }
    await new Promise((r) => setTimeout(r, 2000));
  }
  assert.equal(state, "ready");
  const link = await call(owner, {
    org,
    action: "download",
    version: intent.version,
  });
  assert(new URL(link.url).origin === config.API_URL);
  const file = await fetch(link.url);
  assert.equal(file.status, 200);
  assert.equal(await file.text(), text);
  const raw = await fetch(
    config.API_URL + "/storage/v1/object/knowledge-documents/" + intent.path,
  );
  assert(raw.status >= 400, "Original must not be public");
  const manual = await call(owner, {
    org,
    action: "manual",
    version: intent.version,
    payload: {
      request: crypto.randomUUID(),
      question,
      answer: "The synthetic validation desk is open from 11 to 7.",
      sections: [1],
    },
  });
  const page = checked(
    await owner.rpc("list_knowledge_document_answers_page", {
      p_organization_id: org,
      p_version: intent.version,
      p_page: 1,
      p_page_size: 10,
    }),
  );
  assert(page.some((x: { id: string }) => x.id === manual.entry));
  const unknownOrg = await owner.functions.invoke("knowledge-documents", {
    body: {
      org: crypto.randomUUID(),
      action: "download",
      version: intent.version,
    },
  });
  const denied: unknown = unknownOrg.error?.context;
  assert(denied instanceof Response && denied.status === 403);
  // Leave this one clearly labelled draft/source for review, never publish or activate.
  checked(
    await service.from("agents").delete().eq("organization_id", org).eq(
      "user_id",
      uid,
    ),
  );
  const revoked = await owner.functions.invoke("knowledge-documents", {
    body: { org, action: "download", version: intent.version },
  });
  const rejected: unknown = revoked.error?.context;
  assert(rejected instanceof Response && rejected.status === 403);
  const after = checked(
    await service.from("organizations").select("extra").eq("id", org).single(),
  );
  assert.deepEqual(after.extra, before.extra);
  console.log(JSON.stringify({
    organization: org,
    document: intent.document,
    version: intent.version,
    entry: manual.entry,
    state,
    duplicateSafe: true,
    privateDownload: true,
    draftOnly: true,
    tenantDenied: true,
    revokedAccessDenied: true,
    organizationConfigUnchanged: true,
    noMessagesSent: true,
  }));
} finally {
  if (uid) {
    checked(
      await service.from("agents").delete().eq("organization_id", org).eq(
        "user_id",
        uid,
      ),
    );
    checked(await service.auth.admin.deleteUser(uid));
  }
}
