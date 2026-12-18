# WhatsApp Web production rollout

Scope: selectively promote the reviewed staging connector, sender-direction fix
and predefined text-chatbot transport. Do not merge TikTok, Knowledge/AI or
document features. User approved connection setup for all existing production
organizations; pairing numbers and activating chatbots are separate actions.

## Components and isolation

- Oracle application: `92.5.160.129`, `/home/ubuntu/wababase`.
- Dedicated production bridge: `/opt/openbsp/whatsapp-web-production`, loopback
  `8097`, HTTPS `/whatsapp-web-production`. Staging retains port `8096` and its
  separate token, sessions, volume and route.
- Reviewed ARM64 direct-only bridge image:
  `sha256:3c91f31e1cbe200bd093fe27f9b9ba5c0b08bc8e06ea05cbdb6eeb5e2dee321b`.
- Node API/worker on `130.61.190.252`: reviewed QR-capable runtime image
  `sha256:6018742a15f2458d4c2fb266e88bcde6d96e389a6de0ba6614b0b98fc2449984`.
  Retain all three existing Compose overlays plus the QR image overlay. Keep
  existing lifecycle tenant flags, credentials and Cloud API bindings unchanged.
- No campaign, PHP chatbot, voice, broker or staging service deployment.

## Database and source

Promote only the four existing WhatsApp Web migrations dated November 29,
December 3 and December 8, 2026. Oracle has no Supabase migration-history table:
record exact migration hashes in the protected release manifest; do not replay
the entire hosted migration history. Commit the enum addition before using it.

`scripts/whatsapp-web-production-acl.sql` reapplies the existing schema-source
permissions on the six new QR tables. Oracle's permissive default table grants
must not give browser roles access to private bot routing. No old migrations
were edited. Regenerated types include billing, public and storage and are
synchronized with the frontend. Narrowed JSON assertions follow the generator's
NOT NULL types.

Backups, previous source/environment and deployment evidence are private under
`/home/ubuntu/wababase/backups/whatsapp-web-production-20261218`. Node backups
and previous image information are under
`/opt/chatbots/whatsapp-web-production-20261218`. Never commit these backups or
environment files.

## Validation and known baseline differences

- Backend full code/plugin/voice validation passed, with database checks run
  separately against a schema-only, no-network disposable Oracle clone.
- Both QR SQL suites passed. The wider 67-file database run passed 59 files.
  Remaining eight files identify existing Oracle grant differences, missing
  storage-bucket fixtures and billing-summary fixture differences; this is not a
  claim that the full database suite is green. Relevant private logs are
  retained.
- Ten focused Deno tests passed (bridge auth, scoped identity, bounded bodies,
  uncertain-send behavior and QR chatbot contracts).
- Node: 9 boundary/routing tests, 57 core tests, 5 linked-device contract tests
  and 5 integration tests passed. Integration used disposable, no-network
  Postgres/Redis and mocked external transport; no production fixtures or sends.
- Frontend: 520 tests passed; lint had existing warnings and no errors. After
  regenerated types/router corrections, type-check and production build passed.
  Eight focused connector/chatbot tests passed after copy clarification.
- Existing dependency audit warnings were not changed by this rollout.

## Availability and activation

Oracle's authenticated maintenance endpoint returned 200 with zero QR accounts;
unsigned bridge callbacks returned 401. Browser access to private QR bot tables
was denied. All 25 current organizations have connection setup enabled; future
organization catalogue default remains off. Other integration settings were
preserved. No numbers were paired and no messages were sent.

QR chatbot code is installed, but enrollment remains explicit per account:
provision its own Node tenant, exact backend/Node connection mapping and account
allowlist, then select and activate a supported text flow. Never reuse a Cloud
API tenant or assume enabling the integration activates a chatbot. Existing bot
accounts retain their routing. Interactive templates/campaigns and history
import are not supported by the unofficial linked-device connector.

Super Admin follow-up: [Trello #106](https://trello.com/c/fiXtKThN). Existing
per-organization integration controls use the shared catalogue; verify their
dynamic rendering before introducing any duplicate permissions system.

## Rollback

Disable new connection setup first through the integration controls. Preserve
existing sessions/history and resolve uncertain sends before any retry. Restore
only the backed-up changed Edge files/environment and previous compatible Node
image using the full Compose overlays. Keep additive schema and evidence. Never
reset paired sessions, replay customer webhooks or resend messages as rollback.
Public frontend stays on Vercel; Oracle's local frontend copy is separate.

## Completed deployment evidence

- Main application commits: backend `0953139`, UI `34e4596`, Node `0c8d175`.
  Separate production feature branches are retained in each repository.
- Both Vercel commit checks succeeded. The public domain serves the new
  `whatsapp-web-AWOBDNL4.js` route chunk, including the QR management endpoint;
  its application router includes WhatsApp Web. An unchanged bootstrap asset
  filename is not evidence that the application deployment is stale.
- Oracle local frontend image:
  `sha256:ac67004205d4d931f340017a3298c412dbe0469f29079ca997098336de23f7ce`.
  Health, login and WhatsApp Web deep links returned 200. Its compiled code uses
  Oracle, not either hosted Supabase project. The prior candidate image remains.
- Node API readiness returned 200; the worker runs the reviewed image. Existing
  Cloud API bindings remain two, and no linked-device tenant was enrolled.
- Production and staging bridges are separately healthy. Oracle Edge has no
  restart loop. Final production counts: 25 setup-enabled organizations, zero QR
  accounts, dispatches or chatbot jobs. Disposable test containers were removed;
  protected backups and validation logs remain.
- No live-device pairing/delivery test was performed in this rollout. An Owner
  can now open **Integrations → WhatsApp Web** to pair an authorized account.
  Per-account QR chatbot provisioning/activation is still a separate operation.
