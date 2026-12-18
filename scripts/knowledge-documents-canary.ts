import { strict as assert } from "node:assert";
import { createClient } from "@supabase/supabase-js";
import postgres from "postgres";
import { strToU8, zipSync } from "npm:fflate@0.8.2";

const config = JSON.parse(await new Response(Deno.stdin.readable).text());
if (!/^http:\/\/127\.0\.0\.1:54321$/.test(config.API_URL)) {
  throw Error("This canary is local-only");
}
const dbURL = new URL(config.DB_URL);
if (
  dbURL.hostname !== "127.0.0.1" || dbURL.port !== "54322" ||
  dbURL.pathname !== "/postgres"
) throw Error("This cleanup is local-only");
const service = createClient(config.API_URL, config.SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const caller = createClient(config.API_URL, config.ANON_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});
let org: string | undefined, uid: string | undefined;
const paths: string[] = [];
const good = <T extends { data: unknown; error: unknown }>(
  r: T,
): NonNullable<T["data"]> => {
  if (r.error) throw r.error;
  return r.data as NonNullable<T["data"]>;
};
async function invoke(
  client: typeof service,
  body: Record<string, unknown>,
  worker = false,
) {
  const r = await client.functions.invoke(
    worker ? "knowledge-documents/work" : "knowledge-documents",
    { body },
  );
  if (r.error) {
    if (body.action === "upload") {
      const diagnosis = await client.rpc("manage_knowledge_document", {
        p_organization_id: body.org,
        p_action: "upload",
        p_payload: body.payload,
      });
      console.log(
        JSON.stringify({
          diagnosticCode: diagnosis.error?.code,
          diagnosticMessage: diagnosis.error?.message,
          rpcSucceeded: !diagnosis.error,
          duplicate: diagnosis.data?.duplicate,
        }),
      );
    }
    const context = r.error.context;
    const detail = context instanceof Response
      ? await context.clone().text()
      : "";
    throw Error(r.error.message + " " + detail.slice(0, 500));
  }
  return r.data;
}
function pdf() {
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  ];
  const stream =
    "BT /F1 12 Tf 30 250 Td (Document canary hours: 11 to 7) Tj ET";
  objects.push(
    "<< /Length " + stream.length + " >>\nstream\n" + stream + "\nendstream",
  );
  let text = "%PDF-1.4\n";
  const offsets = [0];
  for (const [i, o] of objects.entries()) {
    offsets.push(text.length);
    text += (i + 1) + " 0 obj\n" + o + "\nendobj\n";
  }
  const start = text.length;
  text += "xref\n0 6\n0000000000 65535 f \n" +
    offsets.slice(1).map((n) => String(n).padStart(10, "0") + " 00000 n \n")
      .join("");
  text += "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n" + start + "\n%%EOF";
  return strToU8(text);
}
try {
  const email = "doc105-" + crypto.randomUUID() + "@example.test",
    password = crypto.randomUUID() + "-A1!";
  uid = good(
    await service.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
    }),
  ).user!.id;
  org = good(
    await service.from("organizations").insert({
      name: "Trello 105 local Edge canary",
      extra: {},
    }).select("id").single(),
  ).id;
  good(
    await service.from("agents").insert({
      organization_id: org,
      user_id: uid,
      name: "Canary owner",
      ai: false,
      extra: { role: "owner" },
    }),
  );
  good(
    await service.from("knowledge_document_settings").insert({
      organization_id: org,
      enabled: true,
    }),
  );
  good(await caller.auth.signInWithPassword({ email, password }));
  const files = [
    { extension: "pdf", bytes: pdf(), mime: "application/pdf" },
    {
      extension: "docx",
      bytes: zipSync({
        "word/document.xml": strToU8(
          "<w:document><w:body><w:p><w:r><w:t>Document canary office hours: 11 to 7.</w:t></w:r></w:p></w:body></w:document>",
        ),
      }),
      mime:
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    },
  ];
  for (const file of files) {
    const sha = Array.from(
      new Uint8Array(
        await crypto.subtle.digest("SHA-256", new Uint8Array(file.bytes)),
      ),
      (x) => x.toString(16).padStart(2, "0"),
    ).join("");
    const uploaded = await invoke(caller, {
      org,
      action: "upload",
      payload: {
        title: "Canary " + file.extension,
        extension: file.extension,
        bytes: file.bytes.length,
        sha256: sha,
      },
    });
    paths.push(uploaded.path);
    good(
      await caller.storage.from("knowledge-documents").uploadToSignedUrl(
        uploaded.path,
        uploaded.token,
        file.bytes,
        { contentType: file.mime },
      ),
    );
    await invoke(caller, { org, action: "confirm", version: uploaded.version });
    const downloaded = await invoke(caller, {
      org,
      action: "download",
      version: uploaded.version,
    });
    const original = await fetch(downloaded.url);
    assert.equal(original.status, 200);
    assert.equal((await original.arrayBuffer()).byteLength, file.bytes.length);
    const storage = good(
      await service.from("organization_media_storage").select("used_bytes").eq(
        "organization_id",
        org,
      ).single(),
    );
    assert(Number(storage.used_bytes) >= file.bytes.length);
    let state = "";
    for (let i = 0; i < 4; i++) {
      await invoke(service, {}, true);
      const row = good(
        await service.from("knowledge_document_versions").select(
          "state,error_code",
        ).eq("id", uploaded.version).single(),
      );
      state = row.state;
      if (state === "ready") break;
      if (state === "failed") throw Error("Parser failed: " + row.error_code);
      await new Promise((r) => setTimeout(r, 1000));
    }
    assert.equal(state, "ready");
    const rows = good(
      await caller.from("knowledge_document_versions").select("sections").eq(
        "id",
        uploaded.version,
      ).single(),
    );
    assert(JSON.stringify(rows.sections).includes("11 to 7"));
    const manual = await invoke(caller, {
      org,
      action: "manual",
      version: uploaded.version,
      payload: {
        question: "Document canary " + file.extension + " hours?",
        answer: "11 to 7",
        sections: [1],
        request: crypto.randomUUID(),
      },
    });
    const entry = manual.entry;
    assert.equal(
      good(
        await caller.rpc("match_knowledge", {
          p_organization_id: org,
          p_question: "Document canary " + file.extension + " hours?",
        }),
      ).length,
      0,
    );
    await invoke(caller, {
      org,
      action: "publish",
      version: uploaded.version,
      payload: { entries: [{ id: entry, version: 1 }] },
    });
    assert(
      good(
        await caller.rpc("match_knowledge", {
          p_organization_id: org,
          p_question: "Document canary " + file.extension + " hours?",
        }),
      ).length,
    );
    await invoke(caller, {
      org,
      action: "disable",
      document: uploaded.document,
      revision: 1,
    });
    assert.equal(
      good(
        await caller.rpc("match_knowledge", {
          p_organization_id: org,
          p_question: "Document canary " + file.extension + " hours?",
        }),
      ).length,
      0,
    );
    console.log(
      JSON.stringify({
        format: file.extension,
        state,
        manualDraft: true,
        explicitPublish: true,
        sourceDisable: true,
        privateDownload: true,
        quotaCounted: true,
      }),
    );
  }
} finally {
  if (paths.length) {
    good(await service.storage.from("knowledge-documents").remove(paths));
  }
  if (org) {
    // Local synthetic fixture only: ordinary organization deletion is protected.
    // Never disable this guard globally or accept an organization from input.
    const sql = postgres(config.DB_URL, { max: 1, connect_timeout: 5 });
    try {
      await sql.begin(async (tx) => {
        await tx.unsafe(
          "select set_config('app.organization_purge','on',true)",
        );
        await tx.unsafe(
          `delete from public.organizations o where o.id=$1::uuid and o.name='Trello 105 local Edge canary'
      and not exists(select 1 from public.messages m where m.organization_id=o.id)
      and not exists(select 1 from public.organizations_addresses a where a.organization_id=o.id and a.service<>'local')`,
          [org!],
        );
      });
    } finally {
      await sql.end();
    }
  }
  if (uid) good(await service.auth.admin.deleteUser(uid));
  console.log(
    "Removed only temporary local canary files, organization and user.",
  );
}
