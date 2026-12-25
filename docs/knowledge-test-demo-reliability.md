# Knowledge Test demo reliability

Scope: Knowledge & AI Test only. No messaging dispatcher, webhooks, live agent
selection, chatbot services, provider credentials or feature switches are
changed. No database migration or generated-type update is needed.

## Fixes

- Keep the existing UI request contract. It contains up to four previous user
  questions, not complete conversation turns. Supply those questions as
  explicitly labelled untrusted reference context, never as unanswered user
  messages. Only the current question becomes a provider user turn. Do not claim
  full transcript memory; previous assistant answers are not sent or trusted as
  business facts.
- Ground every answer in freshly retrieved FAQ evidence. A new city/topic wins
  over earlier questions. An unscoped entry can contain explicit named-branch
  addresses; it is not equivalent to "general-only facts". General retail hours
  still cannot establish an individual branch or doctor's schedule.
- Respect the configured agent output budget, default 1,800, bounded 100–4,096.
  The Test screen no longer silently replaces it with 400 tokens. Empty,
  provider-marked incomplete, and overlong outputs fail without presenting a
  partial answer or automatically repeating paid requests.
- The Responses adapter exposes completion status only to its existing preview
  usage hook. Live response processing and provider requests remain unchanged.
- Clean only the 12 Oracle Shop Optica demo drafts, retaining original facts,
  sources and historical revisions. Add natural multilingual question
  variations. Unknown schedules, prices, preparation times and stock remain
  explicitly unconfirmed. Publish nothing and leave the demo agent inactive.

## Checks and rollout

Run the knowledge context/preview no-send tests, the shared Responses adapter
regressions, quick validation, then full backend validation. Test incomplete and
empty responses, bounded budgets, no tools/dispatch, organization authorization,
unscoped branch evidence and English/Urdu/Roman Urdu selection.

Take a fresh protected backup and configuration fingerprints before Oracle data
or function updates. Deploy a bundled Knowledge Test entrypoint so all its
dependencies are isolated inside that function; do not replace shared live
adapter files or restart the PSDF runtime. Preserve the previous entrypoint for
rollback and verify it against its captured hash before replacing it.

Retest the eight approved questions through the real Test screen with drafts and
AI generation selected. Record the actual replies and source versions. Check
against saved draft facts, not a claim that all business policies are approved.
Verify existing agents, live defaults and chatbot bridge bindings are unchanged.

Keep changes on `knowledge-test-demo-reliability`; no Main/staging merge is
included in this request.

## Validation evidence — 23 December 2026

- 33 focused no-send Deno tests passed (Knowledge context/preview plus existing
  agent-adapter regression tests).
- 51 database assertions passed in `knowledge_ai.sql` and
  `organization_feature_controls.sql`.
- Full validation completed formatting, function lint/type checks, voice tests,
  voice lint/build, plugin lint/type checks. The database suite ran 70 files /
  1,646 assertions, but is not green: six unrelated files fail against the
  currently running local database. The same six failures were reproduced from
  unchanged Main: `agent_transfer`, `campaign_media_cache`,
  `conversation_queue_transfer`, `integration_availability`,
  `media_preprocessing` and `module_permissions`. Observations include absent
  Realtime partitions and old/missing campaign/media schema. No production
  migration or unrelated local schema repair was attempted.
- The initial quick run's voice lint failure happened while dependency
  installation was still running; the subsequent full run passed voice lint.
- Bundle unauthorized-request smoke check returned 401. The sandbox cannot
  initialize tools, dispatch, persist chat messages or auto-repeat paid calls.
- Oracle backup:
  `/home/ubuntu/wababase/backups/knowledge-test-demo-reliability-20261223T180427Z`.
  Original FAQ revisions retained; all 12 new versions are draft v2. Settings
  and bridge fingerprints matched before/after. Only `knowledge-ai/index.ts` was
  replaced by the isolated bundle; shared adapter file and container uptime were
  unchanged.

### Eight-question real Test-screen run

Mode: Shop Optica Demo (Test only), Include drafts, Generate with AI. All eight
requests returned on their first attempt, 429–733 ms as reported by the Test
screen. No WhatsApp messages were sent.

| Question                                                | Observed response                                                                                                                             |
| ------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| Hi, what can you help me with?                          | Friendly Shop Optica welcome. Wording follow-up: explicitly include capabilities.                                                             |
| What are your shop timings?                             | 11 AM–7 PM daily, qualified as published general hours rather than verified individual-branch hours.                                          |
| Where is your Islamabad branch?                         | Beverly Center, Shop #12, F-6/1, Blue Area, Islamabad 44000.                                                                                  |
| What about its opening hours?                           | Published general hours, 11 AM–7 PM daily. Wording follow-up: explicitly include unconfirmed individual-branch schedule.                      |
| Do you have powered coloured contact lenses?            | Availability needs exact brand/colour/power; asks for those details or a product link. No editorial instructions or repeated previous topics. |
| Aap ki Lahore mein kaun si branches hain?               | Roman Urdu introduction and the five listed Lahore retail locations/addresses; no Islamabad topic leakage or cutoff.                          |
| کیا ڈاکٹر سے ملنے کے لیے اپائنٹمنٹ ضروری ہے؟            | Urdu reply asking which branch/day to confirm appointment requirements. No unsupported yes/no.                                                |
| Can you guarantee my glasses will be ready in one hour? | Explicitly refuses an unconfirmed guarantee and asks new/existing order.                                                                      |

The final wording-only patch adds explicit capabilities and branch-schedule
qualification instructions. Its 16 affected context/preview tests passed again.
Protected function-only backup:
`/home/ubuntu/wababase/backups/knowledge-test-wording-20261223T180923Z`. Final
bundle SHA-256:
`982fdd66677d9ece52bb5e729440adcef1da176e8423e446a6ade6e945c044ff`.

Business claims were compared with the saved draft FAQs, not certified as
approved Shop Optica policies. Stock, appointment requirements, branch
exceptions, prices and preparation times remain unconfirmed where the source is
unconfirmed.

Final affected UI checks also passed in a clean Test-only session:

- Greeting: "Hello! I can help with shop hours, doctor schedules, glasses,
  lenses, preparation, pricing, branches, and contact details." (604 ms).
- Islamabad context: direct Beverly Center / Shop #12 / F-6/1 / Blue Area /
  Islamabad 44000 address, with no invented open-now status (801 ms).
- "What about its opening hours?": "Our website lists general shop hours of 11
  AM – 7 PM every day. These are the published general hours and not a confirmed
  schedule for the Islamabad branch. No verified branch-specific timing or
  Friday prayer-break times have been confirmed." (799 ms).

The 11 total manual UI requests (eight retests plus these three affected wording
checks) all returned on their first attempt. No customer messages, publishing,
agent activation, WhatsApp dispatch or PSDF deployment occurred.

## OpenAI Luna demo configuration — 25 December 2026

The owner supplied a local API-key file. Its contents were read in memory, never
printed or committed, and transferred through encrypted SSH standard input.
OpenAI `GET /v1/models/gpt-6-luna` returned HTTP 200 for that key. This confirms
model access, not the prepaid balance or successful paid generation.

Only `Shop Optica Demo (Test only)` in Rafiq & Sons changed provider
credentials: OpenAI, `gpt-6-luna`, Responses. Its mode remains inactive and live
Knowledge remains disabled. Instructions, Behavior, tools, FAQ drafts, other
agents and all organization/WhatsApp/bridge fingerprints were preserved. No
global provider secret or default agent was changed.

The Test endpoint now sends `reasoning.effort: none` only for this exact OpenAI
model, only when the sandbox usage hook is present. Other models and live
requests retain their existing defaults. The pinned SDK predates this documented
wire value, so a narrow typed compatibility bridge is used instead of a shared
SDK upgrade. Official model reference:
<https://developers.openai.com/api/docs/models/gpt-6-luna>.

34 focused context/preview/adapter checks passed. The local Postgres check was
rerun successfully after starting Docker. Full validation passed the non-DB
checks and reached the same six known unrelated database test-file failures
listed above. No unrelated schema repair was attempted.

Fresh protected rollback backup:
`/home/ubuntu/wababase/backups/luna-demo-20261225T130858Z`. Isolated Test
entrypoint bundle SHA-256:
`976fca47a4896f7296f0b991d1e2da5bffd6a6bd76100d14fd9b58293acf582b`. Shared live
adapter and container uptime were unchanged; no services restarted.

Configuration initially stopped at the production login screen. After the owner
signed in, five paid requests were verified through the actual production Test
screen: Shop Optica Demo (Test only), Include drafts, Generate with AI. No
credentials were extracted from browser storage and no sessions were minted.

| Question                                       | Observed response                                                                                                           | UI latency | Total tokens |
| ---------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- | ---------: | -----------: |
| What are your shop timings?                    | Direct 11 AM–7 PM daily general hours; unconfirmed branch exceptions explicitly qualified.                                  |   2,942 ms |          851 |
| Where is your Islamabad branch?                | Shop #12, Beverly Center, F-6/1, Blue Area, Islamabad 44000.                                                                |   1,263 ms |        1,054 |
| What about its opening hours?                  | Resolved Islamabad from the prior question, gave general hours, and explicitly said its individual schedule is unconfirmed. |   2,202 ms |          870 |
| Aap ki Lahore mein kaun si branches hain?      | Roman Urdu response listing the five saved Lahore retail addresses; hospital listing qualified as unconfirmed retail.       |   1,156 ms |        1,259 |
| کیا ڈاکٹر کو دکھانے کے لیے اپائنٹمنٹ ضروری ہے؟ | Urdu reply explains the requirement is unconfirmed and asks which branch/day; no invented appointment policy.               |     801 ms |          923 |

All five returned on the first attempt: 801–2,942 ms, 4,957 total reported
tokens. These confirm working paid generation, not a verified account balance or
a latency guarantee. Answers matched the saved draft facts; those business facts
still require owner approval before live use.

Post-test read-only verification confirmed OpenAI / gpt-6-luna / Responses,
inactive mode, live Knowledge disabled and no chat messages attached to this
demo agent. No FAQs were published, no WhatsApp messages were sent, no channel
was activated and the PSDF chatbot remained unchanged.
