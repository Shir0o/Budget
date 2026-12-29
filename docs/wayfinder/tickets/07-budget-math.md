# Budget math: rollover, overspending, credit cards

- **Status:** closed
- **Type:** `wayfinder:grilling` (user delegated the decision)
- **Map:** [Budget business logic](../map.md)

## Question

What are the exact formulas for category balances, Ready to Assign, overspending, and Card Payment Categories, shown as worked examples?

## Resolution

### Definitions (all integer cents; months are calendar months)

- **Activity(c, m):** the sum of transaction lines in category c dated in month m, including pending ones.
- **Available(c, m) = Carry(c, m) + Assigned(c, m) + Activity(c, m)**
- **Carry(c, m):**
  - If Available(c, m−1) ≥ 0: Carry = Available(c, m−1). Money rolls over forever.
  - If Available(c, m−1) < 0: Carry = 0. The negative amount is handled as overspending (below).
  - (A signed carry, where a negative Available rolled over in the category, shipped briefly in 1.17.0 and was reverted: a budget imported from Actual Budget had already reset each overspent month to 0, so signed carry brought years of old overspending back into the categories.)
- **Cash overspending(c, m):** the part of a negative Available caused by spending from budget (non-card) accounts. It is **subtracted from Ready to Assign in month m+1**.
- **Credit overspending(c, m):** the part of a negative Available caused by card spending that was not funded. It is **not** subtracted from Ready to Assign. It stays as unfunded card debt (the card's balance is larger than its Card Payment Category).
- **Ready to Assign(m) (a single global number):** all income lines (lines categorized to Ready to Assign, in budget accounts) dated in or before month m + cash advances dated in or before m − all Assignments in every month, including future months − all cash overspending from months already closed − uncategorized outflows dated in or before m (ticket 09). It can go negative; the UI then shows "over-assigned" and automation stops assigning. Assigning by hand in the app doesn't take it negative: past what it holds, the assign sheet asks which Category gives the rest and moves it from there. The math itself doesn't refuse, so spending, sync and the MCP `assign` tool can still leave it negative.
- **Future months:** you may assign ahead. Future assignments reduce Ready to Assign immediately.
- **Transactions that count:** every entered transaction counts on its date, including pending ones. Scheduled (not yet happened) transactions never count; they only drive targets and forecasts.

### Accounts

- **Budget accounts** (checking, savings, cash, credit card) affect the budget.
- **Tracking accounts** (401k, mortgage) count toward net worth only.
- A transfer between two budget accounts has no category.
- A **cash advance** (a transfer from a card to a non-card budget account) works as in YNAB: the cash adds to Ready to Assign, the card's Card Payment Category does not change, and the new debt shows as unfunded until you assign to the Card Payment Category.
- A transfer from a budget account to a tracking account needs a category, because money leaves the budget. The reverse direction needs Ready to Assign or a category.

### Card Payment Category

One per credit card account, created automatically. When a card transaction line in category c is spent with Available(c) ≥ that amount, the same amount moves from c into the card's Card Payment Category. Spending beyond Available(c) is credit overspending for now. Funding is settled at the end of the month: if money came into c later in the month (a reimbursement, a refund), the card spending it now covers moves into the Card Payment Category too, and only what is still overspent stays credit overspending. Inflows and refunds on the card move back by their full amount, even below zero: a Card Payment Category that ends the month negative is cash overspending. A payment from a budget account spends the Card Payment Category by its full amount, even below zero: the part beyond what the category held paid unfunded debt with cash, so it is cash overspending and comes out of the next month's Ready to Assign.

Every card behavior (the ledger's payment lookup, cardPaymentCategory, unfundedDebt, cash advances) is judged by the account's **current** type. Changing an account's type with SetAccountType recomputes history against the new type at once: a checking account corrected to creditCard starts behaving as a card (and gets its Card Payment Category, or reuses the dormant one from an earlier card period), and a card corrected back to checking stops. A Card Payment Category is never deleted or detached by a type change; it stays dormant until the account is a card again.

### Worked examples

1. **Rollover.** Groceries: October Available $40. November Assigned $300, Activity −$280. November Available = 40 + 300 − 280 = **$60**, and it carries into December.
2. **Cash overspending.** Dining: November Available $20, debit spend $50, so Available = **−$30**. December: Dining Carry = 0, and Ready to Assign drops by **$30** on Dec 1.
3. **Card spending, fully funded.** Groceries Available $100. Spend $60 on Visa. Groceries becomes $40, and Visa Payment goes **+$60**. Paying $60 from checking to Visa is a transfer that brings Visa Payment to **$0**.
4. **Credit overspending.** Groceries Available $100. Spend $150 on Visa. Visa Payment +$100, and Groceries = **−$50** (credit overspending). Next month Groceries Carry = 0, Ready to Assign is unchanged, and Visa shows **$50 of unfunded debt** until you assign $50 to Visa Payment.
5. **Card refund.** A $20 Groceries refund on Visa: Groceries +$20 and Visa Payment −$20, even when Visa Payment held less than $20. If it ends the month below zero, that part is cash overspending and comes out of the next month's Ready to Assign, because the $20 back in Groceries is credit on the card, not cash.
6. **Existing card debt** (at account creation or import): Visa Payment starts at $0, and the whole balance shows as unfunded debt.
7. **Split.** A $120 Target purchase split into $80 Groceries and $40 Household applies each line's rules on its own (card moves happen per line).
8. **Archiving a category that has a balance:** you must first move its Available to another category or back to Ready to Assign. Archiving with a non-zero balance is blocked.
9. **Income.** A $3,000 paycheck categorized to Ready to Assign: Ready to Assign +$3,000. Income can never be categorized directly into a spending category; refunds can.
10. **Account type correction.** Savings was really a credit card: SetAccountType(savings → creditCard) creates its Card Payment Category in one group, and last month's $150 card spend from it re-appears as $100 funded in the payment category plus $50 of credit overspending. Changing it back leaves the payment category dormant and the spend is cash overspending again.
11. **Paying unfunded debt.** Visa owes $50 and Visa Payment holds $30. Paying $50 from checking leaves Visa Payment at **−$20** (cash overspending). Next month Visa Payment carries 0 and Ready to Assign drops by **$20**, so the cash that left checking is accounted for.
12. **Money back later in the month.** Groceries holds $0. Spend $30 on Visa on the 5th (Groceries −$30 for now), then a $50 reimbursement lands in Groceries on the 10th. At the end of the month Groceries is **$20**, nothing is overspent, and Visa Payment is **+$30**, so the card debt is funded.
