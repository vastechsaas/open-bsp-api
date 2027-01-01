# Tenant template API — [Trello 109](https://trello.com/c/9JkyhVx9)

**Phase 0: proposed contract, offline examples only.** No deployed endpoints,
provider selection, real phone numbers, or changes to Supabase sign-in. The
fixture values below are intentionally unusable outside the tests.

## Merchant journey

1. The CRM signs a new client assertion in its keystore, outside its business
   database. POST to the approved issuer's HTTPS token endpoint with
   `grant_type=client_credentials`, `client_id`, `scope`,
   `client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer`
   and `client_assertion` as form fields. The assertion is **not** the access
   token.
2. The authorization server must validate the registered public key, pinned
   algorithm, `iss = sub = client_id`, exact designated AS audience, `iat`,
   `exp` (proposed maximum 60 seconds) and unique `jti`. Atomically reject
   repeats per client until expiry including clock tolerance. No secret
   fallback.
3. Send the resulting short-lived access token as a Bearer header to the API.
   Obtain a new token on expiry. Do not send a human session, API key or
   assertion. Never expose merchant signing keys, Supabase credentials, broker
   secrets or Meta credentials to the API consumer.
4. POST `/v1/template-messages` with scope `templates:send`:

```json
{
  "event_id": "invoice-101",
  "sender_id": "sender-a",
  "template": "invoice_a",
  "language": "en",
  "to": "+12025550101",
  "variables": { "invoice": "101" }
}
```

One approved Cloud API template and one consented recipient. Reject tenant
selectors, arbitrary text, unapproved parameters and opted-out recipients.
Resolve permissions from current records, not the request body. Return 202 with
`tracking_id` and `status: queued` only after one transaction persists the
request, reservation and outbox entry. Retry the same event with the same
normalized payload after a timeout. Return its original ID, never reserve twice.
Check ownership before disclosing any existing ID. 5. GET
`/v1/template-messages/{tracking_id}` with `messages:read` returns only this
integration's status, not chat content. Accepted by Meta is not delivered. Match
authenticated receipts to the correct account and message; duplicate or delayed
events must not regress a confirmed delivery.

## Verification boundary

Proposed access-token profile: signed JWT with `typ=at+jwt`, exact trusted
`iss`, single API `aud`, machine `sub=client_id`, `client_id`, `iat`, `exp`
(maximum 900 seconds proposed), `jti` and space-separated `scope`; enforce `nbf`
when present. Only accept a verified machine grant. Pin issuer, allowed
algorithms and issuer key source outside the token. Never use token-supplied key
URLs. Reject invalid signatures, unknown keys and untrusted issuers. These
stricter local choices need provider compatibility testing.

Map (environment, issuer, client_id) to exactly one organization and
integration. Check active organization, integration, credential generation,
scope grants and API switches on every request and before dispatch. A database
leak alone should not grant signing access. A stolen bearer token or compromised
POS can still send until expiry or suspension. Keep authorization state outside
merchant control, stop outstanding tokens on revocation, hold queued work and
require review before resuming. During planned rotation allow only approved keys
for a bounded overlap. Require a provider-supported credential binding or
invalidate all outstanding tokens of the affected client on revocation. Never
log credentials or message bodies. Do not reuse MCP key authentication; its
rejected-key logging needs separate remediation.

## Run from the backend root

```sh
deno test --no-config --no-lock tests/tenant-template-api/
```

The [contract tests](../../tests/tenant-template-api/contract_test.ts) use
fictional merchants and in-memory records. No network or credentials. 401
invalid identity; 403 denied scope or permission; 404 invisible record; 409
conflicting tenant event; 400 malformed request. Rejections add zero jobs and
reservations. Two merchants may independently use the same event ID.

**Not release evidence:** rerun against an approved isolated issuer and staging
project `acifbsuxmpdtlhbsvhlj` with real signature, assertion replay, rotation,
tenant suspension, concurrent SQL retries, credit limits, queue failure and
signed webhook tests. Verify human login separately. No production or PSDF
routing. Confirm pricing, exhaustion policy, traffic limits and retention before
building the ledger. No provider installation without approval.

References:
[Client credentials](https://www.rfc-editor.org/rfc/rfc6749#section-4.4),
[client assertions](https://www.rfc-editor.org/rfc/rfc7523#section-3),
[access token profile](https://www.rfc-editor.org/rfc/rfc9068#section-4),
[OAuth security guidance](https://www.rfc-editor.org/rfc/rfc9700#section-2.5).
