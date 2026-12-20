# Knowledge & AI and organization controls — production

Scope approved on 20 December 2026: promote the selective Agents foundation,
Trello 104 Q&A/Behavior/Test, Trello 105 reviewed documents, and Trello 106
organization AI/WhatsApp Web controls to Main and Oracle. Do not merge the full
staging branch. Existing organization settings and automation bindings remain.

Tracking: https://trello.com/c/fiXtKThN (106). Release branches:
`codex/knowledge-controls-production-backend` and
`codex/knowledge-controls-production-ui`.

## Backups and target

Verified target: Oracle `92.5.160.129`, application `/home/ubuntu/wababase`.
Fresh full PostgreSQL dump, schema, roles (without passwords), catalogue and
checksummed manifest are private under
`/home/ubuntu/wababase/backups/knowledge-controls-production-20261220`.
Additional immediate predeployment dumps and previous function/router/env files
are retained there. A verified Windows CurrentUser-DPAPI encrypted copy of the
initial database backup is outside Git under
`.codex/backups/knowledge-controls-production-20261220/database-before.dpapi`.
This database backup does not include Storage file bytes or external services.

## Validation

- Schema-only, capped no-network Oracle clones: original Main baseline and
  candidate; no customer data, provider keys or live webhooks copied into tests.
- Candidate database suite: 70 files, 62 passed. Eight unchanged baseline
  failures were reproduced against the original schema/tests and compared by
  exact failure labels/errors: existing grants, missing media-bucket fixtures
  and billing-summary expectations. No new regression remains. Detailed results
  are private in `validation.json` and `baseline-validation.json`.
- Updated the legacy chatbot test fixture to explicitly enable its AI module;
  feature-off authorization has separate tests. No production setting changed.
- Backend full code/plugin/voice validation passed; DB suite ran separately.
- Focused runtime suite: 69 tests passed, using mocked providers and a separate
  empty SQL-tool fixture over a temporary SSH tunnel/internal-only network.
- Frontend full validation: 539 tests passed, database-type sync, type-check,
  production build; lint has 404 pre-existing warnings and zero errors.
- Retained the existing Oracle voice-note multipart filename/Opus MIME fix;
  reviewed its live source hashes before adding the new dispatcher gate.

## Backend delivery

Applied exactly five reviewed existing additive migrations (104/105/106), plus
schema-source ACL reconciliation for Oracle's permissive default privileges. The
first transaction rolled back entirely because direct cron table updates are not
permitted; the retry uses `cron.alter_job` and completed successfully. No
already-applied migration was edited. Generated billing/public/storage types
were produced from the isolated applied schema and synchronized to the UI.

Installed scoped Edge files and the dedicated document import-map routing.
Retained existing auth, webhook routes, credentials and service destinations. No
Node, bridge, campaign-worker, PHP or voice-service deployment. The new
endpoints return HTTP 401 without a user token. The document scheduler was held
until functions were ready, then enabled with an empty queue.

Existing organization extra/settings, availability overrides, AI configurations,
Cloud API chatbot bindings and linked sessions compare unchanged. Existing
organizations retain AI access via explicit availability rows; new organizations
default AI and WhatsApp Web off. Document-processing flags remain off unless
explicitly enabled; live knowledge bindings are owner opt-in. No FAQ import,
agent activation, number pairing, paid provider call or customer send occurred.

## Rollback

Keep the previous frontend image and Edge backup. Prefer reverting UI while
retaining additive schema, saved knowledge and pause/disable-aware backend
gates. Never reset deliveries, replay queued failed output, log out paired
sessions or silently enable disabled organizations. Stop document
selection/processing before any incompatible backend rollback and retain all
originals and event evidence.

## Completed Main and Oracle delivery

- Backend Main application/release commit: `6203e31`. UI Main commit: `aeb3c45`.
  Both separate feature branches are pushed. Main was fast-forwarded
  selectively, not merged wholesale from staging. Follow-up evidence commits do
  not change deployed application code.
- Both Vercel checks succeeded for the UI commit. Public Social Connect serves
  `knowledge-BNvRfAe_.js`, containing document and preview endpoints, and its
  client still targets `socialbase.socialconnect.vastech.biz`.
- Oracle frontend release:
  `/home/ubuntu/socialconnect-frontend/releases/knowledge-controls-aeb3c45`.
  Existing production build configuration was copied without exposing keys.
  Image:
  `sha256:63550e4f0b27014d370922663b9e6d2dfe353dbfa57eedd85a719fabc6102067`.
  Container health is healthy; health, login and Knowledge deep links
  return 200. The previous image/release is retained unchanged for rollback.
- Live rollback-only smoke passed for new disabled defaults, AI disable/stale
  output, private runtime RPCs and ordinary-media access. No messages created.
  The dump archive passes `pg_restore --list`; encrypted backup round trip
  passed.
- Final state comparison preserved all existing organization settings and
  availability overrides, agents, chatbot bindings and QR sessions. No knowledge
  bindings were activated. Document uploads remain explicitly opt-in, not
  automatically enabled for existing organizations.
- Core Supabase services and both bridges remain healthy; no Node/PSDF/campaign
  or voice-service restart. All three disposable database fixtures were stopped
  and the temporary SQL-tool tunnel closed. Their protected test evidence
  remains.
- No live customer sends, provider charges, pairing, production FAQ import or
  real-user browser acceptance was performed in this release. Owner review can
  begin in Knowledge & AI; Super Admin controls are under each organization's
  Features and integrations screen.
