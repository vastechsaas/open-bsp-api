# Tenant template API — [Trello 109](https://trello.com/c/9JkyhVx9)

## Current staging contract (supersedes the external OAuth proposal below)

Only confidential backends. Enable the organization's API and create a client
secret in Template API integrations. Store the one-time value in a secret
manager. Never put credentials in URLs, logs, frontend code or WhatsApp
messages.

Base: https://acifbsuxmpdtlhbsvhlj.supabase.co/functions/v1/template-auth

- POST /token, application/x-www-form-urlencoded: grant_type=client_credentials,
  client_id and client_secret. Returns access_token, token_type Bearer, scope
  templates:send and expires_in 300. Cache until shortly before expiry. No
  refresh token.
- POST /verify with Authorization: Bearer <token> checks the current client and
  organization revisions. No sending. 401 means invalid credentials or token;
  429 means wait for Retry-After. Current token issuance limits: 20
  attempts/client and 120 per forwarded IP per minute. Verify proxy header trust
  before production.
- Dedicated TEMPLATE_API_JWT_KEY (32 random bytes encoded as lowercase hex). Do
  not reuse Supabase Auth keys. Deploy only template-auth with gateway JWT
  verification disabled: the function does its own authentication.
- Rotating a secret activates the client and invalidates prior tokens.
  Suspension blocks both endpoints. No production rollout, template grants or
  dispatch here.

## Deferred external-provider proposal and offline fixtures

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

## Database boundary

The six new tables deny direct browser and service-role access. No tenant is
enabled by default. Only the trusted backend can call `api_reserve_template` and
`api_request_status`. A future gateway must verify tokens and supply the issuer,
client ID and scopes, resolve template IDs, validate template variables and
verify consent and opt-outs. Never copy `p_consent_verified` from the caller.
SQL checks authorization and payload shape, not JWT signatures or proof of
consent.

One organization lock serializes admission across its integrations. A retry of
the same event by its original client returns the same request. API-only daily
and monthly caps count admitted requests in the configured timezone. Zero caps
or insufficient credits block new reservations. These are not campaign limits or
rate throttles.

### Credit lifecycle (Option B)

Admission reserves one unit atomically with the outbox insert. Available credits
decrease immediately, but this is not yet a charge. These service-only
operations are for the worker and verified webhook handler, not merchants:

| Evidence                               | Operation                               | Balance effect                             |
| -------------------------------------- | --------------------------------------- | ------------------------------------------ |
| Timeout or ambiguous send              | api_dispatch_result: uncertain          | Keep reserved; reconcile before any resend |
| Provider acceptance with message ID    | api_dispatch_result: accepted           | Keep reserved                              |
| Definitive rejection before acceptance | api_dispatch_result: rejected           | Release once                               |
| Provider sent                          | api_delivery_receipt: sent              | Keep reserved                              |
| Verified delivery or read              | api_delivery_receipt: delivered or read | Consume reservation once                   |
| Verified failure                       | api_delivery_receipt: failed            | Release once                               |

Never infer failure from a missing receipt. The first terminal result wins.
Review conflicts; do not auto-refund or re-charge. Match verified receipts by
organization, sender and bound provider ID. Retain unmatched events for
reconciliation if the receipt arrived before ID binding. Never treat broker
acknowledgement as delivery. Daily/monthly admission counts are separate from
credits; refunds do not reset those counts.

### Staging dispatch (off by default)

POST /functions/v1/template-dispatch/messages with the five-minute Bearer JWT
and application/json. Example (fictional IDs, not a live send):

```json
{
  "event_id": "order-101",
  "sender": "109000001",
  "template_id": "10900000-0000-4000-8000-000000000001",
  "language": "en",
  "recipient": "+12025550101",
  "variables": { "1": "101" }
}
```

Use the WhatsApp phone number ID and local approved template UUID. For a
matching approved template, add these optional fields alongside numbered body
variables:

```json
{
  "header": { "type": "image", "id": "123456789" },
  "buttons": {
    "0": { "type": "url", "suffix": "order-101" },
    "1": { "type": "quick_reply", "payload": "confirm-101" }
  }
}
```

Use exactly one of id (sender-owned Meta media ID) or link (public HTTPS).
Configure TEMPLATE_MEDIA_HOSTS as an org UUID to trusted CDN hostname list, e.g.
{"org-uuid":["cdn.example.org"]}. Only authorize dedicated public hosts under
trusted control. No redirects. HEAD must report MIME and positive size. Limits:
image JPEG/PNG 5 MiB, video MP4 16 MiB, document PDF 100 MiB. Metadata checks do
not inspect file contents. Use stable URLs without secrets. Use zero-based
approved button positions. Send only the dynamic URL suffix (letters, digits,
underscore or hyphen) and quick reply payloads; omit static buttons. Carousels
are not supported. A 202 returns tracking_id and status, not proof of delivery.
Retry with unchanged event_id and body. Never pass consent or organization in
this request.

Trusted backend only: api_record_consent stores the latest decision for the
organization, sender, template and recipient with evidence reference and UTC
observation time. Denial wins ties. Connect a verified source before enabling;
no implied opt-in. Withdraw for every affected template on a global opt-out.
Admission and claim both check permission. Changed templates or revoked access
before claim cancel the job and release its credit.

Deploy both migrations, whatsapp-webhook and template-dispatch (only the latter
uses its own gateway authentication via --no-verify-jwt). Use a dedicated random
64-character lowercase hex TEMPLATE_DISPATCH_WORKER_KEY on Edge and worker. Set
TEMPLATE_AMQP_URL only in the staging worker secret store (amqps). Run npm ci
and npm start in services/template-dispatch-worker under supervision.
TEMPLATE_DISPATCH_ENABLED must be true on Edge to admit, lease and consume.
Leave off until consent, authorized test sender, broker access and recipient are
confirmed. Pause the worker and switch off dispatch to stop new work; tagged
receipts still settle. No automatic resend after claim: review uncertain
requests including worker crashes. Monitor pending lease age, uncertain holds,
conflicts and broker alarms. A missing callback tag requires a bound provider
ID; review missing receipts manually.

## Run from the backend root

```sh
deno test --no-config --no-lock tests/tenant-template-api/
npm run db:test -- supabase/tests/tenant_template_api.sql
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
enabling billing. No provider installation without approval.

References:
[Client credentials](https://www.rfc-editor.org/rfc/rfc6749#section-4.4),
[client assertions](https://www.rfc-editor.org/rfc/rfc7523#section-3),
[access token profile](https://www.rfc-editor.org/rfc/rfc9068#section-4),
[OAuth security guidance](https://www.rfc-editor.org/rfc/rfc9700#section-2.5).
