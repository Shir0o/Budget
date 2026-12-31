# Cloud MCP server

A Cloudflare Worker that lets AI apps (Claude on the web, phone or desktop, or any MCP client) read your budget from anywhere, and in read-write mode make the few safe changes listed below. It reads compact, encrypted summaries that your phone or Mac leave in Google Drive after each sync, and saves each change you ask for as an encrypted request that the app applies the next time it syncs. It keeps no copy of the budget between calls. Why it works this way: [ADR 0004](../docs/adr/0004-cloud-mcp-server.md).

> **Before you start:** the server reads what your phone or Mac has synced to Drive, so Drive sync has to be running in the app first. The Worker's Google client must live in the **same Google Cloud project** as the app's, because each project gets its own hidden app folder.

## What it can do

- **Read:** every read tool of [ticket 13](../docs/wayfinder/tickets/13-mcp-tools-redaction.md), with the same redaction of card and account numbers.
- **Write (only with `MCP_MODE=read-write`):** each change is saved as a request and answers `pending`; the phone or Mac applies it the next time the app opens or syncs (a Mac leaves it to the phone for 10 minutes when both sync), and `list_requests` shows which are pending, applied or refused. By default `suggest_review` (fills a line's Category and Personal/Business, and the transaction's memo; the line stays Unreviewed until you confirm it in the app), `update_transaction` (payee, date, memo, cleared) and `revert_change` (undoes one change, made through MCP or in the app). Set `MCP_WRITE_TOOLS` to a list of tools from ticket 13, or to `all`. The repo ships `MCP_MODE: "read-only"` and `MCP_WRITE_TOOLS: ""`, so writes are opt-in.
- **Add a transaction:** `create_transaction` adds a transaction when you ask for it in an AI chat, for example a cash tip, with its lines' Category, Personal or Business status and Business Tag. The lines must add up to its amount, and they stay Unreviewed until you confirm them in the app. Name it in `MCP_WRITE_TOOLS` (or set `all`) to offer it.
- **Retag a Reviewed line:** `retag_line` changes a line's Personal or Business status and Business Tag (and a gift's recipient) when you ask for it in an AI chat, for example to move a meal from Other business expense to Meals. A gift whose recipient you'll name later can be marked *recipient needed*: it counts as $0 on the Business report, which lists it with an *Add recipient* button. The line stays Reviewed and keeps its Category. Name it in `MCP_WRITE_TOOLS` (or set `all`) to offer it.
- **Split a line:** `split_line` splits one line into two or more parts when you ask for it in an AI chat, for example a gift for two people, each part with its own amount, Personal or Business status and recipient. The parts keep the line's Category, and a Reviewed line's parts stay Reviewed. Name it in `MCP_WRITE_TOOLS` (or set `all`) to offer it.
- **Move a line to another Category:** `set_line_category` moves one line when you ask for it in an AI chat. The line keeps its Personal or Business status and its Review state. Name it in `MCP_WRITE_TOOLS` (or set `all`) to offer it.
- **Rename:** `rename_account`, `rename_category` and `rename_category_group` rename when you ask. A full account or card number in a name is refused. Name them in `MCP_WRITE_TOOLS` (or set `all`) to offer them.
- **Change an account's type:** `set_account_type` moves an account between checking, savings, cash, creditCard and tracking when you ask. The account keeps its name, transactions and balances. Changing between creditCard and the other types recomputes the budget math: card spending, overspending and the Card Payment Category follow the account's new type, and changing back restores the dormant Card Payment Category. Name it in `MCP_WRITE_TOOLS` (or set `all`) to offer it.
- **Set a Category's Assigned:** `assign` sets what a Category has Assigned in a month when you ask, for example to set an assignment to an exact amount. It is one change in Change History that you can revert. Name it in `MCP_WRITE_TOOLS` (or set `all`) to offer it.
- **Everything else the app edits:** split a transaction (`split_transaction`), move money between Categories (`move_money`), Assign all and Reduce overfunding (`assign_all_underfunded`, `reduce_overfunding`), Targets and their funding (`set_target`, `set_average_target`, `clear_target`, `set_automation_mode`, `set_priority`), Categories and groups (`create_category`, `create_category_group`, `archive_category`), accounts (`add_account`, `archive_account`, `unarchive_account`), transfers (`create_transfer`), reconciling (`reconcile`), Scheduled Transactions (`list_schedules`, `create_schedule`, `update_schedule`, `enter_schedule`, `delete_schedule`), custom Business Tags (`create_business_tag`, `set_business_use`) and deleting a transaction (`delete_transaction`). Each is one change you can revert; the two deletes are marked destructive, so an AI app asks before using them.
- **New tools without a redeploy:** with `MCP_WRITE_TOOLS` set to `all`, the app lists its write tools in the summary it leaves in Drive, and the Worker offers any it doesn't know yet. A write tool added to the app works once the app has synced; reconnect the AI app if it caches the tool list.
- **Clear an old import from Review:** `all` includes it; with a list, add `mark_imported_reviewed` to `MCP_WRITE_TOOLS` to let an AI app mark Reviewed, as one change you can revert, the Unreviewed lines an Actual import brought in before imports arrived Reviewed. It only touches imported lines that already have a Category and Personal or Business (and a recipient for a gift). Take it out of the list again once you've used it.
- **Never:** delete a budget, an account or a Category, mark a line Reviewed that you entered, bank sync fetched or an AI app added, or touch sync, keys or bank connections.

Every change shows in the app's Change History as `mcp:<client name>`, on the device that applied it, and can be reverted there.

## Costs and limits

- **Workers Free is enough.** A read opens the summary index and the one or two summary files it needs (4 to 8 Drive requests with the Google token refresh), and a change uploads one request (4). Free allows 50 outbound requests and 10 ms of CPU a call. With a made-up budget of 5,000 transactions, warm calls took 2 to 10 ms of CPU in testing; the first call after the Worker starts takes about 100 ms while its code compiles.
- **Answers are as fresh as the last sync** from your phone or Mac, which now also runs when the app opens or comes back after 5 minutes. Each answer carries `asOf`, when the summaries were made. A search with a payee, memo or amount filter looks through the newest 300 transactions in the range and says so when there may be more.
- **Changes wait for the app.** Open it (with Encrypted sync on) to apply what an AI app asked for.

## Set up

You need Node 20 or newer and the Dart SDK (the build compiles the budget logic from `packages/budget_cloud` to JavaScript).

1. **Install and sign in.**
   ```sh
   cd mcp
   npm ci
   npx wrangler login
   ```
2. **Nothing to do for the key-value store** that holds the approvals for your MCP clients: the first deploy makes it and keeps the Worker linked to it. If Wrangler writes its id into `wrangler.jsonc` afterwards, you don't need to commit that line.
3. **Make a Google OAuth client** for the Worker. In the Google Cloud console, open the project the app's Google sign-in uses, then *APIs & Services › Credentials › Create credentials › OAuth client ID*, type *Web application*, with `https://developers.google.com/oauthplayground` as an authorized redirect URI.
4. **Get a refresh token** for that client, limited to the app folder. In the [OAuth 2.0 Playground](https://developers.google.com/oauthplayground), open the gear, tick *Use your own OAuth credentials* and enter the client id and secret. Authorize only `https://www.googleapis.com/auth/drive.appdata`, sign in with the Google account the app syncs to, then *Exchange authorization code for tokens* and copy the refresh token. If the project's consent screen is still in *Testing*, Google expires the token after 7 days, so publish it to *In production*. Google may then show an "unverified app" warning when you sign in, which is expected for an app only you use.
5. **Store the secrets.** Each command asks for the value; nothing goes in the repo.
   ```sh
   npx wrangler secret put BUDGET_PAIRING_CODE    # app: Encrypted sync › Pair a device › copy the code
   npx wrangler secret put MCP_ACCESS_PASSWORD    # a new password, 20 characters or more
   npx wrangler secret put GOOGLE_CLIENT_ID
   npx wrangler secret put GOOGLE_CLIENT_SECRET
   npx wrangler secret put GOOGLE_REFRESH_TOKEN
   ```
   The pairing code holds the Budget Key, so anyone with access to this Cloudflare account can read the budget.
6. **Deploy.** Note the address it prints, `https://<your worker>`.
   ```sh
   npm run deploy
   ```
   The Worker works out its own address from each request. To pin it, for example on a custom domain, add `"PUBLIC_URL": "https://<your address>"` under `vars` in `wrangler.jsonc`.
7. **Connect an AI app.** Add a custom connector (in Claude: *Settings › Connectors › Add custom connector*) with the address `https://<your worker>/mcp`. It opens a page on your Worker that asks for `MCP_ACCESS_PASSWORD`. If the server is in read-write mode, that page also asks whether this app may make changes.

## Daily order-email check (optional)

Once a day at 15:00 UTC the Worker can look in your Gmail for new order confirmations from Amazon, Walmart and AliExpress, read each order's number, items and total with plain code (no AI), and leave them as offers in a sealed file in its own Drive folder. Under *Settings › Store item names* the app matches them to bank lines by store, amount and date, and nothing changes until you tap *Add item names* or *Split by item*. It reads the newest 20 matching emails from the last 3 days each time (so a run stays under Free's 50 requests), cut down to their text before the budget code reads them; set `"ORDER_EMAIL_DAYS"` under `vars` (1 to 30) to look further back. Newer Amazon emails name only the items' departments, so those orders show as, say, "Toys & Games, Books".

To turn it on:

1. In the Google Cloud console for the same project, enable the **Gmail API** (*APIs & Services › Library*).
2. In the [OAuth 2.0 Playground](https://developers.google.com/oauthplayground), with your own credentials as in step 4 of Set up, authorize only `https://www.googleapis.com/auth/gmail.readonly`, sign in with the Gmail account the orders go to, and copy the refresh token. This is read-only: the Worker can't send, change or delete mail. The same *In production* note applies, or the token stops working after 7 days.
3. Store it and deploy:
   ```sh
   npx wrangler secret put GMAIL_REFRESH_TOKEN
   npm run deploy
   ```
4. The first check runs at the next 15:00 UTC. Its one-line outcome shows in the Cloudflare dashboard under *Workers › budget-mcp › Logs*; no email text is logged.

To turn it off, `npx wrangler secret delete GMAIL_REFRESH_TOKEN` and revoke the token at [myaccount.google.com/permissions](https://myaccount.google.com/permissions).

## Read-write mode

Set `"MCP_MODE": "read-write"` and `"MCP_WRITE_TOOLS"` in `wrangler.jsonc` and deploy. The shipped config keeps `MCP_MODE` at `"read-only"` and `MCP_WRITE_TOOLS` empty, so nothing changes the budget until you opt in. With `MCP_WRITE_TOOLS` empty or omitted, a read-write server offers the default three tools (`suggest_review`, `update_transaction`, `revert_change`); a comma-separated list names specific tools, and `all` offers every one. AI apps you approved before stay read-only until you connect them again and tick *Allow changes*.

## Turn it off

- **Stop the AI apps:** remove the connector in each app. To cut every approved app off at once, make a new key-value store with `npx wrangler kv namespace create OAUTH_KV`, put the id it prints into the `OAUTH_KV` entry of `wrangler.jsonc` as `"id"`, and deploy; each app then has to be approved again.
- **Stop the server:** `npx wrangler delete`. Then make a new Budget Key in the app (Recovery phrase screen) so the copy in Cloudflare no longer opens the budget, and revoke the refresh token at [myaccount.google.com/permissions](https://myaccount.google.com/permissions).

## Develop

```sh
npm run check   # TypeScript
npm run smoke   # builds the Dart code and runs the tools against a fake Drive with made-up data (Node 22.6 or newer)
npm run dev     # local Worker; put the secrets in mcp/.dev.vars (ignored by git)
```
