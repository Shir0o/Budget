// Cutting a Gmail message down for the order check (orders.ts). Kept apart
// from anything Worker-only so a plain Node test can import it.

/** Gmail's base64url as one character per byte, the way an mbox is read. */
export function rawToText(raw: string): string {
  return atob(raw.replace(/-/g, "+").replace(/_/g, "/"));
}

/** The part of a Gmail message (`format=full`) that this check reads. */
export interface GmailPart {
  mimeType?: string;
  filename?: string;
  headers?: { name: string; value: string }[];
  body?: { data?: string };
  parts?: GmailPart[];
}

function charsetOf(part: GmailPart): string {
  const type = part.headers?.find((h) => h.name.toLowerCase() === "content-type")?.value ?? "";
  return /charset="?([^";\s]+)/i.exec(type)?.[1] ?? "utf-8";
}

/** The same cut as the budget code's htmlToLines, before entities. */
export function htmlToText(html: string): string {
  return html
    .replace(/<(style|script|head|title)\b[\s\S]*?<\/\1\s*>/gi, "\n")
    .replace(/<!--[\s\S]*?-->/g, "\n")
    .replace(/<img\b[^>]*?\balt\s*=\s*("([^"]*)"|'([^']*)')[^>]*>/gi, (_m, _q, a, b) => `\n${a ?? b ?? ""}\n`)
    .replace(/<[^>]*>/g, "\n");
}

/**
 * Blank lines and runs of spaces go; the budget code ignores them. Only
 * ASCII spaces count, because the text is still bytes: a byte that looks
 * like a no-break space can be half of a UTF-8 letter.
 */
function squeeze(bytes: string): string {
  return bytes
    .replace(/[ \t\f\v\r]+/g, " ")
    .replace(/ ?\n[ \t\f\v\r\n]*/g, "\n")
    .replace(/^[ \n]+|[ \n]+$/g, "");
}

/** Bytes as base64 in MIME's lines. */
function base64Lines(bytes: string): string {
  return btoa(bytes).replace(/.{76}/g, "$&\n");
}

/**
 * A Gmail message cut down to a small MIME message the budget code reads as
 * it reads any email: its From, Subject and Date as sent, its first plain
 * text part, and its first HTML part already reduced to text.
 */
export function compactMessage(message: GmailPart): string {
  // Each part stays a string of bytes (one character a byte) with its
  // charset: tags are ASCII, so they come off without decoding the text.
  let plain: GmailPart | undefined;
  let html: GmailPart | undefined;
  const walk = (part: GmailPart) => {
    if (part.parts?.length) {
      part.parts.forEach(walk);
      return;
    }
    if (part.filename || !part.body?.data) return;
    const type = (part.mimeType ?? "").toLowerCase();
    if (type === "text/plain") plain ??= part;
    else if (type === "text/html") html ??= part;
  };
  walk(message);
  // Headers as UTF-8 bytes, the way they arrive in a raw email; the budget
  // code decodes them back.
  const header = (name: string) =>
    unescape(
      encodeURIComponent(
        (message.headers ?? []).find((h) => h.name.toLowerCase() === name)?.value.replace(/[\r\n]+/g, " ") ?? "",
      ),
    );
  const section = (part: GmailPart, cut: (bytes: string) => string) =>
    `--cut\nContent-Type: ${(part.mimeType ?? "").toLowerCase()}; charset=${charsetOf(part)}\n` +
    `Content-Transfer-Encoding: base64\n\n${base64Lines(squeeze(cut(rawToText(part.body?.data ?? ""))))}\n`;
  return [
    `From: ${header("from")}`,
    `Subject: ${header("subject")}`,
    `Date: ${header("date")}`,
    'Content-Type: multipart/mixed; boundary="cut"',
    "",
    // The HTML keeps its type, so the budget code still decodes its
    // entities, but its tags are gone and its alt texts are lines already.
    plain === undefined ? "" : section(plain, (bytes) => bytes),
    html === undefined ? "" : section(html, htmlToText),
    "--cut--",
  ].join("\n");
}
