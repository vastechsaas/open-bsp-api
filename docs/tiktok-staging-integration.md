# TikTok integration — staging

## Scope and approach

- Backend: `codex/tiktok-integration-backend`, based on `meta_vista_backend`.
- Frontend: `codex/tiktok-integration-ui`, based on `meta_vista_frontend`.
- Upstream TikTok behaviour was reviewed at backend `cf7c951` and UI `ca9f841`.
  This connector is adapted to our existing contact/message model; upstream's
  unrelated database redesign and personal-channel permission model are not
  imported.
- Organization Owners connect/reconnect/disconnect in Integrations → TikTok.
- Shared Chat Center supports text/image DMs and text replies to public
  comments. Incoming images/videos use private organization media storage.
  Unsupported native message variants show a safe placeholder rather than raw
  JSON.
- TikTok replies are subject to its provider permissions, regional availability,
  48-hour messaging window and ten-reply allowance after an incoming DM.
- TikTok is a new catalogue entry, disabled by default. Super Admin can enable
  it per organization. Disabling management does not interrupt connected
  messaging.
- No TikTok campaigns, public onboarding links, video sending, automated
  bot-engine deployment, Main changes or Oracle deployment are included.

## Security and reliability

- Access/refresh tokens are stored only in backend-only RLS-protected tables,
  never in address profiles, tenant responses, activity logs or frontend state.
- OAuth is authenticated, server-state-bound to the initiating Owner and
  organization, single-use and expires after ten minutes. The redirect is
  deployment-configured.
- Signed webhooks verify the exact raw bytes, timestamp, app and account
  mapping.
- Inbound persistence is transactional and deduplicated by account/message
  identity.
- Outgoing work loads the authoritative message; claims and final send
  authorization are idempotent. The backend enforces connection state, reply
  window and allowance.
- A send timeout is uncertain, not automatically retried. Check TikTok before
  sending a replacement. Explicit provider rejection remains a definite failure.
- Refresh has a lease/revision guard and does not reconnect a disconnected
  account. The four-hour sweep processes bounded batches; invalid grants require
  reconnection.

## Staging configuration

Target: `acifbsuxmpdtlhbsvhlj` only.

Configure Edge Function secrets from the **TikTok API for Business**
application:

- `TIKTOK_APP_ID`: developer App ID accepted by the Business API.
- `TIKTOK_APP_SECRET`: matching developer App secret.
- `TIKTOK_SCOPES`: comma-separated scopes actually approved for this
  application. Do not request upstream's broad publishing/advertising scopes
  unnecessarily.
- `TIKTOK_REDIRECT_URI=https://vistagalaxy.vastech.biz/oauth/tiktok`

Register that exact redirect URI in TikTok. Configure the app's DIRECT_MESSAGE
and COMMENT webhook subscriptions to:

`https://acifbsuxmpdtlhbsvhlj.supabase.co/functions/v1/tiktok-webhook`

Webhook subscriptions are app-wide. Check existing destinations first: use an
isolated staging app and do not overwrite a production subscription. The
connector does not change subscriptions automatically. TikTok Business Messaging
product approval is separate from ordinary Login Kit access.

## Deployment and verification

1. Review the generated additive migration. The shared service enum is extended,
   not recreated; unrelated generator grant/trigger noise has been removed.
2. Back up staging schema and integration settings; verify the linked project.
3. Apply the migration, deploy tiktok-management, tiktok-webhook and
   tiktok-dispatcher.
4. Deploy the dependent staging UI. Keep TikTok disabled for ordinary
   organizations.
5. Verify unauthenticated requests are rejected and no credentials appear in
   RPC/REST.
6. Enable TikTok only for an isolated test organization, connect a consenting
   test Business account, verify an inbound DM/image/comment and a controlled
   reply. No actual customer messages should be sent as part of automated tests.
7. Record checks, commits and configuration blockers below.

## Evidence

- Generated migration: `20261129125706_tiktok_integration.sql`; applied locally.
- Initial focused SQL: 53 assertions passed (TikTok plus integration
  availability).
- Signature/normalization/precision/API adapter and dispatcher tests: eight
  passed.
- Full database regression: 67 SQL files, 1,616 assertions passed. The initial
  full validation's database connection terminated; rerunning only its database
  phase passed. Deno checks/lint, plugin checks and voice-service tests/build
  passed.
- Frontend OAuth/availability tests: two passed.
- Frontend suite passed 524 assertions. The known isolated compact-composer
  subprocess hung; its nine tests passed separately with isolation disabled.
- Production frontend build passed; final repository validation is recorded at
  delivery.
- Supplied client-key/secret file was checked without exposing values. Business
  API webhook listing returned code 40002 (invalid developer app_id); no
  subscriptions or credentials were changed. Correct Business App ID/secret and
  approved scopes are required before a live account test.
- Staging schema/settings backups were taken outside the repository.
- Staging migration dry run lists only the new TikTok migration.
- The migration and all three TikTok functions are now deployed to staging. Live
  unsigned webhook / unauthenticated dispatcher / unauthenticated management
  checks returned 403 / 401 / 401.
- UI commit `d4486c0` is pushed on its feature branch and merged into
  `meta_vista_frontend`. Build and database-type synchronization passed. The
  three new lint errors were fixed and affected files rechecked; existing
  repository warnings remain.
- Final dispatcher review found and tested a refresh/duplicate-hook race.
  Dispatch ownership is acquired before credential refresh; duplicate hooks
  never enter refresh or change a message being handled by its first request.

## Rollback

Disable TikTok management for the test organization first. Disconnect through
the authorized flow if messaging must stop too. Retain additive schema and
history; do not remove the shared enum value or blindly replay uncertain
outgoing messages. Restore the previous frontend while keeping compatible
backend guards deployed.
