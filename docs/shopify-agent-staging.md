# Shopify product assistant — staging pilot

## Current operational state — 17 December 2026

The owner ended the PSDF AI test and requested restoration of the prior chatbot.
The active-pilot notes below are historical, not the current routing state.

- PSDF test AI `10310b93-0785-4b24-80a9-a60031f0e3bd` is now Inactive; its
  temporary provider key was cleared. FAQ knowledge and chat history are
  retained.
- The two other AI agents in the same staging organization remain Inactive.
- Removed only the PSDF number-level staging callback override. Meta readback
  confirms the unchanged original application callback:
  `https://wabachatbot.vastech.biz/api/v1/webhooks/whatsapp`.
- Reactivated only PHP company 5's flow 5, PSDF Robust Flow v2, for +92
  326 8226510. The company remained active throughout.
- `SHOPIFY_PSDF_STAGING_ENABLED=false` on staging. The independent Shopify test
  organization and other numbers/services were not changed.
- Original PHP callback verification passed; PHP health returned HTTP 200. No
  real customer/test messages or webhook replays were sent. A fresh-device reply
  test was not performed by the operator.
- Root-only Oracle backup:
  `/var/backups/psdf-restore-20261216T204019Z/before.json`.
  Windows-user-encrypted agent snapshots remain under
  `%LOCALAPPDATA%/Codex/secure-backups/shop-optica-staging/`.

No app code deployment, shared callback change, service restart, session reset
or change to unrelated production organizations was needed for this restoration.

## Scope and status

- Staging project: acifbsuxmpdtlhbsvhlj.
- Organization: Shopify Test Integration (0354f8d0-5fcf-4e15-ae04-39789d3841f5).
- Development store: social-connect-staging.myshopify.com.
- Agent: Shopify Product Assistant (Staging),
  cd121831-3f24-49fa-93ee-9ab657bf9806.
- The original Shopify organization agent remains a draft.
- A separately approved PSDF phone canary is active; see below.
- Main deployments are unchanged. The owner explicitly authorized pausing the
  legacy PSDF PHP flow on Oracle for this temporary test.

## PSDF phone canary — 16 December 2026

The owner approved disabling PSDF on +92 326 8226510 for staging AI testing. The
number and its history remain in PSDF ChatBot to Chat Center.

- Staging organization: e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4.
- Phone-number ID: 1064550806750058.
- Active agent: Shopify Product Assistant (PSDF Staging),
  10310b93-0785-4b24-80a9-a60031f0e3bd.
- Provider: Groq, openai/gpt-oss-20b, Responses protocol.
- Existing PSDF and Chatbot Runtime staging agents are inactive.
- PHP company 5 remains active; only bot_flows row 5 is disabled.
- Phone-level callback:
  https://acifbsuxmpdtlhbsvhlj.supabase.co/functions/v1/whatsapp-webhook?app_id=880608254784464&pilot=psdf
- The shared application callback remains unchanged. No other number is
  rerouted.
- SHOPIFY_PSDF_STAGING_ENABLED grants this one staging organization access to
  the approved development-store catalog.
- PSDF_STAGING_VERIFY_TOKEN applies only to the exact staging project, app ID
  and explicit pilot verification route. POST signatures use the existing
  configured META_APP_ID/META_APP_SECRET pair; do not override that with PHP
  company metadata.
- The temporary Groq key uses existing agent settings, never source control.
  Remove it after testing; revocation stops the AI replies.

Backups: root-only /var/backups/psdf-shopify-20261216T152125Z/before.json on
130.61.190.252, plus an encrypted Windows-user-bound staging agent snapshot at
C:/Users/Hurera
Mujeeb/.codex/tmp/psdf-shopify-cutover/staging-agents-before.clixml. Operator
scripts there contain no embedded credentials.

Verified: Meta reports the exact phone override, verification challenge passes,
the staged sending credential can read the correct phone profile, and only the
pilot AI is active in this staging organization. Ten focused tests and quick
backend validation passed. Real WhatsApp replies await the user's test. Earlier
live Groq/product lookup tests passed without WhatsApp sends.

Restore in order: inactivate pilot AI; remove the phone override only if it
still equals the pilot URL; restore PHP flow 5's saved active flag; restore the
two previous staging agent modes from the snapshot. Remove the temporary
provider key and disable the PSDF catalog flag. Preserve chats and delivery
outcomes.

## How it works

### No-response incident and repair

The initial cutover incorrectly used the legacy PHP company's stale app secret
for staging signature validation. Meta rejected that credential with HTTP 401,
code 190. New inbound events were silently discarded by the webhook's existing
invalid-signature behavior (HTTP 200), so the test messages were not persisted.
The scoped signing override was removed and the stale pilot secret deleted. The
existing staging app-secret pair was retained unchanged.

A genuine previously stored Meta signature was verified against the corrected
route using the receipt-only header with no Authorization. It reached the
explicit HTTP 401 authorization guard after signature validation, before any
payload processing. This diagnostic did not ingest the event or send a reply.

Separately, staging REST exposed only public and graphql_public. The AI runtime
requires billing; it returned PGRST106, Invalid schema: billing. All billing
tables were checked for RLS. The staging authenticator role's Data API setting
was updated to public,graphql_public,billing and PostgREST config/schema
reloaded. No table grants, schema definitions, auth settings or Main settings
changed. There was previously no authenticator pgrst.db_schemas override. To
undo this operational setting, reset that role setting and reload PostgREST.

The billing REST query now returns HTTP 200. The real ResponsesHandler, saved
active PSDF agent, billing query/usage write and Shopify tool were exercised
using an in-memory synthetic conversation. The answer was PKR 949.95 with one
catalog lookup. No conversation/message was inserted and no WhatsApp send made.
The non-billable model call is recorded by the existing usage ledger. Real
inbound-to-outbound verification requires a fresh message from the user; the
rejected earlier messages cannot be recovered from staging.

### Product lookup

The existing agent runtime recognizes the function tool shopify_products. It
binds trusted conversation/organization/agent context server-side, then rechecks
the active organization and active AI agent before each lookup. The shared
catalog client uses staging-only credentials and the fixed test store. The model
cannot supply a host, credential, organization, GraphQL query or write
operation.

Tool configuration uses existing agent extra JSON; no migration or new service
is needed. The owner lookup endpoint and agent tool share the catalog client.
The tool returns at most 20 active, published products with minimum/maximum
prices and currencies. A storefront link is optional and must be HTTPS when
present; development-store links may be unavailable. Never invent them. It does
not expose drafts, inventory counts, customers, orders, payment or checkout.
Search is product-title text, not arbitrary Shopify query syntax. Instructions
require lookup before product/price answers, accurate price ranges, no invented
stock/delivery claims and safe failure handling.

Tokens are cached temporarily in the function process; products are fetched
fresh. A rejected token is invalidated. There are no automatic HTTP retries.
Model-visible errors contain no upstream payloads or credentials.

## Checks

Staging rollout verified on 16 December 2026:

- Both functions deployed to staging from codex/shopify-staging-backend.
- Owner-authenticated catalog lookup: HTTP 200, 13 published products.
- Search for Snowboard: HTTP 200, 11 matching products.
- A nonexistent product: HTTP 200, empty results.
- The saved agent remains draft; no model calls or customer sends.
- Eight Shopify mocked tests, four agent protocol regressions and three chatbot
  input regressions passed.
- Implementation commits: dd6a2a2, b99cd39, 7d3af31.
- Feature branch pushed; no merge into Main or production deployment.

```powershell
Set-Location supabase/functions
deno test --allow-env agent-client/shopify_test.ts
```

Mocked coverage: read-only requests, token reuse/invalidation, published
filtering, price/currency preservation, tenant/project restrictions, invalid
scope, rate limits, failures, revoked access and safe errors. Both Responses and
Chat Completions advertise the function. These checks send no customer messages.

Repository validation passed formatting, lint, all-function type checks, plugin
checks and voice-service tests/build. The database phase could not connect to
local Postgres on port 54322. This is not a full validation pass. This slice
makes no schema changes.

## Original organization activation and future rollout

1. Configure the approved provider/model using existing agent settings and
   secret handling. Never expose Shopify credentials to the browser/model.
2. Preserve the saved shopify_products function configuration. The general Tools
   editor does not yet offer a dedicated Shopify checkbox.
3. Activate only this staging agent after provider/billing eligibility checks.
4. In an isolated test conversation, verify product and price-range questions,
   no matches and store failures. Obtain approval before sending real messages.
5. Confirm existing ownership/takeover safeguards. This change does not connect
   a WhatsApp sender or bypass human ownership.

## Deployment and rollback

Deploy shopify-products and agent-client only to staging using the repository
import map. The PSDF canary also deploys scoped whatsapp-webhook verification.
No UI build, migration or Node worker deployment is needed.
SHOPIFY_STAGING_SECRET remains in staging Edge Function secrets.

Rollback: keep the agent draft/inactive and restore the prior runtime. Do not
delete chats or resend messages. Do not leave an active agent referencing a tool
that a restored runtime does not recognize.
