# Incoming WhatsApp Calling — feature branch

Status: implemented for local/mocked verification; **not merged or deployed**.
This is human inbound audio on official WhatsApp Cloud API numbers, not the
unofficial QR connector and not an AI voice agent. No outgoing initiation,
recording, transcription, customer callback or automatic text message exists.

## Branches and references

- Backend: `whatsapp-calling-inbound-backend`, based on the existing staging
  dependency branch `codex/trello-106-org-controls-backend` at `806eec0`. It
  contains staging `f05e55b` plus the already-delivered Knowledge/controls
  schema required by the current frontend. The staging ref itself was not
  updated.
- Frontend: `whatsapp-calling-inbound-ui`, based on staging `4c0a9cf`.
- [Trello #108](https://trello.com/c/TxiNc1K7).
- [Research and proposed diagrams](https://github.com/vastechsaas/open-bsp-api/tree/whatsapp-calling-design-docs/docs/features/whatsapp-calling).
- [Meta inbound call contract](https://developers.facebook.com/documentation/business-messaging/whatsapp/calling/user-initiated-calls).

No staging/Main merge, deployment or business-number reconfiguration is approved
by this branch. Existing tenant settings and deterministic PSDF chatbots remain
unchanged. Do not point a live number at this implementation to validate code.

## Implemented flow

1. Existing webhook verification authenticates the raw request. `calls` changes
   take a separate durable path **before payload logging or media processing**.
   They never become messages or trigger bots/dispatchers. Mixed message changes
   continue through the original path.
2. An exact connected Cloud API phone/WABA mapping and active tenant are
   required. Provider events deduplicate transactionally;
   termination-before-connect stays terminal. Calls attach only to an existing
   matching conversation episode, never reopen/assign it or create synthetic
   chat messages. Unknown callers can appear to organization-wide human roles
   without exposing them to restricted agents lacking a visible conversation.
3. Safe metadata is durable in `whatsapp_calls`. Its WAL/Postgres Changes
   publication supplies Realtime notifications under SELECT RLS; an authorized
   reread after reconnect and bounded active polling are the recovery path. This
   uses durable WAL rather than the separate application outbox proposed in the
   design; a disconnected/offline browser is not guaranteed an incoming alert.
4. A short per-browser claim releases SDP only to the current authorized human.
   Same-call row locks, per-human claim fencing, revision checks and request IDs
   prevent competing answers and duplicate provider actions. SDP, connection
   leases and action records are private and are not published through Realtime.
5. The browser asks for microphone permission before claiming, negotiates a
   receive/send audio peer using short-lived TURN credentials, calls
   `pre_accept`, waits for WebRTC connection, then calls `accept`. Its
   microphone and playback stay muted until the provider confirms acceptance. A
   permission prompt is not an answered call. Answering one call does not take
   over the text conversation.
6. Hang-up/remote termination/scope changes stop tracks, peer and timers. An
   authenticated scheduled cleanup handles orphaned/uncertain calls with bounded
   termination attempts, never redial or automatic acceptance. A missing final
   outcome remains unknown and can converge on a later provider termination.
7. The global floating call widget survives sidebar navigation, includes mute,
   hang-up and an audio-autoplay recovery button, and shows paginated authorized
   call history (current conversation when selected, otherwise the
   organization).

## Explicit activation gates — OFF by default

These are setup requirements for a **later approved isolated test**, not actions
performed during development:

- Backend `WHATSAPP_CALLING_ENABLED=true` **and** exact organization UUIDs in
  `WHATSAPP_CALLING_ORGANIZATIONS` (comma separated; no wildcard).
- A connected number has an explicit `whatsapp_call_settings` row with both
  `enabled` and `capability_confirmed`. Only the service-role provisioning RPC
  `configure_whatsapp_calling` can change it; it does not enable Calling at
  Meta. Absent rows are disabled. No existing settings are backfilled or
  overwritten.
- `WHATSAPP_CALLING_ICE_URLS`: approved comma-separated TURN/TURNS relay URLs.
  `WHATSAPP_CALLING_TURN_SECRET`: the private Coturn REST secret. No usable
  relay configuration means claiming fails closed; no relay was provisioned
  here.
- `WHATSAPP_CALLING_WORKER_TOKEN`: dedicated worker secret. Match it to Vault's
  `whatsapp_calling_worker_token`; existing `edge_functions_url` supplies the
  function base. Never put this token in frontend configuration.
- Frontend `VITE_WHATSAPP_CALLING_ENABLED=true` only on the approved test build.
  Off means no new call queries/subscriptions/widget.
- Meta Calling eligibility, `calls` subscription, correct routing and number
  calling settings must be independently verified. No subscription or capability
  change was made here. Per-number credentials are preferred; existing system
  token fallback and optional `messaging_account_id` are supported server-side.

Cloud API control uses the repository's v24.0 baseline. No Meta credential, SDP,
TURN secret or raw provider error body is logged or exposed in public metadata.

## Conservative prototype timings and shutdown policy

These need review and a controlled audio proof, not silent production adoption:

- Ring deadline: provider event timestamp + 45 seconds.
- Claimed/active control lease: 45 seconds; browser heartbeat every 10 seconds.
- ICE gathering: 8 seconds; connection wait: 10 seconds; each Meta request: 8
  seconds.
- Coturn REST credentials: 10 minutes. Longer calls and refresh/restart behavior
  must be proven before promising a supported call duration.
- Cleanup schedule: every 10 seconds, at most five claims per invocation, three
  termination attempts per orphaned call, spaced at least 20 seconds apart.
- Missing worker secrets cause no external request; pending sessions remain
  available for later cleanup. The dedicated cleanup route still works with
  setup disabled. Do not remove worker credentials while active calls exist.
- Access revocation, tenant archive, disabled per-number settings or an
  unhealthy heartbeat stop local capture; cleanup ends orphaned provider
  sessions. Calls already authorized/in flight can finish that request. No grace
  period is promised.
- A browser reload/close loses the peer; it does not reconstruct media from DB
  state. Navigation within the app retains it. No background/mobile guarantee.

## Local verification

The shared local database is ahead of staging. It was not reset or repaired. Use
an isolated local database built from this branch's migrations; the development
instance used port 54342 and had no production credentials or configured
webhook.

```powershell
# Local Docker database ONLY; never substitute a hosted project here.
$env:SUPABASE_DB_URL = 'postgresql://postgres:postgres@127.0.0.1:54342/postgres?sslmode=disable'
node node_modules/supabase/dist/supabase.js test db --db-url $env:SUPABASE_DB_URL supabase/tests/whatsapp_calls.sql
npm run validate:quick
npm run validate

cd supabase/functions
deno test -A whatsapp-calling/core_test.ts
```

Generate migrations from schema sources. Three generated migrations retain the
initial implementation, a subsequent claim fence and independent private-data
expiry; no applied migration was rewritten. Types were generated/synchronized
after aligning the isolated local database with the existing Knowledge/controls
dependencies and the calling schema. The claim-body correction does not change
signatures or types. The initial diff had unrelated revoke noise removed and
new-object grants, cron/publication metadata retained explicitly, as the schema
tool omits these deployment details.

## Verification evidence

- Calling database fixture: 56 assertions passed, including revocation,
  competing sessions, terminal-event ordering, bounded retries, RLS, pagination,
  and private SDP expiry without a worker.
- Mocked Meta/parser/relay tests: 7 passed. No real calling request was made.
- Full backend non-database checks passed: function/plugin lint and types,
  voice-service tests/lint/build. Backend quick checks passed before dependency
  alignment; full checks use the compatible dependency base named above.
- After adding inert local seed data (billing catalogue plus a loopback port-9
  webhook destination, never a hosted URL), the complete database suite ran 73
  files / 1,840 assertions. One unchanged `chatbot_flows.sql` expectation fails:
  test 25 expects an RLS error string but gets the existing AI-agent
  tenant-validation error instead. The attempted operation remains rejected;
  calling code does not change that table, test or validation function. Do not
  report the whole backend suite as green or change unrelated chatbot behavior
  to satisfy that assertion.
- Generated types are synchronized and verified against the isolated database.
- Pinned dependency installation reported existing audit advisories; no package
  or lock file was updated and no automatic audit fix was run.
- No browser visual acceptance, Meta number-eligibility test, two-way live audio
  test, TURN deployment or hosted migration/deployment is claimed.

## Remaining acceptance before staging merge

Review access/timing/shutdown policies, provision isolated TURN, select an
eligible test number and obtain approval for test calls. Prove ringing, reject,
two-way audio, mute, hang-up, two-agent races, restricted/revoked access,
relay-only NAT, autoplay, network loss, browser close/reload and a long call.
Measure setup latency and audio quality. Mocked success and database tests are
not live media proof.

Keep the feature branches unmerged until this review/testing is accepted. A
later production rollout also needs a backup, operational monitoring and
separate approval.
