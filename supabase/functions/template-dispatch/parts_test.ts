import {
  buttonsSchema,
  checkMedia,
  components,
  headerSchema,
  pack,
} from "./parts.ts";
function assert(x: unknown) {
  if (!x) throw Error("assertion failed");
}
const hosts = '{"org":["cdn.example.org"]}';
const link = "https://cdn.example.org/media";
Deno.test("media headers, positional body, URL and quick reply wire format", () => {
  for (const type of ["image", "video", "document"] as const) {
    const h = { type, id: "123" };
    const parts = components(
      pack({ "1": "item" }, h, {
        "0": { type: "url", suffix: "item-123" },
        "2": { type: "quick_reply", payload: "buy" },
      }),
    );
    assert(
      JSON.stringify(parts) === JSON.stringify([
        { type: "header", parameters: [{ type, [type]: { id: "123" } }] },
        { type: "body", parameters: [{ type: "text", text: "item" }] },
        {
          type: "button",
          sub_type: "url",
          index: "0",
          parameters: [{ type: "text", text: "item-123" }],
        },
        {
          type: "button",
          sub_type: "quick_reply",
          index: "2",
          parameters: [{ type: "payload", payload: "buy" }],
        },
      ]),
    );
  }
});
Deno.test("reject ambiguous input and unsafe button data", () => {
  assert(!headerSchema.safeParse({ type: "image", id: "12", link }).success);
  for (const suffix of ["../path", "https://example.org", "?redirect=x", ""]) {
    assert(!buttonsSchema.safeParse({ "0": { type: "url", suffix } }).success);
  }
  assert(
    !buttonsSchema.safeParse({
      "0": { type: "quick_reply", payload: "hi\nthere" },
    }).success,
  );
});
Deno.test("tenant-specific CDN, no redirects or auth forwarded", async () => {
  const h = { type: "image" as const, link };
  for (
    const target of [
      "http://cdn.example.org/x",
      "https://localhost",
      "https://127.0.0.1",
      "https://cdn.example.org@evil.org",
      "https://cdn.example.org:8080",
    ]
  ) {
    assert(
      !await checkMedia(
        { ...h, link: target },
        "org",
        "123",
        "secret",
        hosts,
        () => {
          throw Error("unexpected request");
        },
      ),
    );
  }
  assert(
    !await checkMedia(h, "other", "123", "secret", hosts, () => {
      throw Error("wrong tenant");
    }),
  );
  for (
    const [mime, size, status, expected] of [
      ["image/png", 100, 200, true],
      ["video/mp4", 100, 200, false],
      ["image/png", 6000000, 200, false],
      ["image/png", 100, 302, false],
      ["image/png", 0, 200, false],
    ] as const
  ) {
    assert(
      await checkMedia(h, "org", "123", "secret", hosts, (_, init) => {
        assert(
          init?.method === "HEAD" && init.redirect === "error" && !init.headers,
        );
        return Promise.resolve(
          new Response(null, {
            status,
            headers: { "content-type": mime, "content-length": String(size) },
          }),
        );
      }) === expected,
    );
  }
});
Deno.test("verify sender ownership and size for Meta IDs", async () => {
  for (
    const [type, mime, size, ok] of [
      ["document", "application/pdf", 500, true],
      ["video", "video/mp4", 800, true],
      ["image", "image/jpeg", 200, true],
      ["video", "video/mp4", 18000000, false],
      ["document", "text/html", 40, false],
    ] as const
  ) {
    assert(
      await checkMedia(
        { type, id: "555" },
        "org",
        "123",
        "secret",
        hosts,
        (url, init) => {
          assert(
            String(url).endsWith("/555?phone_number_id=123") &&
              new Headers(init?.headers).get("Authorization") ===
                "Bearer secret",
          );
          return Promise.resolve(
            Response.json({ id: "555", mime_type: mime, file_size: size }),
          );
        },
      ) === ok,
    );
  }
  assert(
    !await checkMedia(
      { type: "image", id: "555" },
      "org",
      "123",
      "secret",
      hosts,
      () => Promise.resolve(new Response(null, { status: 403 })),
    ),
  );
});
