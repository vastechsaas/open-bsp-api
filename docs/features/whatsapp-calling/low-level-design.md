# WhatsApp Calling: low-level design

**Status:** Proposed contract for review, not implemented APIs or SQL.
**Reviewed:** 25 December 2026.

[Overview](README.md) · [High-level design](high-level-design.md) ·
[Research](research.md)

This page details the recommended human-inbound slice. Names, payloads,
deadlines and storage policies must be finalized before coding. Outbound
permission records are shown for extensibility only; no outbound calls are
approved here.

## 1. Inbound call sequence

```mermaid
sequenceDiagram
    autonumber
    participant Customer as Customer WhatsApp
    participant Meta as Meta Calling
    participant Hook as Webhook ingress
    participant DB as Postgres and outbox
    participant UI as Authorized agent browser
    participant API as Call-control API

    Customer->>Meta: Start voice call
    Meta->>Hook: Signed connect event with call ID and SDP offer
    Hook->>Hook: Verify raw-body signature and resolve phone tenant
    Hook->>DB: Atomically persist unique event and ringing state
    DB-->>Hook: Commit confirmed
    Hook-->>Meta: Webhook acknowledgment
    DB-->>UI: Private ringing notification via outbox and Realtime
    UI->>API: Claim call with request key and expected revision
    API->>DB: Check access, number capability and atomic claim lease
    alt Another agent owns the claim or call ended
        DB-->>API: Conflict
        API-->>UI: Refresh authoritative call state
    else Claim granted
        DB-->>API: Owned claim and scoped session data
        API-->>UI: Claim token, SDP offer and short-lived ICE configuration
        UI->>UI: Get microphone, apply offer, gather ICE and create answer
        UI->>API: Pre-accept with answer and owned claim
        API->>DB: Recheck revision, lease and authorization
        API->>Meta: pre_accept with SDP answer
        Meta-->>API: Provider acknowledgment
        API-->>UI: Negotiation may proceed
        UI->>UI: Observe WebRTC readiness, keep microphone muted
        UI->>API: Accept owned call
        API->>DB: Recheck claim, terminal state and authorization
        API->>Meta: accept with scoped session data
        Meta-->>API: Provider acknowledgment
        API->>DB: Persist acceptance result and call revision
        API-->>UI: Acceptance confirmed
        UI->>UI: Enable microphone after acceptance and media readiness
        Note over Customer,UI: Audio flows through Meta media and browser, optionally TURN, never Postgres
        UI->>API: Hang up with request key
        API->>DB: Reserve end action without holding lock over HTTP
        API->>Meta: terminate existing call ID
        Meta-->>API: Acknowledgment or uncertain transport result
        Meta->>Hook: Terminate event, including final outcome when available
        Hook->>DB: Deduplicate event and converge final call record
        DB-->>UI: Authoritative ended state and history update
        UI->>UI: Stop microphone, tracks, peer and timers
    end
```

This separates webhook acknowledgment from call acceptance.
`pre_accept`/`accept` ordering and readiness checks must be verified against
Meta's current selected API version during the staging proof. The ingress does
not stay open while an agent answers. Do not hold a database lock/transaction
across provider HTTP calls.

### Acceptance and cleanup rules

- One atomic claim wins. Bind its short-lived token to the tenant, call, human
  agent and browser session. Another tab/agent receives a conflict, not the SDP.
- A claim reserves an attempt; it does not establish that the call was answered.
  Distinguish provider acceptance, browser media readiness and observed audio.
- Recheck authorization and terminal state before each provider action. A caller
  can hang up between microphone permission, negotiation and acceptance.
- Disable duplicate UI submissions, but keep the server's request-key/revision
  checks authoritative. A late action cannot move an ended call back to ringing.
- Notify agents without broadcasting SDP or credentials to the whole
  organization. Fetch session details only after authorized ownership is
  established.
- If microphone access is denied before negotiation, release the claim while the
  call remains answerable. If setup has affected Meta, reconcile or terminate
  that session before any reassignment. Do not reuse a stale SDP offer blindly.
- Tab closure sends a best-effort authenticated end action. Server deadlines and
  reconciliation must handle a lost request; browser unload is not a guarantee.
- On logout or revoked access, stop new controls and apply the explicitly
  approved active-call policy. Do not let an expired claim retain indefinite
  access. Grace periods, if any, require a defined bound and policy.

## 2. Call lifecycle

This state is for orchestration. Provider status, media readiness and final
outcome are separate fields; it is not a replacement for WhatsApp message
status.

```mermaid
stateDiagram-v2
    [*] --> Ringing: verified inbound connect event
    Ringing --> Claimed: authorized atomic claim
    Claimed --> Preparing: owner requests microphone and SDP answer
    Preparing --> Negotiating: pre_accept acknowledged
    Negotiating --> Active: accept confirmed and browser media ready
    Active --> Ending: authorized hangup
    Ending --> Ended: provider end acknowledged or final event
    Ringing --> Ended: reject, remote hangup or confirmed no-answer
    Claimed --> Ringing: lease expires before provider setup
    Preparing --> Ringing: microphone denied before provider setup
    Preparing --> Reconciling: provider action result uncertain
    Negotiating --> Reconciling: setup timeout or conflicting event
    Active --> Reconciling: media loss or uncertain provider state
    Ending --> Reconciling: termination result uncertain
    Reconciling --> Active: same authorized session confirmed live
    Reconciling --> Ended: final outcome confirmed or cleanup policy applied
    Claimed --> Ended: remote terminate event
    Preparing --> Ended: remote terminate event
    Negotiating --> Ended: remote terminate event
    Active --> Ended: remote terminate event
    Ended --> [*]
```

Terminal outcomes may include completed, rejected, missed, cancelled and failed.
If final provider evidence is missing, retain an explicit unknown outcome rather
than inventing success or a confirmed failure. A local cleanup can end local
orchestration without claiming that provider termination was acknowledged. Keep
that distinction in history and diagnostics.

### Durable events and retries

| Situation                        | Proposed handling                                                                                    |
| -------------------------------- | ---------------------------------------------------------------------------------------------------- |
| Duplicate event                  | Unique ingestion identity within tenant/phone/call; preserve evidence without repeating side effects |
| Terminate arrives before connect | Create/converge a terminal placeholder; late connect must not ring it                                |
| Realtime disconnect              | Reread the authorized current call revision; notifications are hints, not the only state             |
| Two answer requests              | Compare-and-set claim/revision and serialize action reservation; one winner                          |
| Provider timeout after an action | Record uncertainty and reconcile; do not assert completion or blindly repeat call creation           |
| Expired ringing deadline         | Reconcile provider state and apply configured cleanup; never replay an old offer as a new call       |
| Worker/browser failure           | Release/expire control ownership and reconcile; a DB record cannot resurrect a lost WebRTC session   |

Webhook idempotency must use a stable provider event identifier where available.
Otherwise define a normalized event identity including tenant, phone, provider
call ID, event type and relevant provider timestamp/status, and retain a payload
fingerprint. Do not deduplicate only on call ID: a call has multiple valid
events.

## 3. Proposed data relationships

Existing entities are shown alongside three proposed entities. This is a logical
model, not migration content. Composite tenant constraints still need SQL
design.

```mermaid
erDiagram
    ORGANIZATIONS ||--o{ ORGANIZATION_ADDRESSES : owns
    ORGANIZATIONS ||--o{ WHATSAPP_CALLS : scopes
    ORGANIZATION_ADDRESSES ||--o{ WHATSAPP_CALLS : receives
    CONVERSATIONS o|--o{ WHATSAPP_CALLS : associates
    AGENTS o|--o{ WHATSAPP_CALLS : answers
    WHATSAPP_CALLS ||--o{ WHATSAPP_CALL_EVENTS : records
    ORGANIZATION_ADDRESSES ||--o{ CALL_PERMISSIONS_FUTURE : scopes

    WHATSAPP_CALLS {
        uuid id PK
        uuid organization_id FK
        string organization_address FK
        string provider_call_id
        uuid conversation_id FK
        uuid answering_agent_id FK
        string direction
        string orchestration_state
        string provider_status
        string final_outcome
        bigint revision
        string claim_session_hash
        datetime claim_expires_at
        datetime accepted_at
        datetime media_connected_at
        datetime ended_at
    }
    WHATSAPP_CALL_EVENTS {
        uuid id PK
        uuid organization_id FK
        uuid call_id FK
        string ingestion_identity
        string event_type
        string source
        datetime provider_at
        datetime received_at
        string payload_fingerprint
    }
    CALL_PERMISSIONS_FUTURE {
        uuid organization_id FK
        string organization_address FK
        string customer_identity
        string permission_state
        string policy_model
        datetime expires_at
        datetime revoked_at
    }
```

- Scope the provider call's uniqueness to the relevant tenant/business phone.
  Enforce organization consistency for every conversation, address and agent FK.
- Keep claims and control-action request keys in transactional storage. Whether
  action reservations use a separate table is an implementation decision.
- Store SDP/ICE secrets only in private, short-lived session storage with
  explicit expiry. They are deliberately not durable public history/event
  attributes.
- Record safe error categories and correlation IDs, not access tokens, raw SDP,
  signed URLs, recordings or arbitrary provider payloads in normal logs.
- Associate the call with the correct conversation episode using existing
  identity/episode rules. Unknown callers and closed episodes need explicit
  tests.
- Expose call activities through a paginated timeline projection. Do not insert
  fake incoming/outgoing WhatsApp messages that trigger bots or dispatchers.
- Outbound permissions are future work. Preserve consent provenance, expiry and
  revocation per business/customer, including current provider policy
  variations. A messaging window or previous inbound chat is not an outbound
  permission record.

## 4. Proposed control contracts

These are conceptual operations, not currently callable routes or RPCs.

| Operation                  | Required checks                                                                      | Result                                                 |
| -------------------------- | ------------------------------------------------------------------------------------ | ------------------------------------------------------ |
| Read ringing/current calls | User session, accepted tenant membership and calling access                          | Paginated metadata and revision; no broad SDP exposure |
| Claim                      | Call tenant/phone, availability, capability, expected revision and agent eligibility | Owned expiring claim or conflict                       |
| Read session / ICE config  | Current claim ownership and authorization                                            | Private SDP offer and short-lived TURN credentials     |
| Pre-accept                 | Owned claim, bounded validated SDP, revision and nonterminal state                   | Provider result recorded with action identity          |
| Accept                     | Same session/claim, authorization and ready negotiation                              | Acceptance evidence, not invented two-way audio        |
| Reject / hang up           | Authorized owner or explicitly permitted supervisor role                             | Recorded end action and convergent final state         |
| Read history               | Conversation access and tenant isolation                                             | Call activity, timestamps and outcome                  |

Keep Meta tokens and TURN shared secrets server-side. Validate the webhook
signature against the original raw bytes and correct app secret; the GET verify
token is not the POST-event signature. Apply request limits and redact errors.

MVP permissions and supervisor intervention must be explicitly agreed rather
than inferred from a UI button. Existing chat ownership must not be silently
cleared by a voice call. Disable new call setup when the feature is unavailable;
the active-call behavior on disable/archive needs a separately approved policy.

## 5. Verification and implementation gates

| Area                   | Acceptance evidence required before production                                                           |
| ---------------------- | -------------------------------------------------------------------------------------------------------- |
| Provider eligibility   | Selected number supports calling under the chosen API version and current regional rules                 |
| Tenant/agent isolation | Foreign organization/phone/call IDs, revoked access and stale claims cannot control a call               |
| Event convergence      | Duplicates, reordered events and terminate-before-connect produce one correct terminal history item      |
| Races                  | Two agents/tabs, double-clicks, remote hangup during accept and expired claims are handled safely        |
| Media                  | Actual two-way audio on supported browsers, NAT types and relay fallback; mute/unmute and hangup work    |
| Failures               | Microphone denial, API timeout, browser close, dropped Realtime and worker interruption clean up safely  |
| Existing behavior      | Calls do not submit campaigns, trigger chatbots, mutate delivery/read statuses or send customer messages |
| Operations             | Safe metrics, capped concurrency, separate TURN limits and an implementation-specific rollback runbook   |

Start with mocked signed events and provider responses. Later use an explicitly
approved staging number and controlled callers; real calling tests require
authorization. Record setup latency, loss/jitter/round-trip diagnostics, relay
rate and cleanup outcomes. Do not treat a successful HTTP response as a media
quality test or claim seamless recovery after a media endpoint crashes.

No SQL migration, generated type update, backend/frontend deployment, Meta
subscription change, DNS change or phone reconfiguration is part of these docs.
