# Business tagging rules

How this budget's owner tags business lines for Schedule C. These are the owner's own rules, written down so that a person, the app's AI tools or a future feature applies them the same way every time. Examples use kinds of stores and items, never amounts, people or accounts.

## Gifts or Supplies

- **A gift for one named person is Gifts, with that person as the recipient.** The IRS lets only $25 per recipient per year count, and the Business report applies that cap per recipient name, so spell each name the same way every time.
- **Anything for a group, or not bought for anyone in particular, is Supplies.** Stickers and small toys bought in bulk online "for group of kids", and small treats from a dollar store handed out when the owner sees kids ("small treats handed out to kids"), are Supplies.
- **When one order holds both**, split it: the named items become Gifts lines with their recipients, and the rest stays one Supplies line.
- **Disposable plastic forks, spoons, bowls, plates and similar tableware are Supplies**, "for having people over".
- **Photo prints are Supplies**, "memorial photos for host families", even when a note says gift.

## Income

- **The recurring monthly check deposit is Self-employment income** (Schedule C Line 1). The amount stays in the app, not in this repo.

## When records disagree

- **The order's item names win over the owner's note.** If a note says one thing and the store's order data for that charge lists something else, tag and describe the line by the order data.
- **The owner's notes are the standard** everywhere the order data doesn't contradict them.

## Partly personal charges

- **If part of a charge is personal, split it.** Only the business part gets a business tag; the personal part stays Personal with no tag. Notes like "minus 2.25 ice cube tray" mark the personal part.

## Receipts

- The owner keeps the physical receipts. When a split needs an amount the records don't show (who got which share of a gift order), the line keeps a note naming everyone, and the split waits for the receipt.

## Could the app apply these by itself?

Not automatically: [ADR 0003](adr/0003-no-auto-categorization.md) says nothing assigns a category or business status without a person's tap. Within that ADR the app could **pre-fill** these rules as suggestions that still wait for review, for example:

- an item-word match ("fork", "spoon", "bowl", "plate", "cup" in a line's memo or order item names) suggesting Supplies with the "for having people over" note;
- a payee match (photo prints) suggesting Supplies with the "memorial photos for host families" note;
- a recurring-deposit match (same account, same amount, monthly) suggesting Self-employment income;
- a recipient picker that offers names already used this year and warns when a name is close to another one, or when a recipient passes $25.

None of these is built. Each would need its own ticket and an ADR 0003 amendment.
