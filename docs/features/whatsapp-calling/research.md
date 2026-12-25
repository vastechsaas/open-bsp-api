# WhatsApp Calling research

**Status:** Research and recommendation, not an accepted implementation
decision. **Reviewed:** 25 December 2026. Repository inspections and
documentation review were performed; no reference stack was installed or
load-tested.

[Overview](README.md) · [High-level design](high-level-design.md) ·
[Low-level design](low-level-design.md)

## Reference projects

### Chatwoot: human-agent calling in a conversation UI

The browser negotiates WebRTC; the backend performs Meta call actions, guards
acceptance against competing agents and broadcasts state changes. This is the
closest product reference for Chat Center. We should learn its separation of
browser media, backend call control and conversation history, not copy its code.
Browser/tab/network behavior remains part of reliability testing.

Sources inspected at commit `611e861c3cd3b48824a7a69c2e626432bf05899d`:

- [Browser session](https://github.com/chatwoot/chatwoot/blob/611e861c3cd3b48824a7a69c2e626432bf05899d/app/javascript/dashboard/composables/useWhatsappCallSession.js)
- [Call service](https://github.com/chatwoot/chatwoot/blob/611e861c3cd3b48824a7a69c2e626432bf05899d/enterprise/app/services/whatsapp/call_service.rb)
- [Enterprise license](https://github.com/chatwoot/chatwoot/blob/611e861c3cd3b48824a7a69c2e626432bf05899d/enterprise/LICENSE)

The call-service implementation is under the Enterprise license, not a freely
reusable community backend. Review licenses before incorporating any dependency.

### Pipecat: server-side WhatsApp audio and voice-agent pipelines

Pipecat's WhatsApp client handles call webhooks, creates SmallWebRTC connections
and invokes Meta's pre-accept/accept actions. The inspected client tracks live
connections in process memory. It is a good reference for future AI voice and
session cleanup, but an example client does not supply our durable tenant-level
call state or distributed worker ownership. Server-side audio also introduces
compute/egress costs; speech/model/synthesis stages add latency.

- [Client at commit 7d96b511273d93a84ba1a1c762a89ea3a70477e1](https://github.com/pipecat-ai/pipecat/blob/7d96b511273d93a84ba1a1c762a89ea3a70477e1/src/pipecat/transports/whatsapp/client.py)
- [WhatsApp integration guide](https://docs.pipecat.ai/pipecat/features/whatsapp)

The inspected client identifies its license as BSD-2-Clause.

### Asterisk and SIPhon: SIP and media bridging

Asterisk supplies SIP endpoints, browser WebRTC support and programmable
channels/bridges through ARI. It is a suitable foundation when PBX extensions,
queues or IVR become actual requirements, at the cost of more voice operations.
It is not a prebuilt Social Connect WhatsApp adapter.

- [Asterisk WebRTC clients](https://docs.asterisk.org/Configuration/WebRTC/Configuring-Asterisk-for-WebRTC-Clients/)
- [Asterisk ARI bridges](https://docs.asterisk.org/Configuration/Interfaces/Asterisk-REST-Interface-ARI/Introduction-to-ARI-and-Bridges/)

SIPhon publishes an actual WhatsApp SIP example: Meta's SIP leg is bridged to an
internal SIP network, with RTPengine handling media. The lesson is separation of
routing/signaling from media. Treat the example as a reference requiring
interoperability and security testing, not proven production capacity.

- [SIPhon WhatsApp example](https://github.com/siphon-project/siphon-sip/blob/main/examples/whatsapp_calling.py)

### LiveKit: rooms, participants and a separate Cloud connector

The open-source SIP service brings SIP callers into rooms, uses Redis for
coordination/session state and needs a publicly reachable voice deployment. This
is useful for future human/AI participant handoffs. It adds infrastructure and
should not be assumed compatible with Meta without an interoperability test.

- [SIP service at commit a99e70a7eab031619ac237bc0be48e8908742572](https://github.com/livekit/sip/tree/a99e70a7eab031619ac237bc0be48e8908742572)
- [SIP service architecture](https://github.com/livekit/sip/blob/a99e70a7eab031619ac237bc0be48e8908742572/README.md)

The ready-made WhatsApp Connector is documented as **LiveKit Cloud-only**. It
handles WhatsApp audio/call lifecycle and can attach participants/agents to a
room, but it is not the self-hosted open-source SIP service.

- [WhatsApp Connector and its hosting requirements](https://docs.livekit.io/telephony/connectors/whatsapp/)

### Meowcaller: a separate unofficial linked-device approach

The project advertises calling through a whatsmeow-linked WhatsApp Web session.
This is not Meta's Calling API. Do not imply our existing QR messaging bridge
already supports calling. Keep this path out of the first production design;
assess compatibility, platform-policy/account risk and maintenance separately.

- [Meowcaller project](https://github.com/purpshell/meowcaller)

### Coturn: supporting infrastructure, not a phone system

Coturn implements STUN/TURN for connectivity through NAT and restrictive
networks. It is a candidate fallback relay for direct browser media, not a
replacement for Meta call control or a transcoding/recording server.

- [Coturn](https://github.com/coturn/coturn)

## Meta constraints to recheck at implementation

The current overview lists an eligible Cloud API number, messaging permissions,
calling enabled, and a daily messaging limit of at least 2,000 unique
recipients. Test/sandbox exceptions exist. The limit is Meta's capability, not
our internal campaign budget. Inbound calls have no Meta calling charge;
outbound calling is billed separately. Infrastructure costs remain. The Graph
path uses `calls` webhooks; SIP is an alternative.

- [Meta Calling overview](https://developers.facebook.com/documentation/business-messaging/whatsapp/calling)

Outbound is region- and permission-dependent. Meta also documents limited
quality-based exceptions for eligible Colombia/Mexico numbers. Do not hardcode
one global consent model. A future Pakistan-oriented slice should begin with
explicit permission checks and current provider capability data.

- [Business-initiated calls and lifecycle](https://developers.facebook.com/documentation/business-messaging/whatsapp/calling/business-initiated-calls)

Some detailed Meta SIP/inbound documentation pages were not retrievable during
this review. SIP specifics, exact timing, supported codecs, forwarding policy,
recording options and current account limits must be revalidated against the
selected API version/account before treating them as an implementation contract.
No per-number eligibility or live calling test was performed for this research.

## Recommendation and trade-offs

| Approach                          | Useful now                                            | Principal trade-off                                         |
| --------------------------------- | ----------------------------------------------------- | ----------------------------------------------------------- |
| Meta Graph + browser WebRTC       | Recommended human-inbound first slice                 | Browser lifetime, network reachability and TURN reliability |
| SIP + PBX/media bridge            | When extensions, IVR or advanced routing are required | More services and voice operations; interoperability work   |
| Server WebRTC/rooms + AI pipeline | Later voice automation or participant handoffs        | Per-call media compute, egress and speech/model latency     |
| Unofficial linked-device calls    | Separate investigation only                           | Different protocol/session surface and platform risk        |

Combine Chatwoot's conversation/ownership patterns, Pipecat's explicit session
cleanup, and a transport-adapter boundary inspired by SIP/room systems. Do not
install every reference project or build an AI voice engine for a human-call
MVP. These are design judgments, not measured throughput or latency results.
