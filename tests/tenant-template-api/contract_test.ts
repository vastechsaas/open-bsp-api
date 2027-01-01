// Offline specification only. No HTTP listener, tokens, secrets or delivery adapter.
import { deepStrictEqual as equal } from "node:assert/strict";

const now = 1800000000;
const send = "templates:send";
const read = "messages:read";
const issuer = "https://issuer.staging.invalid";
const audience = "https://messages.staging.invalid";

function merchant(id: string, to: string) {
  const client = "pos-" + id;
  const invoice = {
    event_id: "invoice-101",
    sender_id: "sender-" + id,
    template: "invoice_" + id,
    language: "en",
    to,
    variables: { invoice: "101" },
  };
  return {
    tenant: "merchant-" + id,
    client,
    invoice,
    // A hypothetical verified issuer result, never raw user input.
    claims: {
      typ: "at+jwt",
      iss: issuer,
      aud: audience,
      sub: client,
      client_id: client,
      iat: now - 1,
      exp: now + 899,
      nbf: now - 1,
      jti: "mock-" + id,
      scope: send + " " + read,
    },
  };
}
const a = merchant("a", "+12025550101");
const b = merchant("b", "+12025550102");
type Claims = typeof a.claims;
type Invoice = typeof a.invoice;
type Delivery = "accepted" | "delivered" | "failed";

function scenario() {
  const clients = [a, b, { ...a, client: "second-pos-a" }];
  const suspended = new Set<string>();
  const jobs: {
    id: string;
    tenant: string;
    client: string;
    invoice: Invoice;
    status: "queued" | Delivery;
  }[] = [];
  const reservations: string[] = [];

  function authorize(c: Claims, required: string) {
    if (
      c.typ !== "at+jwt" || c.iss !== issuer || c.aud !== audience ||
      c.client_id !== c.sub || !c.jti ||
      ![c.iat, c.exp, c.nbf].every(Number.isSafeInteger) ||
      c.iat > now || c.nbf > now || c.exp <= now || c.exp - c.iat > 900
    ) return 401;
    const m = clients.find((x) => x.client === c.client_id);
    if (
      !m || suspended.has(m.client) || !c.scope.split(" ").includes(required)
    ) return 403;
    return m;
  }

  function submit(c: Claims, body: Invoice) {
    const m = authorize(c, send);
    if (typeof m === "number") return m;
    if (
      Object.keys(body).some((k) => !Object.hasOwn(m.invoice, k)) ||
      !body.event_id || !body.variables ||
      Object.keys(body.variables).length !== 1 ||
      !/^\d{1,12}$/.test(body.variables.invoice)
    ) return 400;
    if (
      body.sender_id !== m.invoice.sender_id ||
      body.template !== m.invoice.template ||
      body.language !== m.invoice.language || body.to !== m.invoice.to
    ) return 403;
    const old = jobs.find((j) =>
      j.tenant === m.tenant && j.invoice.event_id === body.event_id
    );
    if (old) {
      if (old.client !== m.client) return 404;
      // All remaining fields are pinned to the merchant fixture above.
      if (old.invoice.variables.invoice !== body.variables.invoice) return 409;
      return { code: 202, tracking_id: old.id, status: old.status };
    }
    const id = "mock-job-" + (jobs.length + 1);
    jobs.push({
      id,
      tenant: m.tenant,
      client: m.client,
      invoice: structuredClone(body),
      status: "queued",
    });
    reservations.push(id);
    return { code: 202, tracking_id: id, status: "queued" };
  }
  function status(c: Claims, id: string) {
    const m = authorize(c, read);
    if (typeof m === "number") return m;
    return jobs.find((j) =>
      j.tenant === m.tenant && j.client === m.client && j.id === id
    )?.status ?? 404;
  }
  // Simulated, already authenticated and normalized Meta events.
  function receipt(sender: string, id: string, state: Delivery) {
    const j = jobs.find((x) => x.id === id && x.invoice.sender_id === sender);
    if (j && (j.status === "queued" || j.status === "accepted")) {
      j.status = state;
    }
  }
  return {
    submit,
    status,
    receipt,
    suspended,
    counts: () => [jobs.length, reservations.length],
  };
}

Deno.test("same invoice in two tenants; retry reserves once; conflict never requeues", () => {
  const s = scenario();
  const first = { code: 202, tracking_id: "mock-job-1", status: "queued" };
  equal(s.submit(a.claims, a.invoice), first);
  equal(
    s.submit({ ...a.claims, jti: "renewed" }, structuredClone(a.invoice)),
    first,
  );
  equal(
    s.submit(a.claims, { ...a.invoice, variables: { invoice: "102" } }),
    409,
  );
  equal(s.counts(), [1, 1]);
  equal(s.submit(b.claims, b.invoice), { ...first, tracking_id: "mock-job-2" });
  equal(s.counts(), [2, 2]);
});

Deno.test("invalid identity, time or permission never reserves or sends", () => {
  const s = scenario();
  for (
    const patch of [
      { iss: "https://other.invalid" },
      { aud: issuer },
      { typ: "JWT" },
      { sub: b.client },
      { exp: now },
      { iat: now + 1 },
      { nbf: now + 1 },
      { exp: now + 900 },
      { jti: "" },
    ]
  ) {
    equal(s.submit({ ...a.claims, ...patch }, a.invoice), 401);
    equal(s.status({ ...a.claims, ...patch }, "mock-job-1"), 401);
  }
  for (const scope of [read, "templates:send:all", ""]) {
    equal(s.submit({ ...a.claims, scope }, a.invoice), 403);
  }
  equal(s.counts(), [0, 0]);
});

Deno.test("deny tenant overrides, free text, other senders, recipients and templates", () => {
  const s = scenario();
  for (
    const patch of [{ organization_id: b.tenant }, { text: "free form" }, {
      variables: { invoice: "101", extra: "x" },
    }]
  ) {
    equal(s.submit(a.claims, { ...a.invoice, ...patch }), 400);
  }
  for (
    const patch of [
      { sender_id: b.invoice.sender_id },
      { template: b.invoice.template },
      { language: "fr" },
      { to: b.invoice.to },
    ]
  ) equal(s.submit(a.claims, { ...a.invoice, ...patch }), 403);
  equal(s.counts(), [0, 0]);
});

Deno.test("status belongs to one integration even within a tenant", () => {
  const s = scenario();
  s.submit(a.claims, a.invoice);
  const sibling = {
    ...a.claims,
    sub: "second-pos-a",
    client_id: "second-pos-a",
  };
  equal(s.status({ ...a.claims, scope: send }, "mock-job-1"), 403);
  equal(s.status(b.claims, "mock-job-1"), 404);
  equal(s.status(sibling, "mock-job-1"), 404);
  equal(s.submit(sibling, a.invoice), 404);
  equal(s.status({ ...a.claims, scope: read }, "mock-job-1"), "queued");
  equal(s.counts(), [1, 1]);
});

Deno.test("wrong sender, duplicate and late receipts do not corrupt delivery", () => {
  const s = scenario();
  s.submit(a.claims, a.invoice);
  s.submit(b.claims, b.invoice);
  s.receipt(b.invoice.sender_id, "mock-job-1", "failed");
  equal(s.status(a.claims, "mock-job-1"), "queued");
  s.receipt(a.invoice.sender_id, "mock-job-1", "accepted");
  equal(s.status(a.claims, "mock-job-1"), "accepted");
  for (const state of ["delivered", "delivered", "accepted"] as const) {
    s.receipt(a.invoice.sender_id, "mock-job-1", state);
  }
  s.receipt(b.invoice.sender_id, "mock-job-2", "failed");
  equal(s.status(a.claims, "mock-job-1"), "delivered");
  equal(s.status(b.claims, "mock-job-2"), "failed");
  equal(s.counts(), [2, 2]);
});

Deno.test("suspending one client blocks its existing access but not another merchant", () => {
  const s = scenario();
  s.submit(a.claims, a.invoice);
  s.suspended.add(a.client);
  equal(s.submit(a.claims, a.invoice), 403);
  equal(s.status(a.claims, "mock-job-1"), 403);
  equal(s.submit(b.claims, b.invoice), {
    code: 202,
    tracking_id: "mock-job-2",
    status: "queued",
  });
  equal(s.counts(), [2, 2]);
});
