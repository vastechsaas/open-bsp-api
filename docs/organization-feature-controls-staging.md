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
