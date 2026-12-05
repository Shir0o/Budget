# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

One person — the owner — budgeting their own money, mainly on Android and secondarily on a Mac. Android is the daily device; the Mac is where they do desk work. The same person sometimes needs to separate self-employment expenses for Schedule C, but they are not a separate audience.

## Product Purpose

A private, local-first, zero-based envelope budget. It exists so one person can give every dollar a job, see what each Category can actually spend, and keep complete control of their financial data. Success means Ready to Assign is driven to zero by deliberate Assignments, every transaction is personally Reviewed, and nothing leaves the device unless the owner opts in.

## Positioning

The mechanism a neighboring budget app could not truthfully copy: **nothing is categorized automatically**. Only a person's tap marks a line Reviewed, and every state change is an attributed, replayable Event. That same Event log gives full Change History with revert, audited history, and an MCP interface where AI agents can read and (opt-in) write but can never delete a line or mark one Reviewed.

## Operating Context

- The monthly ritual: assign Ready to Assign across Categories, handle Overspending, cover credit card spending through each card's Card Payment Category, and reconcile accounts against the bank.
- Several Budgets are allowed; each is self-contained. Currency is always USD.
- Android is primary; macOS is a first-class second target with its own desktop window (toolbar and sidebar beside the content). Both use one Flutter/Material visual language, not a separate per-OS design.
- One-time migration from an Actual Budget export, with a four-part comparison against an old YNAB export and one-by-one pull-in of missing items.
- Optional integrations, all off by default and opt-in: read-only SimpleFIN bank sync (token on one device), end-to-end encrypted device sync through the owner's own Google Drive, and a macOS MCP server for AI agents.
- Business Tagging maps transactions to Schedule C lines for a yearly deductible report with CSV export.
- Assets are an analytical overlay for cost-of-ownership and cost-per-use; they never alter cash envelopes.

## Capabilities and Constraints

Confirmed capabilities: zero-based budgeting with rollover and YNAB-style credit card handling; five Target kinds (Repeating, One-time by date, Keep at least, Driven by schedule, Average spending); per-Category Automation Mode (off, suggest, auto); a 12-month Forecast; manual Review with Business Tags; Change History and revert; bank sync and transaction matching; encrypted multi-device sync with QR pairing and a 24-word recovery phrase; MCP read/read-write; Actual import and YNAB comparison; CSV/JSON export.

Hard constraints future work must preserve:

- Money is `int` cents. Floating point is never used.
- Every state change is an Event ([ADR 0001](docs/adr/0001-event-log-source-of-truth.md)); state is the replay of Events.
- No auto-categorization ([ADR 0003](docs/adr/0003-no-auto-categorization.md)); only a person's tap marks a line Reviewed.
- `packages/budget_core` stays pure Dart with no Flutter imports.
- Full bank account and card numbers are never stored.
- The repo is public: real financial exports live only in the gitignored `private/` directory, test fixtures are synthetic, and real transaction contents never appear in issues, tickets, PRs, or committed assets.
- Out of scope: sharing or households, iOS, Windows, web, mileage and home office, filing taxes or tax advice, and product naming/branding.

## Evidence on Hand

- Real Actual and YNAB export zips exist only in the gitignored `private/` and were used to verify migration formats, flag labels, `#tags`, and account/Category pairings (ticket 18). They must never be committed or quoted.
- Synthetic fixtures in `app/test` and `packages/*/test` are the only test data.
- Durable decisions live in `docs/wayfinder/tickets/` (19 tickets) and `docs/adr/` (4 ADRs); the glossary is `CONTEXT.md`.
- No testimonials, press, customer logos, benchmarks, or pricing claims exist; future work must not invent them.

## Product Principles

1. **The person decides, never the machine.** Automation may propose; a human tap is the only thing that finishes Review.
2. **Every change is attributable and reversible.** Event-sourced history is a promise to the owner, not an implementation detail.
3. **Private by default.** Offline, encrypted at rest, zero telemetry, and every integration opt-in.
4. **Own your data, leave freely.** Local-first storage with plain CSV/JSON export and no account.
5. **Exact money.** Integer cents, explicit Assignments, no rounding away a cent.
