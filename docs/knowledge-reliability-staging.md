# Knowledge reliability: first staging slice

## Delivered to staging, 31 December 2026

- Backend feature commit: `ee95700`; frontend: `f12e4a7`.
- Both staging branches were fast-forwarded; Main and Oracle were not updated.
- Fresh verified encrypted backup preceded the single new migration. Both
  `knowledge-ai` and `agent-client` were deployed to `acifbsuxmpdtlhbsvhlj`.
- The inactive **Shop Optica FAQ Assistant (PSDF Staging)** now selects its 15
  existing FAQs. All agent/provider settings, organization settings, routing and
  FAQ/document records matched the backup fingerprints after deployment.
- Staging smoke checks passed for private privileges, explicit empty scope,
  service-role scope and rejection of live draft access. The temporary scope
  changes were rolled back. Review found zero exact duplicate/alias-conflict
  pairs among active answers; no answers were deleted or rewritten.
- [Post-rollout baseline](knowledge/optica-scoped-results.json) remains 39/45,
  matching the pre-change baseline. The six recorded flags are next-phase work.
- Full frontend validation passed: 570 tests, strict generated-type sync,
  TypeScript, lint (existing 405 warnings, zero errors), and production build.
- Vercel reported successful builds. The live staging Knowledge bundle was
  checked for the source-selection and review RPCs.
- No paid AI calls, customer messages, production changes or PSDF routing
  changes.

Review at <https://vistagalaxy.vastech.biz/knowledge> in **PSDF ChatBot to Chat
Center**: Q&A → review; Behavior → select the Optica agent → knowledge sources.

## Validation notes

- Full backend validation passed: 73 database test files, 1,820 checks, Edge
  Function/plugin lint and type checks, and voice-service tests/build.
- Focused Knowledge preview/source tests: 21 passed with mocked providers.
- The old Documents worker test now supplies the required trusted agent
  identity.
- One existing Chatbot Builder fixture was marked as `chatbot_runtime`, so its
  browser-RLS assertion tests the intended runtime rather than an unavailable
  LLM agent. No chatbot runtime implementation or routing was changed.
- The database-only local stack had no Realtime partition for the current date.
  A local managed-schema test fixture restored that runtime prerequisite; it is
  not an application migration and was not applied remotely.
- Graphify's indexed commits did not cover this module. Caller/impact checks
  were verified locally; both production retrieval callers pass the trusted
  agent ID.

## Scope

Implements the first three agreed steps: a saved Optica test baseline, a
deterministic duplicate/conflict review, and explicit FAQ/document selection per
native AI agent. This is not the later semantic-retrieval or saved Test-screen
regression-suite feature. Production, Oracle and PSDF routing are out of scope.

Branches: `knowledge-reliability-backend` and `knowledge-reliability-ui`.
Staging project: `acifbsuxmpdtlhbsvhlj`.

## Where to use it

1. **Knowledge & AI → Q&A → Review duplicates and possible conflicts.** Compare
   both answers, their sources and branch labels. Use Find this question to
   locate and edit the original entry. Nothing is deleted or published by the
   review itself.
2. **Knowledge & AI → Behavior → Agent knowledge sources.** Choose all
   organization knowledge or selected FAQs/documents, then Save selection.
   Select across server-paginated search results; selection survives page
   changes. An empty selected set means no FAQ/document evidence, not all.
3. **Knowledge & AI → Test.** The same trusted agent scope is used for lookup
   and generated FAQ answers. A document selection includes only its published
   Q&A, not raw uploaded text or extraction drafts. Disabled documents/answers
   remain unavailable, even when selected.

These settings do not activate an agent, change credentials/models, alter the
Behavior enable toggle, connect numbers, or modify an independently configured
Shopify/product lookup tool. All mode includes newly published content; selected
individual FAQs do not automatically include new FAQs. Selecting a document
includes its subsequently published answers.

## Compatibility and security

- No selection row preserves existing all-knowledge behavior. Only the Optica
  staging demo is deliberately switched to its existing 15 published FAQs.
- Owner/Admin only. Native AI agents only; human, external Node chatbot and
  Chatbot Builder runtime identities are excluded.
- Source IDs are checked against the organization. Scope is applied before the
  12-candidate retrieval limit, not after it. Saved revisions prevent stale tabs
  from overwriting another administrator's changes.
- Private RPC-only selection table. Maximum 500 FAQ IDs and 100 document IDs.
- Live service-role retrieval now requires the trusted agent ID. The two known
  runtime callers supply it. Admin-only organization-wide diagnostic lookup is
  retained for compatibility.
- Review detects equal normalized questions/aliases with overlapping textual
  branch scopes. Same-answer pairs are potential duplicates; different-answer
  pairs are possible conflicts, not an automatic determination of truth. It does
  not detect every semantic contradiction or replace fact approval.

## Saved baseline

- [FAQ snapshot](knowledge/optica-faq-baseline.json): existing staging content,
  not new independently verified business claims.
- [45 test cases](knowledge/optica-baseline-cases.json): common FAQs,
  follow-ups, topic switches, unsupported requests and English/Urdu/Roman Urdu.
- [Pre-change results](knowledge/optica-baseline-results.json): 39/45 expected
  retrieval/language checks passed. No provider calls or messages.

Recorded gaps: two Roman Urdu detections, the follow-ups “its timings” and “And
Sunday?”, an opening-hours paraphrase, and a booking-intent question that
retrieves appointment information. The booking case needs a generation-policy
check; matching a walk-in FAQ alone does not prove an actual booking was
promised. These are baseline observations for the next answer-selection phase,
not claims that six generated answers were tested and wrong.

Run from the backend root:

```powershell
deno run -A --config supabase/functions/deno.json scripts/run-knowledge-baseline.ts
deno run -A --config supabase/functions/deno.json scripts/run-knowledge-baseline.ts --staging --scoped
```

Local fixtures are transactionally rolled back. The staging path is read-only,
has a fixed project/organization/agent allowlist and performs no provider or
messaging operations. Some older imported FAQs lack a source key, so the report
maps their existing canonical questions to the fixture's logical keys without
rewriting customer data.

## Repository reconciliation and migration

The backend branch starts from `6cee2e1`, the deployed Knowledge/Shopify staging
foundation, which already contains `origin/meta_vista_backend`. The remote
staging database also had the following three calling migrations. Their original
files and matching schema sources are carried forward unchanged from
`whatsapp-calling-inbound-backend`; they must not be reapplied or have their
remote history reset:

- `20261226205608_whatsapp_calling_inbound_final.sql`
- `20261226210550_whatsapp_calling_claim_fence.sql`
- `20261227101200_whatsapp_calling_private_expiry.sql`

The new knowledge migration was generated with `npm run db:diff`. With explicit
user approval, only this new local migration was repaired to remove unrelated
Supabase revoke noise and add RPC ACLs omitted by the diff tool. The exact
inverse of the local-only unrelated revokes restored local permissions. No
existing applied migration was edited and no remote history repair is
authorized.

## Rollout and rollback

1. Confirm the linked staging ref and take a fresh, verified encrypted backup.
   The staging operations script backs up affected database data, the demo agent
   and function definitions, with configuration fingerprints. No Storage files
   are changed by this slice. Deployed Edge Function sources are backed up too.
2. Run focused authorization/retrieval tests and full backend/frontend
   validation.
3. Confirm the migration dry-run proposes only the new knowledge migration.
4. Deploy backend schema and both `knowledge-ai` and `agent-client` together,
   before the UI. Do not save selected scopes while an old runtime is deployed.
5. Configure the inactive staging Optica demo through the authorized RPC,
   compare configuration/content fingerprints, rerun the baseline and inspect
   review.
6. Merge/deploy the UI to staging only. Main/Oracle require separate approval.

Operational commands after the correct staging link is confirmed:

```powershell
node scripts/knowledge-reliability-staging.mjs backup
node scripts/knowledge-reliability-staging.mjs select-demo
node scripts/knowledge-reliability-staging.mjs verify
```

To undo a source selection, save All mode for that agent; do not delete FAQ or
document data. The UI can be rolled back independently while retaining the
selection. Do not roll back only the backend caller: coordinate the RPC contract
and saved function sources. Preserve the new table/data during rollback and use
the verified backup for a reviewed restoration if necessary.
