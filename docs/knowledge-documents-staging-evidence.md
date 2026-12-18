# Trello 105 staging delivery evidence

Date: 2026-12-18. Card: https://trello.com/c/tvY6bPaF.

## Deployment

- Backend branch: `codex/trello-105-documents-backend`, implementation 55fa156
  plus the follow-up upload-retry/dependency isolation commit.
- UI branch: `codex/trello-105-documents-ui`, commit 4761da7, fast-forwarded
  into `meta_vista_frontend`. Vercel meta-vista-ui deployment succeeded.
- Confirmed project: `acifbsuxmpdtlhbsvhlj`; dry run applied only
  `20261217190847_knowledge_documents.sql`.
- Encrypted affected-data/function-grant backup is stored outside source control
  in the local Codex secure-backups/knowledge-documents-105 directory.
- Only the new `knowledge-documents` Edge Function deployed. Imported shared
  source is bundled into this function, not a redeployment of other endpoints.
- Public staging served /assets/knowledge-D7mwckVt.js with the Documents API and
  private upload flow. No production/Main/Oracle deployment.
- Document processing was disabled during backend rollout. After UI readiness,
  enabled only organization `e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4`.
- Backend source remains on the feature branch to avoid an unscoped
  Git-integration redeployment over hosted chatbot/agent pilot functions. Do not
  blindly merge and deploy all functions.

## Validation

- PostgreSQL: all 1,752 assertions across 71 test files passed (44 document
  tests).
- Document/knowledge unit tests: 23 passed, plus the stored-duplicate upload
  regression test passed after the final endpoint fix.
- Full functions lint and type-check, plugin lint/type-check, and voice service
  tests (4), lint and build passed. Full validation phases were resumed
  sequentially after local memory pressure; they were not silently skipped.
- Frontend: 556 tests passed, generated types matched, full lint had no errors
  (405 existing warnings), TypeScript and production bundle passed.
- Real local Edge/Auth/Storage PDF and DOCX canaries passed private download,
  storage accounting, extraction, manual draft, explicit publication and source
  disable checks. Removed only their synthetic local fixtures.
- Final staging smoke test passed upload, duplicate-request recovery,
  extraction, private original download, draft creation/pagination, wrong-tenant
  refusal and revoked-access refusal. Temporary validation Auth users: zero
  after cleanup.
- Canary source: `101b14e8-5a82-4936-8630-c6780ae8fed8`; version:
  `cda87d73-d2ba-4f1c-b5fa-7b3546cf1789`; draft:
  `2d38ac86-19f9-403f-9f31-487e4a0402e3`. Ready, one draft, not published.
- An earlier labelled synthetic upload fixture is retained as interrupted-test
  evidence; it is not a business FAQ and has no published answer.
- Existing organization and Shop Optica agent configuration fingerprints were
  unchanged; the test agent remains inactive. PSDF routing was not modified.
- No customer messages, emails, real templates or billable AI calls were sent.

## Review and caveats

The browser exposed only a Chrome profile picker, not an authenticated staging
workspace. Interactive desktop/mobile light/dark visual review remains for
staging acceptance; no authenticated browser walkthrough is claimed. API-level
permissions, download and draft review-list behavior were verified instead.

GitHub connector could not open draft PRs (403 integration permission); feature
branches were pushed successfully through the existing Git remote. No broader
access was requested.

The unchanged voice service dependency installation reported existing audit
findings (8 moderate, 1 high, 1 critical). No unrelated dependency upgrade or
voice deployment was included in this feature.

## Rollback

Disable this organization's document processing flag first. Preserve additive
schema, private files, drafts and source-disable-aware matching. Do not restore
an old matcher that ignores disabled sources or reset/replay customer messages.
Main/Oracle require separate approval.
