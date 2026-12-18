# Organization feature controls — Trello 106

Tracking: https://trello.com/c/fiXtKThN

Staging only: acifbsuxmpdtlhbsvhlj. Main and Oracle production are out of scope.

## Behavior

- Super Admin → organization → Features and integrations: AI module and WhatsApp
  Web use the existing audited, revision-checked switches.
- WhatsApp Web disabled blocks pairing/relink and new outbound human/chatbot
  submissions. Incoming messages, linked device sessions and history remain.
  Control revisions invalidate delayed bot output. Already-authorized external
  work may finish; re-enable never replays failed/cancelled work.
- AI disabled blocks native agents, Q&A, Documents, Behavior, Test, automated
  replies and provider-backed preview/draft work. Saved configuration, originals
  and knowledge remain. Human and deterministic Cloud API chatbot actors are
  unaffected. Media preprocessing is a separate existing capability.
- Existing availability overrides remain. Existing organizations receive AI
  availability to preserve current access; new organizations default both off.
  Re-enable does not activate an agent, pair an account or send messages.

## Implementation

Branches: codex/trello-106-org-controls-backend and
codex/trello-106-org-controls-ui.

Private runtime authorization plus restrictive RLS and final dispatcher checks
enforce the switches independently of browser UI. AI output persistence is
serialized with the settings revision. Document workers and QR claims recheck
availability. Ordinary attachments do not require the private document parser.

Schema sources generated the main migration. Two local regression fixes use
additional generated migrations rather than rewriting applied local history.
Generated billing/public/storage types are synchronized to the UI.

Preserve staging's existing Shopify/legacy FAQ pilot tools and forced retrieval
when deploying agent-client. Target only agent-client, knowledge-ai,
knowledge-documents, whatsapp-dispatcher and instagram-dispatcher. Do not
redeploy unrelated webhook routing or change flags, credentials or bindings.
Backend branch includes the already-deployed Trello 104/105 foundation.

## Verification

Full frontend validation: 560 tests, lint (baseline warnings only), type-check,
production build. Full backend code validation: function type-check, existing
voice-service and plugin validation. Focused mocked runtime tests: 48 passed.
Full database suite ran; affected failures were isolated to default-dependent
fixtures, the document storage ACL and the pending-status merge edge case. Rerun
the affected suites after fixes; retain their logs as delivery evidence.

Staging smoke script: scripts/feature-controls-staging-smoke.sql. It is
rollback-only, creates no messages and calls no providers. Compare before/after
fingerprints for AI configurations, bot bindings, QR sessions and document
settings. No customer sends, pairings, agent activation or paid tests.

## Rollback

Private staging schema/state/function-source backup is retained outside Git,
with a verified Windows CurrentUser-encrypted archive. Restore compatible
function/UI versions if needed, but keep the backend send gates until feature
states are reconciled. Do not drop retained data, log out devices or silently
release old failed output. Production needs separate approval.

## Staging delivery evidence

- Backend implementation: 7b83625; UI: bedb8a6, fast-forwarded into
  meta_vista_frontend. Backend remains on its feature branch and is deployed
  selectively: merging the old backend staging baseline would also redeploy
  unrelated webhook pilot routing. No Main merge.
- Applied generated migrations 20261218192649, 20261218193845, 20261218194621 to
  the confirmed staging project only.
- Full database run: 72 files; after fixing the concrete failures, all eight
  affected legacy suites passed. Final feature-control suite: 32 assertions
  passed, including successful fenced AI persistence and disabled final send.
- Remote rollback-only smoke passed. Before/after fingerprints confirm all 13
  organizations, six AI configurations, one bot binding, two QR sessions and
  document settings unchanged. Existing integration overrides are preserved; AI
  availability initialized for 13 existing organizations.
- Deployed ACTIVE function versions: agent-client 164, knowledge-ai 5,
  knowledge-documents 3, whatsapp-dispatcher 54, instagram-dispatcher 95.
- Live-device/user acceptance remains a review step; no accounts paired,
  customer messages sent or provider calls made for acceptance.
