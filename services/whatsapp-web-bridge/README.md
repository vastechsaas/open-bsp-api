# WhatsApp Web staging bridge

Run the upstream Go bridge as an external pinned dependency. No WhatsApp
protocol implementation is copied into this repository. A small build-time
ingress guard rejects group/channel/broadcast messages before downloading their
media; its tests run after the original upstream tests. This unofficial
connector carries account-ban risk and is not a replacement for the Cloud API
campaign sender.

## Isolation

- Runtime: `/opt/openbsp/whatsapp-web-staging` on the self-hosted Oracle server.
  Current host: `92.5.160.129` (ARM64). This is not the small integration-worker
  host.
- One replica; dedicated private SQLite session/outbox directory, UID 65532,
  mode 700. Never share it with Supabase, chatbot or campaign databases.
- Dedicated random bearer token in `runtime.env`, mode 600. No Supabase or Meta
  credentials are needed by this service. Never print `docker compose config` or
  container environment values into logs.
- 512 MiB memory, no additional swap allocation and half a CPU core. Raw bridge
  logs are not persisted: upstream errors may contain temporary signed media
  URLs. Use container health and safe backend diagnostics instead.
- Read-only non-root container; only `/data` and bounded temporary files
  writable.
- HTTPS route:
  `https://socialbase.socialconnect.vastech.biz/whatsapp-web-staging`. Its
  hostname is shared with production, but this container is staging-only.
- Attach only to its own network and the existing reverse-proxy network. No
  production Supabase network attachment, default receiver or database access.

## Build and deploy

Build on the developer machine, not the production server. Docker Buildx
resolves the external Git context at this exact reviewed commit:

```sh
docker buildx build --platform linux/arm64 --build-context upstream=https://github.com/matiasbattocchia/open-bsp-whatsmeow.git#31ac6f6e962c3bd098350802b79551f447cc5cd7 --load -t openbsp-whatsapp-web:31ac6f6-staging-r2 .
docker save -o whatsapp-web-arm64.tar openbsp-whatsapp-web:31ac6f6-staging-r2
```

The build runs upstream tests and local probe tests before cross-compiling. Go
and runtime base images are digest-pinned. Transfer the image and these
deployment files to the dedicated directory; verify the archive checksum, then
`docker load`. Initialize with
`sudo python3 bootstrap.py --image <loaded sha256 image ID>` from that
directory. It creates owner-only runtime/Compose files without printing the
token. Retain existing credentials on subsequent deployments. Then use:

```sh
sudo docker compose config --quiet
sudo docker compose up -d --no-build --pull never --wait --wait-timeout 90
sudo docker compose ps
sudo python3 -m unittest -v test_runtime.py
sudo python3 verify.py
sudo python3 verify.py --https
```

Never use `up --scale`, `down -v`, volume pruning or an unpinned `latest` image.
Keep the previous image and deployment files before an upgrade. For an existing
runtime, use `sudo python3 upgrade.py --image <loaded image ID>` instead of
bootstrap, then run the same Compose and verification commands.

## HTTPS and checks

Install `nginx-staging-location.conf` through Nginx Proxy Manager's supported
custom server include `/data/nginx/custom/server_proxy.conf`, preserving
existing custom content. Syntax-check before a graceful proxy reload, not a
restart. The host guard prevents this route working on unrelated proxy
hostnames. Proxy retries are disabled because sending a message twice is unsafe.
No request access logging or browser credential access is needed.

The healthcheck authenticates a GET for an intentionally nonexistent session and
expects 404. Unauthenticated requests must return 401. This proves process/token
health only, not pairing, WhatsApp delivery or staging application readiness.

**Deployment is not feature enablement.** Do not pair any number until the
staging management/webhook/dispatcher adapters are deployed and tested. Only
then set staging `WHATSAPP_WEB_URL` to the HTTPS route and `WHATSAPP_WEB_TOKEN`
to this service's token. Never put those settings in production. Every accepted
pairing must supply the organization/generation-bound staging callback URL and
`no_history: true`; there is deliberately no fallback receiver.

Do not send real messages or pair an existing production number for smoke tests.

## Backup and rollback

The SQLite file contains sensitive device sessions. Keep backups owner-only and
outside the public webroot. Run `sudo python3 backup.py` from the dedicated
runtime directory for SQLite's online backup API with an integrity check and
disk-headroom guard. Alternatively, stop **only this bridge** and back up the
complete directory including WAL/SHM files before starting it again. Do not copy
a live main DB file alone. Restrict backup access and provision off-host
encrypted backups before any pairing.

Rollback stops only this Compose project, restores its previous image/config and
retains session data. Do not change production webhooks, credentials or
Supabase. Disabling the staging integration must not delete device sessions or
queued events. Review any uncertain outbound sends before retrying; upstream
dispatch is not an idempotent send API.

## Staging rollout evidence — 30 November 2026

- Backend implementation: `1ea5d5f066859dcd29fb34ae4e9e322089201c90`; frontend:
  `0c22cc5915ae3abe238fcaa0a47be9c217a0f102`. Both merged into their staging
  branches. Staging Vercel deployment passed; the live client targets
  `acifbsuxmpdtlhbsvhlj`, not Main or Oracle Supabase.
- Both additive migrations were applied locally and to staging. The second
  preserves shared organization sessions when the original pairing user is
  removed; the first, already-applied migration was not edited.
- At the user's request, enabled `whatsapp_web` for all 12 existing staging
  organizations. Other integration settings were preserved. Catalogue default
  remains disabled for future organizations. The private backup directory
  contains the schema/settings snapshots and `availability-rollout.json`,
  recording the real database operator and before/after revisions.
- Oracle runs the ARM64 direct-only `31ac6f6-staging-r2` release, pinned to
  `sha256:3c91f31e1cbe200bd093fe27f9b9ba5c0b08bc8e06ea05cbdb6eeb5e2dee321b`.
  Archive SHA-256:
  `9c185fe9a5371c8e2f3a458eaefe3764d2e2f0c02899a7f525fe627f4d68094d`.
  Authenticated HTTPS checks passed, with no pairing or send requests. Do not
  roll paired sessions back to the older unfiltered r1 image.
- Full backend validation passed (68 SQL files, 1,643 assertions), followed by
  the affected 30-assertion database suite after the retention correction.
  Upstream Go, direct-ingress policy, health-probe and runtime helper tests
  passed. UI type-check, production build and existing 533 tests passed; all six
  new connector tests passed after correcting test-only assertions.
- Authenticated staging maintenance returned HTTP 200 with zero accounts and
  dispatch jobs. No numbers were paired and no messages were sent. Actual QR
  pairing and device delivery remain for the user's disposable-account tests.
- Production application branches, Supabase configuration and frontend were not
  changed. Only the isolated staging bridge and its proxy path were added to the
  shared Oracle host; existing production services were not restarted.
