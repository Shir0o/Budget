# 0004 Optional cloud MCP server as one more sync device

- **Status:** proposed (2026-11-27)
- **Amends:** [0002](0002-encrypted-google-drive-sync.md) (no server), [ticket 13](../wayfinder/tickets/13-mcp-tools-redaction.md) (stdio on the Mac only)

## Context

The MCP server of ticket 13 runs on the Mac over stdio, so AI apps on the phone or the web can't reach the budget, and it only answers while the Mac is on. The owner picked a cloud server: a Cloudflare Worker on their own Cloudflare account that any MCP client can reach over HTTPS.

The budget has no server of its own (ADR 0002). Its only shared copy is the encrypted segments in Google Drive's app data folder.

## Decision

An **opt-in** Cloudflare Worker (`mcp/`) that joins the budget's Drive sync as one more device, `cloud-mcp`:

- **Reads:** each call lists every device folder, opens the segments with the Budget Key and replays the Events. It keeps nothing between calls: no database, no cache of the budget.
- **Writes:** a write tool runs one Command as `mcp:<client>`, then uploads only its own new Events to its own folder (`<budgetId>/cloud-mcp/seg-*.bin`), as a phone or Mac would. If the upload fails, the change is dropped and the call says so.
- **Same tools and rules as ticket 13:** the budget logic is `budget_core`, `budget_sync` and `budget_mcp`'s tools compiled to JavaScript (`packages/budget_cloud`), not a rewrite. Redaction, the refusal of card and account numbers, and "only MCP's own changes can be reverted" carry over unchanged.
- **Read-only by default.** `MCP_MODE=read-write` adds only the write tools in `MCP_WRITE_TOOLS`, by default `suggest_review` (fill a line's Category and Personal/Business, and the transaction's memo), `update_transaction` (payee, date, memo, cleared) and `revert_change`. No tool deletes a budget, an account or a Category. The one tool that marks lines Reviewed, `mark_imported_reviewed`, only touches lines a one-time import brought in and is offered only when `MCP_WRITE_TOOLS` names it (ADR 0003, amended). `retag_line` changes a line's business status on request, keeping it Reviewed, `split_line` splits a line into parts the same way, and `set_line_category` moves a line to another Category the same way (ADR 0003, amended). `create_transaction` adds an Unreviewed transaction on request. `rename_account`, `rename_category` and `rename_category_group` rename on request. Amended 2026-12-05: `MCP_WRITE_TOOLS=all` offers every write tool. The shipped config keeps `MCP_MODE=read-only` with `MCP_WRITE_TOOLS=""` (the default three tools), so writes are opt-in. The app lists its write tools' specs in the summary index, so a Worker built before a tool was added still offers it once the app has synced, and the app's engine checks it when it applies the request: adding a tool needs an app update, not a Worker redeploy. `delete_transaction` and `delete_schedule` are one revertable change each and carry MCP's `destructiveHint`, and `revert_change` reverts any change in Change History, as the app's Revert does. A request's change is named after the request, so a request applied before a sync stopped halfway is reported as applied on the next run instead of refused.
- **Access:** OAuth 2.1 (`@cloudflare/workers-oauth-provider`). Each MCP client is approved once on a consent page that asks for the owner's password (`MCP_ACCESS_PASSWORD`, 20+ characters). A connection may be approved read-only even when the server allows writes. GET on `/mcp` answers 405, so clients don't hold a stream open.
- **Secrets** live in the owner's Cloudflare account as Worker secrets: the pairing code (budget id and Budget Key), a Google OAuth client and refresh token limited to `drive.appdata` in the app's own Cloud project, and the consent password.

## Consequences

- The Budget Key leaves the owner's devices: a copy sits in Cloudflare's secret store, and the Worker sees plaintext while it runs. Anyone who controls the Cloudflare account can read the budget. This is the price of reaching the budget from anywhere; turning the Worker off and rotating the Budget Key (Recovery phrase screen) ends it.
- Answers are only as fresh as the last sync from the phone or Mac.
- Replaying the whole log on every call costs CPU: about 1.5 s for a made-up budget of 10,000 transactions, more for a write. That needs Workers Paid (the free plan allows 10 ms per request). Snapshots keep the number of files small.
- Two writes at the same moment can both upload a segment with the same number. Both are read and merged by Event id, so nothing is lost.
- Amended for issue 4: an optional daily cron reads new Amazon, Walmart and AliExpress order emails through the Gmail API with a second refresh token, limited to `gmail.readonly`, and keeps the orders it reads, sealed with the Budget Key, in an `orders.json` file in its own Drive folder for 120 days. That file holds no Events, so sync and join pass over it. The app matches those orders to bank lines and a person applies each one (ADR 0003); the Worker never changes the budget from an email. Gmail access means the Cloudflare account can also read that mailbox while the token is stored.
- `budget_sync`'s `dart:io` transport moved to its own file, and `budget_sync/core.dart` and `budget_mcp/tools.dart` export the parts that also compile to JavaScript.

- Amended for Workers Free (10 ms of CPU and 50 outbound requests a call): the Worker no longer replays the event log or writes Events. After each sync the phone or Mac (the app syncs on open and on resume too) writes gzip'd summaries, sealed with the Budget Key like every other file, into a reserved `mcp` folder under the budget's folder: an index, and content-addressed files for months, transaction pages, the review queue, forecasts, business reports and history. Read tools open only those. A write tool checks its arguments and saves one sealed request file there; the app applies it through its own engine as `mcp:<client>`, records the outcome in the next index, and deletes the request. A Mac leaves a request to an Android phone for 10 minutes so the two don't both apply it, and each device's syncs run one at a time. Sync skips the `mcp` folder, and folds the server's old per-call segments into one snapshot. The order-email check cuts each email to its text in the Worker's own regexes and reads at most 20 a run.

## Alternatives rejected

- **The Mac's stdio server behind a tunnel:** free, but only answers while the Mac is awake, and only as fresh as the Mac's last sync.
- **Porting the tools to TypeScript:** two copies of the budget math to keep in step.
- **Keeping a decrypted copy in Cloudflare (D1 or KV):** faster, but a standing plaintext copy of the budget outside the owner's devices.
