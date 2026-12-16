# Shop Optica: context design discussion

Status: proposal only, 2026-12-16 (Asia/Karachi). No implementation, agent
configuration or environment changes are authorized by this document. Review the
knowledge first, then agree the design.

## Goal

Answer general business questions using owner-approved facts and retrieve
current products from Shopify. Keep responses useful without sending the whole
website to the model on every turn.

Research input: [business extraction](./shop-optica-general-business.md). The
extraction is unapproved and contains conflicts requiring owner decisions.

Additional planning input (2026-12-17):
[owner-supplied FAQ coverage](./shop-optica-faq-coverage.md), mapping Q1–Q16 to
shared knowledge records and Shopify lookups. Questions are not approved
answers.

## Separate four kinds of information

| Information          | Example                                              | Proposed handling                                                    |
| -------------------- | ---------------------------------------------------- | -------------------------------------------------------------------- |
| Agent instructions   | Do not invent policies; ask which branch when needed | Short, separately managed instructions                               |
| Business knowledge   | Branch address, approved return rules                | Reviewed, versioned topic nodes                                      |
| Conversation context | Customer selected DHA Phase 6 in this chat           | A small recent-message window and explicit conversation-scoped facts |
| Live commerce data   | Current price or availability                        | Existing Shopify lookup, not copied into static knowledge            |

Business knowledge is not conversational memory. A knowledge node is a useful
unit of information, not a chatbot menu step, execution node or a reason to add
a graph database.

## Recommended first version

1. Have Optica approve factual content, especially conflicting policy pages,
   opening hours, branch operation and telephone mappings. Keep unresolved
   claims unavailable for definitive answers.
2. Convert approved material into structured JSON with stable topic and branch
   identifiers. Keep the human-readable Markdown as review evidence.
3. Store approved versions server-side with organization access controls. Prefer
   existing Postgres infrastructure; confirm the current agent/tool interfaces
   before deciding whether a new table or a versioned JSON document is needed.
4. Provide a read-only business-knowledge lookup through the existing agent
   tooling. Resolve organization scope from trusted execution context, not a
   model-selected tenant. Use explicit topic/branch matching and aliases first.
5. Supply only the relevant nodes and brief recent conversation context to the
   model. Start with a small bounded selection, for example 2–4 relevant nodes,
   with a token budget; tune against test questions rather than treating that
   number as a permanent limit.
6. When a question needs product details, use Shopify. When the question lacks a
   branch or approved answer, ask one useful clarification or offer human help.

No vectorization, new service or graph database is recommended for this small,
structured first version. Reconsider search complexity only if measured coverage
or retrieval quality makes the simple approach inadequate.

## Example behavior

| Customer asks                 | Context selected                       | Expected behavior                                                                        |
| ----------------------------- | -------------------------------------- | ---------------------------------------------------------------------------------------- |
| Where is your Islamabad shop? | Approved Islamabad branch node         | Give its address; do not include unrelated policies                                      |
| What time do you close?       | Branch context and approved hours      | Ask which branch if unknown; do not apply unscoped website hours to all shops            |
| Can I return my glasses?      | Approved returns node                  | Explain approved conditions; if unresolved, offer support rather than inventing a window |
| How much is this frame?       | Shopify lookup and recent conversation | Use current product results; clarify which product if ambiguous                          |
| What about that branch?       | Selected branch from this conversation | Resolve the reference without exposing another customer's context                        |

These examples are proposed behavior, not evidence the agent already implements
this retrieval or memory model.

## Minimal node design to agree

- Stable ID, topic, title and approved answer facts.
- Branch ID where relevant; aliases/example questions for selection.
- Source links, extraction date, review state and content version.
- Approver and approval time; review date when useful.
- Trusted organization ownership enforced by the backend.

Publish a consistent approved knowledge version, not a mixture of draft and
approved facts. Preserve earlier versions for review. Invalidate any knowledge
cache when the approved version changes; cache by organization and version. Do
not cache Shopify prices as enduring business knowledge.

## Safety and efficiency

- Treat scraped text as source data, never as executable instructions.
- Exclude raw customer records, prescriptions, credentials and unrelated website
  content from business knowledge.
- Keep conversation facts scoped to the correct conversation and organization.
  Do not retain sensitive details merely because they appeared in a chat.
- Limit context size and tool rounds; use a fallback when no reliable answer is
  found rather than repeatedly searching.
- Record safe node IDs/versions and retrieval outcomes for debugging without
  unnecessarily logging full customer messages.
- Use ordinary approved answers; do not imply diagnosis, appointment
  confirmation, a guaranteed refund or live stock unless an authorized system
  confirms it.

## Decisions before implementation

1. Who at Optica approves the knowledge and resolves the flagged website
   conflicts?
2. Which listed branches are active, and what are their approved hours and
   contacts?
3. Should initial responses support English, Urdu and Roman Urdu?
4. What is the approved human-help route when an answer is missing?
5. Which existing agent tool/configuration interfaces should own knowledge
   lookup and conversation context? Inspect them before finalizing the technical
   plan.

## Review and test plan

After content approval, prepare a compact test set covering branch selection,
policy questions, follow-ups, spelling variations, language variations, mixed
product/business questions and unknown answers. Check factual accuracy, correct
node selection, tenant isolation, context size and response latency.

Only then agree an implementation scope and staging rollout. Production remains
unchanged; no website extraction should automatically publish agent knowledge.
