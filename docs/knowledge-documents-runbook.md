# Knowledge document operations (Trello 105)

Staging only: Supabase `acifbsuxmpdtlhbsvhlj`. Production requires separate
approval. No chatbot activation, phone binding, external worker or Oracle
service is part of this release.

## Storage and processing

Private originals live in the `knowledge-documents` bucket at
`organizations/<org>/knowledge/<version>.<extension>`. Existing organization
storage accounting includes this prefix; authenticated clients receive no direct
bucket policies. An Owner/Admin gets a bounded signed upload after
authorization. Confirmation verifies actual size and SHA-256; the worker
rechecks the checksum. Original downloads are authorized afresh and expire after
120 seconds. Set `KNOWLEDGE_DOCUMENTS_PUBLIC_URL` when the internal client URL
is a Docker hostname; `SUPABASE_PUBLIC_URL`, `API_EXTERNAL_URL` and the hosted
public Supabase URL are fallbacks. Never derive this origin from untrusted
browser headers. The tracked local env example contains only a loopback URL, no
credentials.

The scheduler invokes only `knowledge-documents/work` once per minute using the
existing Vault URL/token. It processes one leased job and bounded orphan
cleanup. New organizations have document processing disabled until an operator
enables their `knowledge_document_settings.enabled` data flag. Do not confuse
this with agent activation or chatbot settings.

DOCX, text-based PDF, TXT and Markdown: 10 MiB, 100 PDF pages, 200,000 extracted
characters, 50 packed sections. Reject encrypted/scanned/corrupt or excessively
expanded input; no macros, external resources or OCR. Page/paragraph range
labels identify each chunk. Extraction can flatten layout/tables; owner review
is required.

Manual drafts do not need a provider. AI preparation requires explicit cost
confirmation and an existing compatible agent/provider configuration. It runs
without tools, uses at most five sections/five candidates per call, a
1,800-token output cap and at most ten calls/50 drafts per version. Provider
calls have no automatic SDK retries. The stored passage references and exact
source quote are validated before a draft is inserted. Citations do not prove
factual accuracy; review each candidate. Nothing publishes or sends
automatically.

## Recovery and replacement

- Extractor/storage interruptions: lease recovery or bounded retries (three
  processing attempts, 30/120-second backoff). After exhaustion, split/simplify
  the file, inspect the safe error and explicitly retry when appropriate.
- Unknown provider outcome: review drafts before confirming another potentially
  charged attempt. An expired provider-started lease becomes review-required,
  never an automatic repeat.
- Stale results, cancelled jobs or revoked actors cannot write new results.
- Reuploading identical content in the same organization is deduplicated.
- Replace creates an immutable new source version. Existing approved answers
  remain until explicit replacement publication or disable.
- Same-question older-version replacement requires explicit confirmation and is
  atomic with new publication. Other curated-answer conflicts are surfaced for
  review and never overwritten automatically.
- Disable source fences jobs and excludes linked answers from published AND
  draft retrieval. Enable retains previous approved revisions; it does not
  publish drafts. Source controls record actor/time. Keep this gate during
  rollback.

## Deployment and rollback

1. Read #104/#105 and reconcile the feature foundation against current hosted
   staging. Do not deploy all Edge Functions: hosted agent-client/webhook pilot
   changes are deliberately outside this slice.
2. Confirm staging project/ref; encrypt affected-data/schema/grant backups.
3. Apply only the generated document migration after a dry run. Bucket and cron
   records come from the schema-source data file; function grants are explicit.
4. Deploy `knowledge-documents` with its scoped import map; leave all
   organization document flags off until dependent UI is ready.
5. Deploy the frontend to staging; enable only the authorized isolated test
   organization. Test upload, extraction, manual/AI drafts, explicit
   publication, source disable and access isolation using synthetic content/no
   sends.
6. Record migration, commits, function versions, checks and canary evidence in
   Trello. Never copy credentials or raw uploaded documents to the card.

Rollback disables document selection/processing, preserves evidence and fences
in-flight work. Retain the additive schema and source-aware retrieval gate until
linked answers are reconciled; never restore an old matcher that ignores source
disable. Do not reset or replay conversations or campaign jobs.

## Local checks

Use the repository's pinned tooling and a running local Storage/Auth/API/DB
stack. The ordinary minimal DB-test stack can have Storage disabled; that is not
enough for the end-to-end upload canary.

```powershell
npm run db:test -- supabase/tests/knowledge_documents.sql
cd supabase/functions
deno test -A knowledge-documents knowledge-ai
```

`scripts/knowledge-documents-canary.ts` accepts local status credentials on
stdin, rejects non-loopback URLs and tests synthetic PDF/DOCX uploads through
real Auth, Storage and Edge runtime. It deletes only its own temporary local
files, organization and user in its cleanup block. Never print status keys in
logs or commit an environment file. Use the scoped function import map for that
script.

The dedicated function pins its Supabase npm client/imports to avoid the legacy
CDN type-resolution failure found during local runtime testing. Other deployed
function dependency maps and PSDF routing remain unchanged.

The document function has its own generated dependency lock. Its checks must not
prune or upgrade the root functions lock. A repeated upload that is already in
Storage returns its immutable intent without a new upload token; confirmation
still verifies the original size and checksum before processing.

For the no-send staging smoke test, pass only staging API credentials on stdin
to `scripts/knowledge-documents-staging-smoke.ts` using the scoped import map.
It requires the isolated PSDF ChatBot to Chat Center document flag to be
enabled. It creates and removes a temporary validation user, leaves one labelled
synthetic source and draft for review, and never publishes, activates an agent
or sends a message. Never use its synthetic answers as real Shop Optica facts.
