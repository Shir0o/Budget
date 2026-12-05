// Runs the compiled budget logic (src/budget.dart.js) against a fake Google
// Drive holding a made-up synced budget and its summaries: a read, a write
// saved as a request, and the request listed. `npm run smoke` builds both first.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { compactMessage } from "../src/compact.ts";
import { fakeDrive } from "./fake-drive.mjs";

const fixture = JSON.parse(readFileSync(new URL("./.fixture.json", import.meta.url), "utf8"));
const drive = fakeDrive(fixture.files);
globalThis.fetch = drive.fetch;
await import("../src/prelude.js");
await import("../src/budget.dart.js");

const config = { pairingCode: fixture.pairingCode, mode: "read-write" };
const ask = async (request) =>
  JSON.parse(await globalThis.budgetMcp(JSON.stringify({ config, accessToken: "test-token", ...request })));
const call = async (name, args, client = "Smoke") => {
  const answer = await ask({ method: "call", name, client, arguments: { budgetId: fixture.budgetId, ...args } });
  return { ...answer, body: JSON.parse(answer.text) };
};

const { tools } = await ask({ method: "list" });
const names = tools.map((tool) => tool.name);
assert.ok(names.includes("list_accounts"));
assert.ok(names.includes("suggest_review"));
assert.ok(!names.some((name) => name.startsWith("delete") || name === "mark_reviewed"));

const accounts = await call("list_accounts", {});
assert.equal(accounts.isError, false, accounts.text);
assert.equal(accounts.body.accounts.length, 1);

const suggestion = await call("suggest_review", {
  transactionId: fixture.transactionId,
  lineId: fixture.lineId,
  categoryId: fixture.categoryId,
});
assert.equal(suggestion.isError, false, suggestion.text);
assert.equal(suggestion.body.status, "pending", "a write is saved for the app");

const requests = await call("list_requests", {});
assert.equal(requests.body.pending.length, 1);
assert.equal(requests.body.pending[0].tool, "suggest_review");

const unreviewed = await call("list_unreviewed", {});
assert.equal(unreviewed.body.lines.length, 1, "the line stays Unreviewed");
assert.equal(unreviewed.body.lines[0].needs, "category", "nothing changes until the app applies it");

assert.ok(names.includes("get_category_history"));
const history = await call("get_category_history", { categoryId: fixture.categoryId, months: 24 });
assert.equal(history.isError, false, history.text);
assert.ok(Array.isArray(history.body.months), "one Category's months, newest first");

const refused = await call("assign", { categoryId: fixture.categoryId, amountCents: 100 });
assert.equal(refused.isError, true);

// The daily order-email check: made-up Amazon and Walmart emails, as
// Gmail's API returns them, cut down the way the Worker cuts them, become
// offers in Drive, and the budget itself doesn't change.
const b64url = (text) => Buffer.from(text, "utf8").toString("base64url");
const gmail = (from, subject, parts) => ({
  mimeType: "multipart/alternative",
  headers: [
    { name: "From", value: from },
    { name: "Subject", value: subject },
    { name: "Date", value: "Tue, 10 Nov 2026 08:00:00 +0000" },
  ],
  parts: parts.map(([mimeType, text]) => ({
    mimeType,
    filename: "",
    headers: [{ name: "Content-Type", value: `${mimeType}; charset=UTF-8` }],
    body: { data: b64url(text) },
  })),
});
const amazon = compactMessage(
  gmail("auto-confirm@amazon.com", 'Ordered: "Sample Notebook"', [
    ["text/plain", "Order #\n111-0000001-0000001\n* Sample Notebook\n  10.00 USD\nGrand Total:\n10.83 USD\n"],
    ["text/html", `<html><head><style>${"td{padding:0}".repeat(500)}</style></head><body><p>Grand Total:</p><p>$10.83</p></body></html>`],
  ]),
);
const walmart = compactMessage(
  gmail("Walmart <help@walmart.com>", "Thanks for your delivery order", [
    [
      "text/html",
      '<html><body><p>Order date: Tue, Nov 10, 2026</p><p>Order number:</p><p>#2000000-11111111</p>' +
        '<img src="x.png" alt="quantity 2 item Sample Bananas – Café &amp; Crème">' +
        "<p>Order total</p><p>Includes all fees, taxes and discounts</p><p>&#36;4.20</p></body></html>",
    ],
  ]),
);
assert.ok(amazon.length < 1000, "the CSS is cut before the budget code reads it");
assert.match(Buffer.from(walmart.split("\n\n")[2], "base64").toString("utf8"), /Bananas – Café &amp; Crème/);
const email = [amazon, walmart];
const orders = await ask({ method: "orders", messages: email });
assert.equal(orders.isError, false, orders.text);
assert.match(orders.text, /found 2 orders/);
assert.equal((await call("list_unreviewed", {})).body.lines.length, 1);

console.log("smoke: ok");
