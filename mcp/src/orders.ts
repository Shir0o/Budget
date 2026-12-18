// The daily order-email check (issue 4): finds new Amazon, Walmart and
// AliExpress order emails with Gmail's API (read-only) and hands them to the
// budget code, which reads their orders with plain code and leaves them as
// offers in Drive. The app matches them to bank lines; a person applies
// each one. Nothing here uses AI or changes the budget.
//
// Workers Free allows 10 ms of CPU and 50 outbound requests a run. An order
// email is mostly HTML (90 KB is common), so the heavy part, cutting it
// down to its text, runs here in the runtime's own regexes and decoders,
// and the budget code reads only the few KB of text that is left. The run
// reads at most MAX_MESSAGES emails, so it makes at most 2 token refreshes,
// 1 search, MAX_MESSAGES reads and about 9 Drive calls.
import { checkOrders } from "./budget";
import type { Env } from "./env";
import { compactMessage, type GmailPart } from "./compact";
import { driveAccessToken, gmailAccessToken } from "./google";

const SENDERS = ["auto-confirm@amazon.com", "help@walmart.com", "transaction@notice.aliexpress.com"];

/** Emails one run reads, newest first; a day rarely has more than a few. */
export const MAX_MESSAGES = 20;

/** The search: order confirmations only, from the last few days. */
export function orderQuery(days: number): string {
  return `from:(${SENDERS.join(" OR ")}) newer_than:${days}d -subject:(shipped OR delivered OR canceled OR cancelled)`;
}

async function runOrders(env: Env, messages: string[]): Promise<{ text: string }> {
  const result = await checkOrders(env, await driveAccessToken(env), messages);
  if (result.isError) throw new Error(result.text);
  return result;
}

export async function checkOrderEmails(env: Env): Promise<string> {
  if (!env.GMAIL_REFRESH_TOKEN?.trim()) {
    if (!env.GOOGLE_REFRESH_TOKEN?.trim()) {
      return "Gmail isn't set up, so there's nothing to check.";
    }
    // Gmail is off, but the 120-day retention still applies to orders kept in
    // Drive: run the check with no emails so old offers are pruned.
    const result = await runOrders(env, []);
    return `Gmail isn't set up, so no new orders were read. ${result.text}`;
  }
  const days = Math.min(Math.max(Number(env.ORDER_EMAIL_DAYS ?? "3") || 3, 1), 30);
  const gmail = await gmailAccessToken(env);
  const headers = { authorization: `Bearer ${gmail}` };
  const list = await fetch(
    `https://gmail.googleapis.com/gmail/v1/users/me/messages?maxResults=${MAX_MESSAGES}&q=${encodeURIComponent(orderQuery(days))}`,
    { headers },
  );
  if (!list.ok) throw new Error(`Gmail search failed (${list.status}).`);
  const found = (await list.json()) as { messages?: { id: string }[]; nextPageToken?: string };
  const ids = (found.messages ?? []).map((m) => m.id);
  const messages: string[] = [];
  for (const id of ids) {
    const response = await fetch(
      `https://gmail.googleapis.com/gmail/v1/users/me/messages/${encodeURIComponent(id)}?format=full`,
      { headers },
    );
    if (!response.ok) continue;
    const { payload } = (await response.json()) as { payload?: GmailPart };
    if (payload) messages.push(compactMessage(payload));
  }
  const result = await runOrders(env, messages);
  return found.nextPageToken
    ? `${result.text} Gmail had more than ${MAX_MESSAGES}; only the newest were read.`
    : result.text;
}
