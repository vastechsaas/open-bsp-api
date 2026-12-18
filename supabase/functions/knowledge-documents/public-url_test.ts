import { strict as assert } from "node:assert";
import { publicDocumentUrl } from "./public-url.ts";
Deno.test("private originals use a trusted public origin, not an internal Docker host or user header", () => {
  const name = "KNOWLEDGE_DOCUMENTS_PUBLIC_URL", before = Deno.env.get(name);
  try {
    Deno.env.set(name, "https://staging.example.test");
    assert.equal(
      publicDocumentUrl(
        "http://kong:8000/storage/v1/object/sign/knowledge-documents/organizations/x?token=fixture",
      ),
      "https://staging.example.test/storage/v1/object/sign/knowledge-documents/organizations/x?token=fixture",
    );
    for (
      const base of [
        "http://untrusted.example.test",
        "https://user:password@example.test",
        "https://example.test?key=secret",
      ]
    ) {
      Deno.env.set(name, base);
      assert.throws(() =>
        publicDocumentUrl(
          "http://kong:8000/storage/v1/object/sign/knowledge-documents/x?token=fixture",
        )
      );
    }
    Deno.env.set(name, "http://127.0.0.1:54321");
    assert.throws(() =>
      publicDocumentUrl(
        "http://kong:8000/storage/v1/object/sign/other-bucket/x?token=fixture",
      )
    );
  } finally {
    if (before) Deno.env.set(name, before);
    else Deno.env.delete(name);
  }
});
