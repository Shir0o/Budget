# MCP tools and redaction

- **Status:** closed
- **Type:** `wayfinder:grilling`
- **Map:** [Budget business logic](../map.md)

## Question

Which MCP tools does the local server expose, what are its write limits, and how are card and account numbers kept away from AI agents?

## Resolution

### Server

- A `budget-mcp` command-line binary bundled with the **macOS app only**. It uses stdio transport and is launched by the MCP client (Claude Desktop, Antigravity, and others).
- It reads and writes the same local encrypted database. The key comes from a Keychain item shared with the app. Writes are appended as events, and the app picks them up live.
- **Settings → MCP:** `Off` (default), `Read-only`, or `Read-write`, chosen per budget. Settings shows a copy-paste client config. Every connection appears as "Last used by <client> at <time>".

### Read tools

`list_budgets`, `get_month(month)`, `list_categories`, `list_accounts`, `search_transactions(filters, page)` (≤ 200 results per page), `get_transaction`, `list_unreviewed`, `list_targets`, `get_forecast(months)`, `get_business_report(year)`, `get_change_history(filters)`, `get_category_history(categoryId, month, months)` (one Category across up to 24 months: each month's Carry, Assigned, Activity and Available, and every transaction, Assignment and change with the Available it left).

### Write tools (Read-write mode only)

- **Transactions:** `create_transaction`, `update_transaction` (payee, date, amount, memo, cleared), `split_transaction`, `create_transfer`, `reconcile`, and `delete_transaction` (a transfer's both sides; revertable, and marked destructive so the client asks first).
- **Assignments:** `assign(category, month, amount)`, `move_money(from, to, month, amount)`, `assign_all_underfunded(month)`, `reduce_overfunding(month)`.
- **Schedules and targets:** `list_schedules` (a read), `create_schedule`, `update_schedule`, `enter_schedule`, `delete_schedule` (revertable, marked destructive), `set_target`, `set_average_target`, `clear_target`, `set_automation_mode`, `set_priority`.
- **Categories:** `create_category`, `create_category_group`, `rename_category` (hidden ones too), `rename_category_group`, `archive_category`.
- **Business Tags:** `create_business_tag`, `set_business_use`.
- **Accounts:** `add_account`, `archive_account` (balance must be 0.00), `unarchive_account`, `rename_account` (a full account or card number is refused; a last-4 suffix is fine), and `set_account_type(accountId, type)` with type one of checking, savings, cash, creditCard, tracking. The account keeps its name, transactions and balances. Changing between creditCard and the other types recomputes the budget math, because every card behavior is judged by the account's current type; converting to creditCard creates its Card Payment Category (reusing a dormant one) in the same change, and changing away never deletes or detaches it (ticket 07).
- **Lines:** `retag_line`, `split_line` and `set_line_category` change a line when the person asks for it in a chat, keeping its Review state (ADR 0003, amended).
- **Review pre-fill:** `suggest_review(transaction, line, category, business, memo)` **fills in** category and business status, and the transaction's memo, but the line **stays Unreviewed** until you confirm it in the app. This keeps "I check each transaction myself" true.
- **Revert:** `revert_change(groupId)`, for any group Change History lists, the app's own included, as the app's Revert does. Reverting a person's change is a person's ask in a chat, and the revert is itself a change that can be reverted.
- **Requests applied once:** on the cloud server each write is a request the app applies. Its change is named after the request (`mcp-<request id>`), so a request that went in before a sync stopped halfway is reported as applied with its first time, never applied twice or refused as unchanged.

### Never exposed

- Deleting budgets, accounts or Categories. MCP can only archive accounts and Categories. A transaction or a schedule can be deleted, as one revertable change.
- Bank-sync credentials or settings, confirming or rejecting a bank match and linking a transfer (each a Review decision, ADR 0003), restoring to a date, sync and key settings, MCP settings, export or backup, redaction, and marking a line Reviewed. The one exception is `mark_imported_reviewed`, which marks Reviewed the lines a one-time import brought in that need nothing more (ADR 0003, amended).

### Audit

- Each tool call is one event group with `actor = mcp:<clientInfo.name>`, shown in Change History and revertable (ticket 11).

### Redaction (applies to every string the server returns, including memo, payee, account name, and notes)

1. **Card-like numbers:** a run of 12–19 digits (spaces and dashes allowed) that passes the Luhn check becomes `[card ••1234]`.
2. **Routing numbers:** 9 digits with a valid ABA checksum become `[routing]`.
3. **Other long numbers:** any other run of ≥ 8 digits becomes `[number ••1234]`.
4. **Account names:** reduced to at most a last-4 suffix.

- **Inputs:** write tools **reject** values that match rules 1–3, with the error "Account or card numbers can't be stored."

### Cloud server (ADR 0004)

An optional Cloudflare Worker (`mcp/`) serves the same tools over HTTPS by joining Drive sync as the device `cloud-mcp`. It is read-only unless set to read-write, offers only the write tools in `MCP_WRITE_TOOLS` (by default `suggest_review`, `update_transaction` and `revert_change`; `all` offers every one, and any the app lists in its summary that the Worker doesn't know yet), and asks for the owner's password before approving each MCP client. Setup: [mcp/README.md](../../../mcp/README.md).
