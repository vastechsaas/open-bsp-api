# Shop Optica: supplied FAQ coverage

Updated: 2026-12-17 (Asia/Karachi). Status: planning input only; questions
supplied, answers not approved.

Reference supplied by the owner:
[Optica GlooMaps](https://www.gloomaps.com/mobile/NL5obfQTur). The web reader
could not access that URL. This mapping uses the question outline pasted in
chat, not an independently verified reading of the diagram.

Related documents: [business extraction](./shop-optica-general-business.md) and
[context design proposal](./shop-optica-context-design-notes.md).

## Use the categories as organization, not a mandatory menu

The four categories describe coverage for a free-text FAQ agent. A customer
should be able to ask a question directly without navigating numbered options.
Keep Q1–Q16 as references for review and tests, not execution steps. Several
questions can use one shared structured node; do not repeat the same facts
across sixteen separate answers.

## Coverage and proposed sources

| Category                   | Supplied questions                                                        | Proposed source/node                                                                                | Approval or capability gap                                                                                       |
| -------------------------- | ------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| Timings & Doctor Schedule  | Q1 shop hours; Q4 Sunday opening; Q2 Friday prayer breaks                 | Branch-specific opening-hours node with weekday hours and exceptions                                | Owner must confirm hours, closures and break times per branch; Sunday retail hours are not Sunday dispatch rules |
| Timings & Doctor Schedule  | Q3 doctor hours; Q6 appointment requirement                               | Branch-specific doctor-schedule and appointment-policy node                                         | Confirm provider schedule and walk-in/appointment rules; no live booking or diagnosis implied                    |
| Glasses & Pricing          | Q5 time to prepare glasses                                                | Approved preparation-times node with order/lens conditions                                          | Owner must distinguish preparation, shipping and arrival; actual order ETA needs an authorized order source      |
| Glasses & Pricing          | Q9 glasses types; Q11 lens types                                          | Approved general terminology/service capabilities plus Shopify for actual products                  | Owner must supply supported services; current catalog details come from Shopify, not this website extraction     |
| Glasses & Pricing          | Q12 starting frame/lens prices                                            | Shopify product/variant lookup where supported; otherwise approved, dated service-price information | Never infer the shop-wide lowest price from partial results or an eyewear product price as a lens-service fee    |
| Glasses & Pricing          | Q10 website product or photo enquiry                                      | Shopify lookup for a resolvable product link/name; clarify ambiguous identification                 | Photo understanding is not assumed implemented; ask for a product link/name or offer human assistance            |
| Contact Lenses             | Q7 colored-lens brands; Q8 transparent lenses; Q13 powered colored lenses | Shopify for exact catalog products/variants; approved general contact-lens capabilities node        | Catalog presence is not proof every prescription or store has stock; do not prescribe lenses                     |
| Store Locations & Branches | Q14 Lahore shops; Q15 Lahore addresses; Q16 branches outside Lahore       | Shared branch directory using the seven extracted location nodes                                    | Owner must confirm active locations; filter by city rather than maintaining duplicate answer text                |

No product catalog scraping is added by this mapping. A product question in the
FAQ outline does not change the boundary: Shopify remains the product source.

## Proposed records

- Branch directory: one record per active branch, with city and address.
- Branch hours: weekday intervals, Sunday rules and Friday breaks, scoped to a
  branch and reviewed by its owner.
- Doctor schedule: separate from shop hours, with appointment policy and date
  applicability; do not invent real-time slot availability.
- Preparation policy: approved ranges and exceptions; not a delivery guarantee.
- General capabilities: approved explanations of services, distinct from current
  product availability and pricing.

Retain source, approval and version metadata from the context design. These are
proposed record groups, not a fixed database schema or populated JSON dataset.
Where facts are unknown, keep them unknown rather than using plausible defaults.

## Example follow-up

1. Customer: What time do you close?
2. Agent: Which branch would you like to visit? (unless already known in chat).
3. Customer: DHA Phase 6.
4. Agent: Answer only from approved hours for that branch. If missing, offer the
   approved contact instead of applying unscoped website hours.
5. Customer: Is the doctor there on Sunday?
6. Agent: Use that branch's approved doctor schedule, not its retail hours. Ask
   for a date if a dated schedule requires it; offer support when unconfirmed.

## Required business input

Request approved answers for all sixteen questions, grouped to avoid duplicate
work: a branch-hours/doctor-schedule sheet, preparation policy, supported
optical services, and active branch directory. Product/variant facts should be
checked through the existing Shopify integration before promising coverage.

Use the supplied Q IDs as the initial acceptance checklist. Include paraphrases,
branch follow-ups, missing information and questions mixing policy with product
data. Additional languages and photo handling require explicit scope agreement.

No agent, integration, database or deployment was changed. Production remains
unchanged.
