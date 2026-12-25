# WhatsApp Calling: high-level design

**Status:** Proposed; pending product/engineering approval and staging proof.
**Reviewed:** 25 December 2026. All calling-specific components below are
planned, not currently deployed by this documentation change.

[Overview](README.md) · [Research](research.md) ·
[Low-level design](low-level-design.md)

## 1. System context

This C4-style context view shows who uses the capability and which external
system provides WhatsApp calling. It is not a deployment diagram.

```mermaid
flowchart LR
    Customer["Customer using WhatsApp"]
    Agent["Human support agent"]
    Admin["Authorized administrator"]
    Meta["Meta WhatsApp Calling"]
    SC["Social Connect calling capability - proposed"]

    Customer <-->|"WhatsApp voice call"| Meta
    Meta <-->|"Call events and control"| SC
    Agent <-->|"Chat Center call controls and history"| SC
    Admin -->|"Organization and number availability"| SC
```

The same customer/conversation can show messages and call activity. A call is
not a voice-note attachment, campaign submission or chatbot reply. Human calls
do not require the AI module or an AI provider key.

## 2. Components and control-versus-audio paths

Solid arrows represent control, records and notifications. Dotted arrows
represent live media paths; TURN is an alternative when a direct path fails. An
application/service box does not necessarily imply a new Docker container.

```mermaid
flowchart TB
    Customer["Customer WhatsApp app"]
    MetaControl["Meta call signaling and Graph API"]
    MetaMedia["Meta media infrastructure"]

    subgraph Frontend["Existing frontend hosting - proposed calling UI"]
        UI["Chat Center global call session"]
        Peer["Browser microphone and RTCPeerConnection"]
        UI <-->|"Call controls and local media state"| Peer
    end

    subgraph Backend["Social Connect backend - proposed calling control"]
        Ingress["Existing webhook ingress plus calls demultiplexer"]
        API["Authorized call-control handler and Meta adapter"]
        DB[("Postgres call state, events and claim leases")]
        Notify["Durable notification outbox and private Realtime"]
        Reconcile["Bounded reconciliation and expiry worker"]
        Ingress -->|"Validate, tenant-map and persist"| DB
        API <-->|"Authorize and compare-and-set"| DB
        DB --> Notify
        Reconcile <-->|"Expired claims and uncertain actions"| DB
        Reconcile --> API
    end

    Turn["Isolated TURN relay - proposed fallback"]
    MetaControl -->|"Signed calls webhooks"| Ingress
    API <-->|"Short HTTPS call-control requests"| MetaControl
    UI <-->|"Authenticated reads and actions"| API
    Notify -->|"Authorized call notifications, not audio"| UI

    Customer -.->|"Bidirectional live audio"| MetaMedia
    MetaMedia -.->|"Bidirectional direct WebRTC audio when reachable"| Peer
    MetaMedia -.->|"Fallback media route"| Turn
    Turn -.->|"Fallback media route"| Peer
```

The dotted arrows denote bidirectional audio even where drawn with one
arrowhead. Direct and relayed routes are alternatives selected by connectivity
negotiation, not two copies of the call audio.

### Responsibilities

| Component                       | Responsibility                                                                                               | Explicitly not responsible for                                  |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------- |
| Chat Center global call session | Ringing/active widget, microphone permission, mute, local media and navigation-safe state                    | Holding Meta tokens or granting itself call ownership           |
| Webhook ingress                 | Validate the raw-body signature, resolve the organization/phone, durably record events, acknowledge promptly | Downloading audio or waiting for an agent to answer             |
| Call-control handler            | Server authorization, claim ownership, provider actions and short-lived TURN credentials                     | Long-lived audio processing inside an Edge Function             |
| Postgres                        | Durable metadata, tenant boundaries, unique event ingestion and state revisions                              | Audio packets or unrestricted long-lived SDP storage            |
| Private Realtime/outbox         | Fast notifications with a durable reread path after reconnect                                                | The sole source of truth or the live media transport            |
| TURN relay                      | Fallback network reachability                                                                                | Recording, mixing, speech recognition or business routing       |
| Reconciliation worker           | Expire abandoned claims, reconcile uncertain actions and classify stale calls                                | Replaying old call offers or repeatedly creating outbound calls |

### Fit with the existing stack

- Keep frontend hosting unchanged. Use the existing Supabase authentication,
  Postgres and tenant authorization patterns for control and metadata.
- Calling-specific handlers can be short-lived Edge Function requests; they do
  not remain open for the duration of a call. A persistent media worker is not
  mandatory for direct human/browser audio.
- Route call signaling on a fast path, separate from campaign sends, attachment
  processing and chatbot workloads. Preserve existing messaging webhook routing.
- Place TURN in an isolated voice/network deployment with its own credentials,
  relay-port policy, resource limits and monitoring. Hosting on an Oracle VM
  requires an explicit capacity/network decision, not an assumption that the
  production database host can absorb the workload.
- The
  [voice-note transcoder](../../../services/voice-transcoding-service/README.md)
  and unofficial
  [WhatsApp Web bridge](../../../services/whatsapp-web-bridge/README.md) retain
  their current roles. Neither becomes the Calling API media engine.

## 3. Future adapters, not first-slice dependencies

Keep a provider-neutral call-control boundary: identify provider call, accept,
reject, terminate and normalize provider events. Add initiation/permission
operations only with the outbound slice. Tenant policy and conversation history
remain above this boundary.

- **SIP/PBX:** Asterisk or another gateway can own the voice legs and expose
  normalized events to Social Connect. Its signaling/media infrastructure is
  distinct from Graph webhook control; do not assume both operate identically.
- **AI/rooms:** Pipecat or a room-based service can terminate media on a server
  and attach streaming speech/AI. That introduces independent compute, latency,
  privacy and handoff requirements. Text-agent configuration is not a voice
  engine.
- **Managed option:** LiveKit's WhatsApp Connector is currently Cloud-only;
  selecting it would be a new hosting/vendor decision, not self-hosted reuse.

See [the comparison and primary sources](research.md). No adapter decision is
recorded as accepted until the product owner approves it.

## 4. Staging proof and remaining decisions

Before implementation approval, agree: the test organization/eligible number,
who may answer, claim/ring/setup deadlines, supported browsers, TURN topology,
behavior on agent logout/revocation, concurrent-call limits and availability
changes during an active call. Recording and automatic callbacks remain off.

The staging proof must separately measure webhook-to-ring time, answer-to-media
time, actual two-way audio, loss/jitter/round-trip metrics, relay usage and
cleanup. HTTP success or a ringing UI alone does not establish working audio. No
capacity or end-to-end latency guarantee is made by this design.
