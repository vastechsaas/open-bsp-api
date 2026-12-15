# Shopify product assistant — staging pilot

## Scope and status

- Staging project: acifbsuxmpdtlhbsvhlj.
- Organization: Shopify Test Integration (0354f8d0-5fcf-4e15-ae04-39789d3841f5).
- Development store: social-connect-staging.myshopify.com.
- Agent: Shopify Product Assistant (Staging),
  cd121831-3f24-49fa-93ee-9ab657bf9806.
- Agent is a draft. The owner deferred AI provider configuration.
- No provider key is available; real model replies/customer delivery are
  unverified.
- Main and Oracle are outside this rollout.

## How it works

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

## Finish after an approved test key is available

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
import map. No UI build, migration, Node worker or Oracle change is needed.
SHOPIFY_STAGING_SECRET remains in staging Edge Function secrets.

Rollback: keep the agent draft/inactive and restore the prior runtime. Do not
delete chats or resend messages. Do not leave an active agent referencing a tool
that a restored runtime does not recognize.
