# Shop Optica FAQ knowledge — staging pilot

Current state, 17 December 2026: the owner ended today's AI testing. This pilot
agent is Inactive and its temporary provider key is cleared; knowledge and chats
are retained. The PSDF number's original PHP webhook and PSDF Robust Flow v2
were restored. See [restoration record](../shopify-agent-staging.md). Deployment
and activation descriptions below document the earlier test, not current state.

## Target and isolation

- Project: `acifbsuxmpdtlhbsvhlj` only.
- Organization: PSDF ChatBot to Chat Center,
  `e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4`.
- Existing test agent: `10310b93-0785-4b24-80a9-a60031f0e3bd`, renamed Shop
  Optica FAQ Assistant (PSDF Staging).
- Existing test sender: +92 326 8226510. No phone routing, account connection,
  production PHP flow or webhook changes in this slice.
- Feature branch: `codex/shop-optica-faq-staging`, based on the current Shopify
  staging pilot branch.
- Production Shop Optica, Main and Oracle are unchanged.

## Storage and runtime

The canonical pilot seed is [structured JSON](./shop-optica-staging.json). It
has twelve topic nodes covering all sixteen supplied questions. Configuration
copies it into the existing staging test agent's `extra.knowledge_base` JSONB.
There is no new table, vector database, service, migration or UI deployment.

The `business_knowledge` tool accepts only a bounded list of known topics.
Project, organization, conversation and exact agent identity are checked against
the staging pilot. Every lookup rechecks active organization/agent eligibility
and reads current knowledge from that agent. It never selects the provider key.
At most four selected nodes reach the model; unknown-fact nodes automatically
include the small published support contact, avoiding an extra lookup. The whole
knowledge base is not appended to the system prompt.

Use existing agent permissions for configuration. This slice does not create a
knowledge editor, approval workflow or generic multi-tenant knowledge platform.
The standard Tools editor does not yet offer this custom function by name; do
not remove its saved configuration when editing other settings.

## Draft content behavior

Knowledge is a staging review draft, not approved business commitments. Unknown
hours, Sunday/prayer breaks, doctor schedules, appointment rules, preparation
times, lens services and real prices remain unknown. The assistant gives a
clarification or published support contact instead of invented values. Addresses
and contacts are labeled website observations; active branch operation has not
been independently confirmed.

The Shopify demo tool remains configured. Its development-store products and
prices are not Optica inventory. Instructions restrict those results to explicit
demo questions. Actual Optica product questions get clarification/support until
the correct catalog is connected. No medical advice, booking, callback or
automated human transfer is promised.

## Configuration and backup

From this checkout, with existing authorized CLI access:

```powershell
# Read-only target/configuration checks.
./scripts/configure-optica-staging.ps1

# Apply to the fixed staging pilot; preserve provider, key, mode and other tools.
./scripts/configure-optica-staging.ps1 -Apply
```

Apply takes a Windows-user-bound encrypted snapshot before updating the agent,
uses its `updated_at` timestamp as a compare-and-swap guard, and reads back the
saved configuration. No credential is embedded in the script or seed.

The original pre-knowledge snapshot is retained at
`%LOCALAPPDATA%/Codex/secure-backups/shop-optica-staging/before-knowledge-pilot.clixml`.
Subsequent timestamped snapshots are in that same private directory. They
contain encrypted provider settings and must not be committed or uploaded.

## Verification, 17 December 2026

- Fifteen focused knowledge/Shopify tests passed, including coverage of Q1–Q16,
  bounded retrieval, both protocols, fresh eligibility checks, tenant/project/
  agent isolation, malformed input/configuration and safe errors.
- Quick backend validation passed all-function formatting, lint/type checks and
  voice-service tests/lint.
- Full validation passed its code/plugin checks and voice-service build, then
  stopped because local Postgres at `127.0.0.1:54322` was unavailable. Database
  tests were not completed; this is not a full-suite pass. No schema changed.
- Four real provider/runtime smoke cases used the saved staging agent and
  database-backed lookup without creating conversations/messages or invoking
  WhatsApp dispatch: Islamabad location, unconfirmed doctor availability,
  branch-aware Friday-break follow-up and unknown Optica pricing.
- An initial reply offered a staff connection not supported by this pilot.
  Instructions were tightened, and a deterministic support-contact fallback was
  added to tool results. The affected price case was rechecked successfully: no
  invented price, no transfer promise, and published WhatsApp/email provided.
- These are no-send runtime checks, not an end-to-end customer delivery test. No
  customer message was sent by the operator.

Focused commands:

```powershell
deno test --allow-env --config supabase/functions/deno.json supabase/functions/agent-client/business-knowledge_test.ts supabase/functions/agent-client/shopify_test.ts
```

The opt-in provider smoke script is `scripts/verify-optica-staging.ts`. Run with
the staging URL/service credential supplied securely in process environment;
never paste credentials into commands or documentation. It uses synthetic
in-memory conversations and the real provider; usage may be recorded/billed.
Pass a scenario ID to recheck only the affected scenario.

## Deployment and rollback

Deploy `agent-client` with the explicit staging project ref and repository
import map, then apply the pilot configuration. No other function needs
deployment. If reverting runtime support, first restore the exact agent's prior
name and extra from the encrypted snapshot, after checking current state for
later edits. Remove the custom function config before deploying a runtime that
cannot resolve it. Do not change other agents or reset/replay conversations.

Next: the owner can send a fresh test question to the existing staging test
number. Retain human ownership safeguards; do not bulk release chats for
testing. Approve factual corrections before treating this knowledge as
production-ready.

## Follow-up: direct general answers and mandatory retrieval

The owner's real conversation on 17 December showed a correct hours-topic
lookup, followed by an Islamabad address question with no new lookup. The model
reused a support-style fallback even though the address was stored. Isolated
single-turn tests had not caught this topic-change failure.

For the exact staging pilot, both supported protocols now force the
`business_knowledge` function for each new text question (greetings excluded).
An old turn's result does not satisfy the next question. The force is released
after a current-turn result, including a failed result, to avoid retry loops.
Other projects, organizations, agents and tools retain their prior behavior.

Knowledge version `2026-12-17-draft-3` includes the contact page's published
general hours: 11 AM–7 PM every day. The reply must attribute those to the
website, not silently assign them to every branch or to a doctor's schedule.
Friday prayer breaks and individual branch exceptions remain unconfirmed. Branch
addresses must be answered directly from the stored directory, without a support
referral for information already available.

No fictional prices, doctor schedules or preparation deadlines were added.
Unknown operational details remain draft questions rather than invented facts.

Follow-up checks: 18 focused knowledge/Shopify tests and five Responses
regression tests passed. Quick validation and full code/plugin/service
validation with `--skip-db` passed. Local Postgres was unavailable; database
tests remain unrun. No schema changed. Real provider checks covered the
hours-to-Islamabad topic change, direct general hours and the existing
draft-answer scenarios, without inserting messages or sending WhatsApp replies.
Scope wording was tightened after a provider reply incorrectly assigned general
hours to a named branch.

Only the staging `agent-client` function and the exact test agent configuration
were updated. Main, Oracle, production Optica and phone/webhook routing remain
unchanged. Encrypted pre-change agent snapshots are retained in the backup
directory above.
