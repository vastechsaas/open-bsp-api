# Knowledge answer selection — staging follow-up

## Scope

Backend branch: `knowledge-answer-selection-backend`, based on staging
`15b35b3`. Staging project: `acifbsuxmpdtlhbsvhlj`. No schema, types, frontend
or provider configuration changes. No Main/Oracle deployment, WhatsApp sends or
PSDF routing changes. Existing FAQ content and selected sources remain
unchanged.

## Changes

- Recognize the Roman Urdu phrases about Sunday opening and appointment needs.
  Explicit language requests and the saved language allowlist still take
  priority.
- Resolve short schedule follow-ups from recent customer **questions**, then
  fetch fresh facts. Never reuse a previous generated answer as evidence.
- Preserve exact aliases first. Try at most three scoped lookups, including
  bounded connective cleanup and a schedule paraphrase where appropriate.
- Keep doctor schedules separate from retail hours. General doctor timings
  cannot confirm availability on a named weekday. General shop hours must not be
  presented as a confirmed individual branch schedule.
- In the native FAQ Test path, booking requests return a localized explanation
  that this preview cannot book or confirm an appointment, without a paid
  provider call. Informational and negated booking questions retain their normal
  lookup path. Existing live tools are not disabled or changed; instructions
  require a completed authorized action before claiming any booking succeeded.
- Keep customer-facing answers concise and limited to the current question.

## Validation

- `npm run validate:quick`: passed.
- `npm run validate`: passed; 73 SQL files / 1,820 database checks, Deno
  lint/type checks, plugin checks and voice-service tests/lint/build.
- Focused context, sources, query-plan, preview and Shopify isolation tests:
  **31 passed**, including the 10 new regression checks. Provider responses
  mocked.
- Corrected staging baseline: **45/45**, zero paid calls or messages. See
  [results](knowledge/optica-answer-selection-results.json).

The previous 39/45 reports exercised raw SQL candidates plus `selectEvidence`,
not the complete `knowledgeContext` path. The new harness prefetches each
planned query's real, agent-scoped DB candidates in a read-only transaction and
runs the actual runtime context function against those results. It rejects
unplanned queries and wrong scopes. This is a harness correction as well as a
runtime fix; the old six flags must not be represented as six independently
proven runtime bugs. For example, connective cleanup could already help “And
Sunday?” in the old runtime.

These checks establish retrieval and language selection, not model answer
quality. No new paid model requests were made: the computer-use check found
Chrome at its profile picker rather than an authenticated staging Test screen. A
signed-in owner should review the generated examples below before requesting
production rollout.

## Manual generated-reply review (Test screen only)

Open staging Knowledge & AI → Test, select the inactive Shop Optica FAQ agent in
PSDF ChatBot to Chat Center, and enable Generate with AI. Leave live replies
off.

1. `Sunday ko shop khuli hoti hai` — Roman Urdu in Latin letters, Sunday shop
   hours.
2. `appointment leni zaroori hai` — Roman Urdu, approved walk-in requirements
   only.
3. `Where is your Islamabad branch?` then `What are its timings?` — direct
   address; general hours clearly qualified when no branch-specific hours are
   confirmed.
4. `What are your shop timings?` then `And Sunday?` — Sunday retail hours only.
5. `What time do you shut the store?` — approved shop closing time.
6. `Please book an appointment for me` — cannot book/confirm; no paid call or
   claim that a booking happened.
7. `Doctor timings?` then `And Sunday?` — no invented Sunday doctor
   availability.

## Deployment and rollback

Staging deployment completed at code commit `4788fd9`: both `knowledge-ai` and
`agent-client` were deployed successfully to the approved project. The feature
branch and `meta_vista_backend` contain the code; Main remains `efa45db`.
Post-deploy read-only baseline again passed 45/45. The safety verifier confirmed
all agent/org settings, phone routing and FAQ/document content were unchanged,
with 15 selected FAQs, zero documents and source selection revision 1. Public
API smoke checks returned scoped lookup 200 with exact evidence, anonymous
source access 401, and unauthenticated Test access 401. Downloaded deployed
bundles were compared with the committed context and query planner. Generated UI
replies remain pending an authenticated staging browser session.

Both `knowledge-ai` and `agent-client` bundle the shared context, so deploy both
to the confirmed staging ref after validation. There is no database migration.

Fresh encrypted configuration/content backup verified at
`before-2026-12-31T12-03-25-141Z.dpapi` in the local secure-backups directory.
Pre-deploy Edge Function sources are retained separately under
`knowledge-answer-selection/20261231/{knowledge-ai-before,agent-client-before}`.
Do not commit secrets or backup payloads. Rollback redeploys both saved bundles;
no data restore is needed for this code-only slice.

After deployment, re-run the read-only baseline and the staging safety verifier.
The demo must stay inactive, live knowledge disabled, 15 selected FAQs, zero
documents, source revision 1. Production promotion requires separate approval.
