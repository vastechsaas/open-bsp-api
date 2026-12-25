# Social Connect documentation

Start here to find product and engineering documentation. This index is a map,
not one large specification for every feature.

## Feature documentation

| Feature             | Start here                                                                                                                               | Status of the linked material                                          |
| ------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------- |
| WhatsApp Calling    | [Feature overview](features/whatsapp-calling/README.md)                                                                                  | Research and proposed design; no calling implementation in this change |
| Campaigns           | [CloudAMQP architecture](campaign-cloudamqp.md), [sending policy](campaign-sending-policy-plan.md), [CSV export](campaign-log-export.md) | Existing feature documents; consult each document for rollout evidence |
| Knowledge & AI      | [Documents runbook](knowledge-documents-runbook.md), [production delivery](knowledge-controls-production-rollout.md)                     | Existing feature and operations documents                              |
| WhatsApp Web        | [Production rollout](whatsapp-web-production-rollout.md)                                                                                 | Existing feature and deployment record                                 |
| Chatbot integration | [Node bridge](scrum-117-node-chatbot-bridge.md), [support lifecycle](support-lifecycle-consistency.md)                                   | Existing integration and behavior documents                            |

Existing documents remain in place. Introduce a feature folder when creating or
substantially organizing a feature; do not move unrelated history just to match
the new layout.

## Engineering reference

- [Repository overview and local development](../README.md)
- [Development workflow](development-workflow.md)
- [Architecture documents](architecture/)
- [Architectural decision records](decisions/)
- [Integration contracts](integrations/)

## Documentation conventions

1. Keep a short `docs/features/<feature>/README.md` for purpose, scope, status
   and links. Split design/research/operations into pages as they become useful.
2. Distinguish proposed behavior, implemented behavior and verified deployment.
   Include a review date and an owner or review responsibility.
3. Store editable Mermaid diagrams beside their explanations. GitHub renders
   them from Markdown; no hand-maintained HTML is required.
4. Link work-tracking cards and pull requests rather than duplicating the full
   specification there. Update affected docs with the implementation PR.
5. Create an ADR when a significant choice is approved. A recommendation in a
   research document is not automatically an accepted decision.
6. Add a runbook before a feature is deployed. Do not present hypothetical
   operational commands as an existing production procedure.
7. Never commit API keys, credentials, signed media URLs, private recordings or
   customer payloads. Use placeholders and public reference material.
