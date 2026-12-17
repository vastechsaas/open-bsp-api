# Document upload → reviewed Q&A — staging plan

Planning date: 17 December 2026 (Asia/Karachi). Tracking:
https://trello.com/c/tvY6bPaF/105-staging-document-upload-extraction-and-reviewed-qa-publishing

## Goal and boundary

Add Documents inside Knowledge & AI on staging: upload → extract text → prepare
Q&A drafts → Owner/Admin review → explicit Publish. Reuse existing Q&A
retrieval, Behavior (including allowed/default languages), Test and
provider/billing safeguards. This is a planning card, NOT an implementation or
deployment record. Production/Main/Oracle and PSDF chatbot routing, flows,
activation and credentials remain unchanged. No customer messages, number
pairing or AI activation.

## User experience

Owner/Admin opens Documents, uploads a file and supplies title, optional
category/branch and source note. Show Uploading/Queued/Extracting/Generating
drafts/Ready for review/Failed with safe Retry and progress restored after
refresh. Paginated document list (10/25/50) with title, version, state, update
time and draft counts. Review extracted text and source page/heading, edit or
reject linked draft Q&A using existing editor, then explicitly publish selected
reviewed answers. Document Ready is not Published. Test includes drafts only
when selected; publishing never activates the agent. No new document
conversation tab, workflow engine or live responder.

## Proposed bounded v1 defaults (planning choices, verify in parser spike)

DOCX, text-based PDF, TXT and Markdown; 10 MiB/file, 100 PDF pages and 200,000
extracted characters, plus an explicit bounded Q&A/output count. These are
proposed ceilings, not claims of existing parser capability. Reject encrypted,
scanned/image-only, corrupt, unsupported or oversize files with a useful
explanation. OCR, URL crawling, spreadsheets, scanned forms, vectorization,
direct chunk retrieval and automatic learning are deferred. No product
prices/stock import; keep Shopify authoritative.

## Internal flow

Private Storage original → immutable organization-owned document version →
durable DB job with leases → bounded text extraction by page/heading → optional
metered AI draft preparation → existing knowledge_entries draft revisions with
structured provenance → review/publish → existing knowledgeContext. AI
preparation is a separate explicit action/cost confirmation, read-only/no tools.
A provider key is NOT required to upload/extract/review text; without one allow
manual draft creation from selected extracted text, and never pretend extraction
created AI answers. Reuse the authorized staging Groq configuration where
appropriate; never copy keys into documents, jobs, browser responses or Trello.
Approved Q&A, relevant facts only, Behavior and bounded conversation context
continue forming the runtime prompt. Do not send whole files per customer
question or train the model.

## Backend and reliability

Schema-source document/version, bounded extracted sections, durable processing
job/progress and provenance links to existing Q&A revisions (document version,
page/heading, source segment IDs). Private original files, tenant isolation and
existing storage quotas; authenticated short-lived access. Use existing
authenticated scheduled backend worker patterns; no new broker, Node chatbot
service, Oracle service or external RAG engine planned. Verify parser
compatibility, memory/time and dependency licensing in Deno/Edge with
representative DOCX/PDF before implementation commitment. If it cannot run
safely in those bounds, report a proposed scope/host change rather than silently
deploying another service. Validate MIME/file signatures; defend against ZIP/PDF
bombs, enormous expansion and embedded instructions; never fetch embedded URLs
or execute macros. Parsed text is untrusted data, not instructions. Candidate
answers must cite supplied passages; absent facts remain missing, never
fabricated. Preserve branch scope and conflicts for review. Bound jobs/AI calls;
stable request/import IDs; recover leases with revision checks; resumable
extraction and transactional batched draft insertion. Duplicated
clicks/retries/restarts must not duplicate Q&A. Cancel/disable fences invalidate
stale worker writes. Distinguish temporary parser/storage/provider faults from
terminal bad input. Retry safe stages only; uncertain provider timeouts require
review/retry confirmation, not uncontrolled paid-call loops. Permissions:
existing Owner/Admin knowledge management only, direct-client internal job
writes denied. Every list/status/mutation/download is tenant-authorized, before
pagination/counts. No raw document text or secrets in operational logs.
Generate/apply one feature migration from schema sources locally and synchronize
generated billing/public/storage types once; do not edit applied migrations.
Compare hosted staging migration history before any push.

## Publication, updates and provenance

All imported answers start as drafts. Stable source keys scoped to document
version/section deduplicate imports; never overwrite manually maintained FAQs or
edited drafts. Replacing a file creates a new version and new review work;
existing approved answers stay unchanged until explicitly replaced/disabled.
Surface conflicts instead of silently choosing a contradictory answer. Explicit
Disable document warns about affected linked entries and prevents its linked
answers being retrieved, including through direct Test requests; retain
source/history. Version replacement alone does not disable the old published
version. Define re-enable/replacement selection transactionally and audit
actor/time; no automatic new-version publication. Retain files/evidence under
existing organization deletion rules; configurable retention is deferred.

## Branch prerequisite and references

Parent: https://trello.com/c/Fc9M8vPT (Trello #104). Latest backend staging
inspected: f05e55b; frontend staging: 696065f. Knowledge foundation backend is
remotely deployed but NOT merged to backend staging: codex/knowledge-ai-backend
through 25077e3. Do not base implementation blindly on old staging or redeploy
all functions and overwrite pilot/runtime differences. Document/selectively
integrate required foundation before document migration; recheck latest
source/hosted parity at implementation start. Planning branches created from the
staging refs above: `codex/trello-105-documents-backend` and
`codex/trello-105-documents-ui`. Planning-only commits; no application changes
or staging merge/deployment. Reference UI/screenshots:
https://omnichatstack.com/knowledge and attachments on #104. UI inspiration
only; document backend/vector engine not verified. Current implementation:
https://github.com/vastechsaas/open-bsp-api/tree/codex/knowledge-ai-backend/supabase/functions/knowledge-ai
No document code copied from the reference system.

## Acceptance and staging rollout

Test extraction correctness/page provenance, unreadable/scanned files,
misleading tables, duplicate jobs/imports, recovery/cancellation, stale results,
manually edited draft conflicts and replacements. Test Owner/Admin vs other
roles, cross-tenant document IDs, private downloads, quota checks, prompt
injection and bounded provider spend. Verify no-provider manual route, no-send
AI draft preparation, explicit review/publish, source disable gating, old
published answers during replacement, multilingual Q&A retrieval and configured
default/allowed language output. No chats/messages, customer sends or PSDF
changes. Focused checks per batch, full validation once per changed repo before
delivery; rerun only affected checks after a concrete failure. Confirm
acifbsuxmpdtlhbsvhlj, back up affected staging data; backend compatible support
with document processing off → UI → isolated Shop Optica no-send document
fixture → record evidence → review. Keep live agent inactive. Rollback disables
new uploads/processing first, fences running jobs, preserves private
files/drafts/history and compatible source-disable gates. Restore compatible
code without resetting knowledge or replaying messages. Main/Oracle rollout
requires separate approval after staging acceptance.

## Effort and next gate

Indicative 5–8 engineering days after parser/dependency validation; re-estimate
if Edge parsing needs another runtime or more document formats. Next step is
implementation authorization against this plan, not a production cutover.

## Suggested extraction/generation contract

Proposed ceiling: 50 candidate Q&A per document version, processed in batches of
at most 5; validate against provider output/time limits in the spike. Extraction
is bounded separately from optional AI generation. Do not keep a browser request
open for the full pipeline. Each candidate must reference section IDs verified
server-side to belong to this organization and exact document version; source
citations are provenance, not proof the answer is correct, so human review
remains required. Manual drafts can be created from reviewed extracted sections
without provider access. Use checksums to detect identical files within the same
organization, never expose whether another tenant has uploaded a matching file.
