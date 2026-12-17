# Knowledge & AI — staging implementation plan

Planning date: 17 December 2026 (Asia/Karachi). Tracking:
https://trello.com/c/Fc9M8vPT/104-staging-knowledge-ai-qa-behavior-and-no-send-test

## Goal

Plan a staging-only Knowledge & AI module with Q&A, Behavior and Test. Give
organizations a manageable, versioned knowledge source around Social Connect's
existing AI runtime. No implementation or deployment is authorized by this
planning task. Production/Main/Oracle remain unchanged; production rollout
requires separate approval.

## v1 scope

**Q&A:** organization-owned entries with canonical question, question
variations, concise answer, category/tags, optional branch/scope, source
link/note and Draft/Published/Disabled state. Owner/Admin manage and publish;
other roles get no new management rights. Server-side search/filter/pagination
(10/25/50), consistent mobile/loading/error/empty states. Editing a published
entry creates a draft; live answers retain the previous revision until explicit
Publish. Record actor/time/version and support restoring a previous revision.

**Behavior:** select an existing organization AI agent; manage brand/bot name,
concise response style/tone, primary language plus English/Urdu/Roman Urdu
support, allowed topics, welcome and honest unknown-answer wording. Reuse
existing agent configuration and provider/model/key handling rather than adding
another settings store or responder. Preview changes before saving; no
auto-activation. Do not promise a staff transfer/callback unless an actual
supported action succeeded.

**Test:** isolated no-send chat with follow-ups/topic switching, New session and
clearly separated Published vs Draft preview. Show retrieved entry IDs/titles,
source/version, match/no-match explanation, latency and available usage. History
is temporary/bounded in browser memory in v1; clearly warn that refresh clears
it. Generation and tools remain backend-only and tenant-authorized. No real
conversations/messages, campaigns, outgoing triggers or WhatsApp sends; allow
only approved read-only knowledge and explicitly identified Shopify demo tools.
Provider calls use existing billing/usage safeguards and may incur cost.

## Retrieval and storage

Use Postgres organization-scoped Q&A entries + immutable published revisions,
not a giant prompt or vector DB. Generate schema/migration/types by repository
workflow. Require fresh retrieval for each new business question; prioritize
exact/normalized aliases, then bounded full-text matching. Resolve known branch
context; prefer applicable specific facts without applying general hours to
every branch. Ambiguous/conflicting/no-match answers ask one clarification or
give an honest fallback. Only relevant published records reach the model
(proposed cap 4 + context-size budget); draft preview is explicit and cannot
leak into live answers. Knowledge and conversation memory stay separate. Product
prices/stock remain live Shopify data; the sample store is never presented as
real Optica inventory.

## Existing pilot and dependency

Current staging pilot: PSDF ChatBot to Chat Center,
e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4; test agent
10310b93-0785-4b24-80a9-a60031f0e3bd. It stores 12 nodes/Q1–Q16 in
extra.knowledge_base, latest draft 2026-12-17-draft-3. Its branch
codex/shop-optica-faq-staging is 8 commits ahead of backend staging. Selectively
reuse/port the necessary guards/retrieval tests; do not blindly merge
Shopify/pilot routing changes. Import its records as DRAFT, preserve website
provenance/scope and unresolved schedules/prices, deduplicate by stable source
key, and require owner review before publication. Back up current settings; keep
the current pilot path working until explicit canary switch. No webhook/number
routing or existing chatbot changes.

## Separate branches

- Backend: codex/knowledge-ai-backend — from latest origin/meta_vista_backend
  (f05e55b at planning).
- Frontend: codex/knowledge-ai-ui — from latest origin/meta_vista_frontend
  (cb8b55f at planning). Separate worktrees; preserve unrelated local edits.
  Planning documentation only for now; no merges to staging/Main until
  implementation and validation.

## Staging rollout

Confirm Supabase acifbsuxmpdtlhbsvhlj and back up affected records. Backend
schema/RPC/runtime first, flag OFF; sync generated types once; then dependent
UI. Use isolated canary only after no-send tests, valid provider configuration
and review. Preserve human ownership, disconnection, inactive-agent, tenant and
billing gates; no second responder. Record commits, checks and screenshots here.
Rollback disables new selection and restores the prior binding/configuration
without deleting knowledge or replaying messages.

## Acceptance

- Owner/Admin authorization, RLS and cross-org isolation; filters/counts applied
  before pagination.
- Publish/edit/disable/restore and concurrent edits; draft preview cannot affect
  live state.
- Actual hours → Islamabad → DHA → doctor follow-up regression; known answers
  direct, correct branch context, no unsupported hours/prices or broad support
  redirection.
- English/Urdu/Roman Urdu aliases, ambiguity, missing facts, prompt injection
  and unavailable provider/tool.
- No-send Test cannot invoke send/write tools or create chats; no keys/prompts
  in diagnostics; request limits and bounded history/tool rounds.
- Existing standard agent protocols/tools, chatbot/human takeover and unrelated
  organizations unchanged.
- Focused checks per batch; full backend then full frontend validation once per
  changed repo, document any blocked checks. No customer sends.

## Deferred

Website crawling, document uploads/indexing, vectorization, automatic learning,
voice, workflow-builder extensions, new callback/transfer capabilities and a
generic external RAG service.

## References

- Reference UI: https://omnichatstack.com/knowledge
- Related Optica FAQ plan: https://trello.com/c/d4zBJb5k
- Existing AI architecture: https://trello.com/c/6lXfVNmb
- Agents integration history: https://trello.com/c/XBZwB2xn
- Proposed Q1–Q16 answers:
  https://docs.google.com/document/d/1RqHid2_Lj8N95yuk0sAcgJE1DvQlUGMmIfkw5M_HeAQ
- Pilot code:
  https://github.com/vastechsaas/open-bsp-api/tree/codex/shop-optica-faq-staging
  Screenshots will be attached as reference-only captures. The reference account
  is empty and AI subscription-gated: its backend, vector engine and actual
  retrieval quality were NOT verified. Screenshots are design references, not
  implementation code to copy.

Indicative effort: 5–8 engineering days after scope agreement and provider
access, not a committed delivery date.

## Technical outline for implementation

These are proposed interfaces, not applied schema or deployed endpoints.

- `knowledge_entries`: trusted organization ownership, stable source/import key,
  question/aliases, category and branch/scope metadata, editable draft, enabled
  state and pointer to the current published revision.
- `knowledge_entry_revisions`: immutable published answer and matching metadata,
  source/provenance, revision number, actor and publication timestamp. Keep old
  published revisions for inspection/restore.
- Expose a module-specific paginated RPC using `p_organization_id`, `p_page`,
  `p_page_size`, `p_search` and state/category/branch filters; return rows with
  `total_count`, cap page size and use a unique deterministic tie-breaker.
- Mutations authorize Owner/Admin server-side, use a revision check and
  atomically publish the new pointer. Disable stops new retrieval without
  deleting evidence. Restoring a revision is an explicit publication action, not
  a silent rollback.
- The selected existing agent stores only its knowledge binding/enablement and
  behavior configuration in existing `extra`; do not copy the full library into
  every agent or expose/update provider credentials through the new behavior
  API.
- A shared retrieval/answer service is used by live and Test. The Test entry
  point fixes no-send mode server-side; user or model input cannot enable
  dispatch. Bound history, input size, response tokens and tool rounds; allow
  only knowledge and specifically configured read-only catalog lookups.
- Keep test history temporary in browser memory for v1. Do not create persisted
  customer contacts, conversations, messages or campaigns. Existing safe
  usage/billing metadata may still be recorded.
- Live retrieval checks organization/account eligibility, agent configuration
  and existing human ownership. Publishing knowledge never activates AI,
  reconnects accounts or releases human-owned chats.
- Use the same published version within an answer. Return only relevant entry
  snapshots and safe evidence; never expose raw system prompts, API keys,
  arbitrary SQL/HTTP tools or other tenants' content.
- Start with normalized question variants and bounded full-text matching.
  Preserve canonical answer meaning; ask a clarification if multiple branch
  scopes conflict. Measure retrieval coverage with the existing 16 FAQs before
  adding semantic/vector search.
- Initial import is idempotent and draft-only. It must not approve unknown
  doctor schedules, apply general hours to every branch, or present
  development-store Shopify samples as Optica stock.
- Keep schema sources authoritative, generate/apply one local migration,
  regenerate/synchronize database types once. Run backend validation before
  dependent frontend validation.

## Reference screenshot manifest

Captured from the user's logged-in reference account on 17 December 2026,
without saving settings, adding knowledge, starting crawls, enabling AI or
sending messages.

| File                                  | Reference subject                               | Scope                                                             |
| ------------------------------------- | ----------------------------------------------- | ----------------------------------------------------------------- |
| 01-qa-list.jpg                        | Q&A list, states and usage counters             | v1 design reference                                               |
| 02-qa-editor.jpg                      | Question/answer/tags editor                     | v1 design reference                                               |
| 03-behavior-settings-full.jpg         | AI settings/identity/strategy area              | reference controls; AI subscription-gated                         |
| 03a-behavior-preview.jpg              | Persona/business rules/advanced prompt controls | use simple behavior controls; avoid unsafe unrestricted overrides |
| 04-chat-test-preview.jpg              | Empty chat-test preview                         | UI only, not proof of answer quality                              |
| 05-test-settings.jpg                  | Widget/test behavior and language controls      | do not copy widget-specific settings into this module             |
| 06-website-crawl-options-deferred.jpg | Crawl limits and include/exclude rules          | future reference only; not v1 scope                               |

Screenshots are attached to the private Trello card. They document visible
behavior, not verified backend implementation or a license to copy source code.

## Planning status

- Trello plan and implementation/acceptance checklists created.
- Separate clean worktrees/branches created from the latest respective staging
  refs.
- This commit contains planning documentation only. No application changes,
  schema changes, deployment, real send or production mutation.
