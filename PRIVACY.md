# Privacy Policy

_Last updated: 2027-01-01_

Budget is built so that we never receive your data.

## What we collect

**Nothing.** The app has no analytics, crash reporting, advertising, or account system, and there is no server operated by the developer.

The released Mac app checks GitHub once a day whether a new version is available, using its update feed (`appcast.xml` on this repository's GitHub releases). The request carries no budget data and is governed by GitHub's privacy policy.

The optional features below send data only to services that you set up and control (your own Google account, your own SimpleFIN account and, if you choose to run it, your own Cloudflare account). The developer never receives it.

## Where your data lives

- **On your device**, in an encrypted database. The keys that open it are kept in the system's secure storage (Keychain on macOS, Keystore on Android). On macOS, the optional MCP server also keeps a small plaintext `mcp.json` registry in the app's Application Support folder, readable only by you. It lists each budget's id, name and database file name, its MCP setting, this device's id, and the last MCP client that used it with the time; it holds no amounts, payees, keys or account numbers.
- **In your Google Drive**, only if you turn on device sync. The files are end-to-end encrypted with a Budget Key that only your devices hold, unless you deploy the Cloud MCP Worker, which keeps a copy in your Cloudflare account (see below). The app uses the hidden app-data folder and cannot see your other Drive files.

## Third parties you may choose to connect

| Service | When | What it receives |
|---|---|---|
| SimpleFIN Bridge | You turn on bank sync | Requests made with your SimpleFIN access token, sent from your device. Governed by SimpleFIN's own privacy policy and fees. |
| Google Drive | You turn on device sync | Encrypted files with structured file names (budget ID, device ID, platform, sequence/counts), sizes, and timing; never payees, amounts, or Categories |
| MCP clients (e.g. AI assistants) | You turn on the MCP server on macOS | Budget data you allow, with card and account numbers redacted. What the client does with it is governed by that client's policy. |
| Cloud MCP Worker (your own Cloudflare account) | You deploy it and connect an AI assistant | See "Cloud MCP Worker" below. |
| Gmail (read-only order check) | You add a Gmail token to your own Worker | See "Order emails" below. |

## Cloud MCP Worker (optional)

This is off unless you deploy it. It is a Cloudflare Worker that runs in **your own Cloudflare account**, not one operated by the developer, so that an AI assistant on your phone or the web can reach your budget.

- **Key custody.** To open your encrypted Drive files the Worker holds a copy of your Budget Key (inside the pairing code) as a Worker secret in your Cloudflare account, along with a Google refresh token limited to the hidden Drive app-data folder (`drive.appdata`) and the password that approves AI assistants. While it runs, the Worker sees your budget as plain text. Anyone with access to that Cloudflare account can read your budget, and Cloudflare processes the requests as your hosting provider.
- **What it reads and writes.** It reads compact, encrypted summaries that your phone or Mac leave in Drive after each sync, with card and account numbers redacted. It keeps no copy of your budget between calls. In read-write mode it saves each requested change as an encrypted request that the app applies on its next sync; each change shows in Change History and can be reverted. It never deletes a budget, account or Category.
- **AI assistants.** Whatever an assistant you connect receives is governed by that assistant's own privacy policy.

## Order emails (optional)

If you also add a Gmail token to your Worker, a daily check reads the newest matching order-confirmation emails from Amazon, Walmart and AliExpress from the last few days, with Gmail's **`gmail.readonly`** scope. It cannot send, change or delete mail. It extracts each order's number, items and total with plain code (no AI), and no email text is logged. The orders it finds are sealed with your Budget Key and kept in a file in the Worker's own folder in your Drive app-data folder for **120 days**, then dropped. The app matches them to bank lines, and nothing changes in your budget until you apply it. While the token is stored, anyone with access to your Cloudflare account can also read that mailbox.

## Google API Services User Data Policy

Budget's use and transfer to any other app of information received from Google APIs will adhere to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the Limited Use requirements.

The optional Google features ask for two restricted scopes, and only when you set them up yourself:

- **`drive.appdata`** lets device sync and a Cloud MCP Worker you deploy read and write Budget's own encrypted files in the hidden app-data folder. The Google client that requests it is your own.
- **`gmail.readonly`** lets a Cloud MCP Worker you deploy read the order-confirmation emails described under "Order emails (optional)".

Budget uses Google user data only to provide those user-facing features. It does not sell Google user data, does not use it for advertising or to determine creditworthiness, and does not transfer it to anyone except as needed to provide those features, to meet applicable law, or as part of a merger or acquisition with prior notice. The developer never receives the data: the Worker runs in your own Cloudflare account, and plain code extracts order details without a person reading your mail.

## Your controls

- **Rotate the Budget Key** (Settings, Encrypted sync, Rotate the key). This makes a new key, re-seals your budget in Drive and deletes every file the old key sealed. Other devices, including a Cloud MCP Worker, stop working until you pair them again with the new code.
- **Turn off the Worker.** Remove the connector in each AI assistant, run `npx wrangler delete` (or delete the Worker in Cloudflare), and then rotate the Budget Key so the copy in Cloudflare no longer opens your budget. See [mcp/README.md](mcp/README.md).
- **Turn off the order check.** Delete the Gmail token secret from the Worker (`npx wrangler secret delete GMAIL_REFRESH_TOKEN`) and revoke it at [myaccount.google.com/permissions](https://myaccount.google.com/permissions). The Worker's daily check still prunes orders older than 120 days while the Drive token remains. Revoke the Drive token there too if you remove the Worker.
- **Turn off device sync** in the app. The device stops syncing and nothing is removed. Delete the files in your Drive app-data folder from Google Drive's settings (Manage apps) if you want them gone.
- **Export and delete.** You can export your data at any time (encrypted backup, transactions or assignments as CSV, everything as JSON; the JSON is not encrypted). On Android, uninstalling the app removes its data from the device. On macOS, dragging the app to the Trash leaves its encrypted database and plaintext `mcp.json` MCP registry in `~/Library/Application Support/io.github.shir0o.budget/` and its keys and other settings in the login Keychain; to erase them, use **Delete all local data** in Settings first, or quit the app, delete that folder, and remove the Budget entries in Keychain Access. **Delete all local data** (Settings › Import and export on the Mac, Settings › Data on the phone) erases this device's budget files, keys, preferences, MCP registry and Google sign-in; it does not touch synced files in Google Drive or the Worker in Cloudflare. Because the developer holds none of your data, access, correction and deletion requests are all things you can do yourself with the controls above; there is nothing for the developer to look up or erase.
- **Imports.** A one-time import from an Actual Budget export file is read on your device and not uploaded anywhere.
- **Remove a stored card or account number.** See below.

## Sensitive numbers

Do not store full card or bank account numbers in the app. If one ends up in a memo or payee anyway, the app blocks it, redacts it before any MCP client sees it, and lets you remove it permanently from history.

## Children

The app has no sign-up and collects no personal information, from anyone of any age.

## Contact

Open an issue at https://github.com/Shir0o/budget/issues. Report security problems privately as described in [SECURITY.md](SECURITY.md).
