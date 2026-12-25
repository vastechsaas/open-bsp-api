# WhatsApp Calling

**Status:** Proposed design for review; not an implementation or deployment.

**Reviewed:** 25 December 2026.

**Review responsibility:** Social Connect product and engineering maintainers.
The product owner must approve scope and rollout before implementation.

## Purpose

Let a customer call an eligible WhatsApp Business number and let a human agent
answer inside Social Connect Chat Center, with call activity visible beside the
conversation. Start with official Cloud API calling rather than the unofficial
QR-linked connector.

## Reading map

| Question                                                   | Document                                       |
| ---------------------------------------------------------- | ---------------------------------------------- |
| What did comparable projects build, and what can we learn? | [Research and reference projects](research.md) |
| What are the major systems and where does audio flow?      | [High-level design](high-level-design.md)      |
| How do acceptance, races, failures and data records work?  | [Low-level design](low-level-design.md)        |

The design contains five editable diagrams:

1. [System context](high-level-design.md#1-system-context)
2. [Components and control-versus-audio paths](high-level-design.md#2-components-and-control-versus-audio-paths)
3. [Inbound call sequence](low-level-design.md#1-inbound-call-sequence)
4. [Call lifecycle](low-level-design.md#2-call-lifecycle)
5. [Proposed data relationships](low-level-design.md#3-proposed-data-relationships)

## Recommended first slice, awaiting approval

- One explicitly approved staging organization and eligible test number.
- Human, one-to-one inbound audio calls in an active desktop browser.
- Incoming-call alert, answer, reject, mute, hang up and call history.
- Organization/number availability and agent authorization enforced server-side.
- TURN fallback tested on restrictive networks.
- No changes to messaging, campaign sending or chatbot ownership contracts.

Not part of that initial slice: outbound calling, recording, transcription,
automatic callbacks, AI voice, SIP extensions, transfers, conferences, video,
WhatsApp Web calling or native-mobile/background incoming-call guarantees. These
can be separately designed and approved later.

## Important boundaries

- Signaling means call events and connection negotiation. Media means live
  audio. Audio does not travel through Supabase database rows or Realtime.
- The existing voice-note transcoder converts uploaded recordings. It is not a
  live media server and must not be reused as one.
- A messaging connection, Embedded Signup completion or internal campaign budget
  does not prove Calling API eligibility. Verify the number with Meta.
- Chatwoot's calling backend is Enterprise-licensed. Its behavior is a
  reference, not source code to copy into Social Connect.
- The proposed component, endpoint and table names are design labels. No schema,
  RPC, Edge Function, service or frontend implementation is added by this work.

## Gates before implementation and deployment

1. Approve the human-inbound scope and disabled-by-default availability model.
2. Select a dedicated staging number; verify current Meta eligibility and
   routing.
3. Confirm browser/network requirements, TURN hosting, acceptance deadlines and
   behavior when availability or agent access changes during a call.
4. Approve the detailed design, then record the transport decision in an ADR.
5. Implement on separate backend/frontend branches and validate on staging.
6. Add an implementation-specific runbook and rollback evidence before rollout.
   Production requires separate approval; this documentation does not authorize
   calling on any existing business number.

## Documentation delivery

Published from the documentation-only `whatsapp-calling-design-docs` branch,
based on backend Main commit `efa45db`. Main and staging are not merged by this
documentation task. No calls/messages are sent and no services or configurations
are changed. Creating a draft pull request was blocked by the connected GitHub
integration's permissions; publication of this branch is not approval to merge.

### Documentation validation

- All five Mermaid diagrams passed syntax parsing; all 35 relative document
  links and heading anchors resolved. Formatting, credential-pattern scan and
  Git whitespace checks passed. No browser/SVG visual inspection is claimed.
- `npm run validate:quick -- --base=origin/main` passed.
- Full validation ran. Non-database checks passed; the local database suite
  reported failures in six existing test files: `agent_transfer`,
  `campaign_media_cache`, `conversation_queue_transfer`,
  `integration_availability`, `media_preprocessing` and `module_permissions` (70
  files / 1,646 assertions). No application or database files changed here.
- Installing the pinned voice-service dependencies reported existing audit
  advisories: eight moderate, one high and one critical. Package/lock files
  remain unchanged; no automatic dependency fix was applied.
- No live calling test, schema migration or deployment was performed.

[Back to documentation index](../../README.md)
