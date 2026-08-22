# Subscription Retention Analysis

We spend money on six marketing channels. Which ones are actually worth it?

Counting signups doesn't answer that. A channel can bring in plenty of customers who all leave after three months and still look fine in a signup report. What matters is what happens after they join.

4,200 customers, 4,545 subscription records, January 2022 to December 2024. SQL only, MySQL 8.

---

## What I found

**Paid Search brings in the second most customers and the least value.**

| Channel | Customers | Left | Avg months stayed | Worth per customer |
|---|---|---|---|---|
| Partner | 442 | 41.4% | 5.4 | $1,494 |
| Referral | 558 | 33.3% | 5.8 | $1,490 |
| Organic Search | 1,027 | 50.2% | 4.9 | $1,384 |
| Content | 581 | 44.6% | 5.2 | $1,280 |
| Outbound Sales | 706 | 61.9% | 4.7 | $1,252 |
| **Paid Search** | **886** | **67.9%** | **3.6** | **$951** |

A Paid Search customer is worth about 64 paise for every rupee a Partner customer is worth. The monthly payment is almost identical across channels — $246 to $281. The whole gap is how long people stay.

Partner and Referral come out $4 apart, which is nothing. I'd treat them as joint best rather than saying one beats the other.

**Paid Search loses more revenue than it keeps.**

| Channel | Monthly revenue kept | Lost to churn | % lost |
|---|---|---|---|
| Paid Search | $95,066 | **$138,898** | 59.4% |
| Organic Search | $171,339 | $117,534 | 40.7% |
| Outbound Sales | $79,081 | $107,413 | 57.6% |
| Content | $92,778 | $50,391 | 35.2% |
| Referral | $105,178 | $38,164 | 26.6% |
| Partner | $84,641 | $37,017 | 30.4% |

Referral has 558 customers against Paid Search's 886 and still holds more revenue — $105,178 against $95,066. Fewer customers, more money.

**Half of Paid Search customers are gone within 90 days.**

| Channel | Left within 90 days | Left later |
|---|---|---|
| Paid Search | 49.5% | 18.4% |
| Outbound Sales | 38.8% | 23.1% |
| Organic Search | 30.8% | 19.5% |
| Content | 26.2% | 18.4% |
| Partner | 22.4% | 19.0% |
| Referral | 17.6% | 15.8% |

This is the most useful split in the whole analysis. Look at the second column — once customers get past three months, every channel holds them about equally well (15.8% to 23.1%).

So Paid Search doesn't have a product problem. It has a first-90-days problem. Those need completely different fixes: one is targeting and onboarding, the other is the product itself.

**Failed payments are 18% of everyone who left — $81,462 a month.**

| Reason | Customers | Avg months stayed | Monthly revenue lost |
|---|---|---|---|
| Cancelled | 1,047 | 4.8 | $237,603 |
| Went to a competitor | 458 | 4.6 | $102,892 |
| Payment failed | 388 | 4.5 | $81,462 |
| Downgraded to free | 290 | 4.6 | $67,460 |

Payment failure isn't really churn. Nobody in that group decided to leave — a card expired or a payment bounced. It's the cheapest thing on this list to fix and needs no product work, just reminder emails and a prompt to update the card.

Also worth noticing: every reason has almost the same average tenure, 4.5 to 4.8 months. People leave for different reasons but at roughly the same point. That lines up with the 90-day finding.

---

## Is it really the channel?

Paid Search brings in more small companies, and small companies leave more everywhere:

| Company size | Customers | Left | Avg monthly payment |
|---|---|---|---|
| 1-10 | 1,411 | 64.6% | $133 |
| 11-50 | 1,229 | 53.5% | $227 |
| 51-200 | 858 | 43.4% | $357 |
| 201-1000 | 469 | 36.0% | $467 |
| 1000+ | 233 | 31.3% | $541 |

So maybe it isn't the channel at all. I checked by looking at churn by channel *inside* each size band:

| Size | Paid Search | Referral | Gap |
|---|---|---|---|
| 1-10 | 79.9% | 42.2% | 38 points |
| 11-50 | 71.7% | 34.8% | 37 points |
| 51-200 | 60.5% | 26.5% | 34 points |
| 201-1000 | 41.2% | 21.2% | 20 points |
| 1000+ | 51.0% | 19.2% | 32 points |

The gap holds in every band. So it is the channel, not just the kind of company it brings in.

One exception worth being straight about: in the 201-1000 band, Outbound Sales (53.1%) is worse than Paid Search (41.2%). Paid Search is worst or near-worst everywhere, but not literally worst in every single band.

---

## What I'd suggest

**Move money out of Paid Search into Partner and Referral.** Both are worth around 55% more per customer and both are smaller than Paid Search — 442 and 558 against 886. The better channels are also the ones we're doing least with, which usually means there's room.

**Get the cost per customer first though.** I have revenue and how long people stay, but not what we pay to get them. If Paid Search costs a third of what Referral costs, the gap might still work out. I don't think it will, but that's a guess and someone should check before moving a budget.

**Fix the failed payments either way.** $81,462 a month, no product changes needed, nothing to do with the channel decision.

**Whatever happens to the budget, work on the first 90 days.** Once people get past three months they behave the same regardless of where they came from. That's where the leak is.

---

## How to run it

Needs MySQL 8.0 or later.

**1. Build the tables.** Run section 0 of `retention_analysis.sql`.

**2. Import `customers.csv`** into the `customers` table. Right-click the table in Workbench, Table Data Import Wizard, choose "use existing table".

**3. Import `subscriptions.csv` the two-step way.** Section 1a of the SQL walks through it.

This part needs care. Blank cells in a CSV don't arrive as empty values — the wizard puts empty text in. A DATE column won't take empty text, so it skips those rows and says nothing. On this data that quietly loses 2,017 subscriptions, every customer who is still paying, and the table comes in at 2,528 instead of 4,545.

So `subscriptions.csv` goes into a temporary all-text table first, then across with `NULLIF` turning the empty text into proper empty values. Section 1a has the code.

**4. Check before going further:**

```sql
SELECT
    (SELECT COUNT(*) FROM customers)                            AS customers,
    (SELECT COUNT(*) FROM subscriptions)                        AS subscriptions,
    (SELECT COUNT(*) FROM subscriptions WHERE ended_on IS NULL) AS still_paying,
    (SELECT COUNT(*) FROM customers WHERE country IS NULL)      AS missing_country;
```

Should give **4200, 4545, 2017, 37**. If subscriptions came in at 2,528, step 3 didn't happen.

**5. Run sections 1 to 12.**

```
.
├── README.md
├── retention_analysis.sql
├── ANALYSIS_WALKTHROUGH.md
└── data/
    ├── customers.csv
    └── subscriptions.csv
```

---

## About the data

Two tables covering three years. `customers` has one row per customer with their signup date, country, industry, company size and the channel they came through. `subscriptions` has one row per subscription — a customer can have several, because upgrading closes one row and opens another.

Two things in here are worth knowing before running anything: there are three repeated subscription rows, and 37 customers have no country recorded. Section 1 finds both.

---

## Notes on how it's built

**The checks come first.** Repeated rows, missing values, impossible dates, subscriptions with no customer. If any of those are wrong, everything below is wrong.

**One view does the awkward part.** Customers can have several subscription rows because upgrading closes one and opens another. Getting that down to one row per customer is fiddly, and getting it wrong breaks everything after it. So it's written once in a view.

**Upgrades aren't leaving.** A subscription row with an end date looks like someone left, until you notice the reason says "Upgraded". Counting those as churn would have punished the channels doing best.

**Everything is measured up to 2024-12-31, not today.** That's the last date in the data. Using the actual current date would keep counting months for anyone still active, long after the data stopped — which would make people look like they'd stayed years when there's no data to say so.

**Groups that are too new are left blank, not zero.** A group that joined last month can't have a 3-month number. Blank says we don't know yet; 0% would say they all left.

**Groups under 30 people are dropped.** In a group of 12, one person leaving moves the rate 8 points.

---

## What I'd improve

**Month-1 retention jumps around** — 100%, 81%, 100%, 93%. That's not a real pattern. `TIMESTAMPDIFF` counts whole months, so someone who joined on the 4th and left on the 4th of the next month counts as 1, but someone who joined on the 20th and left 30 days later counts as 0. Measuring in days would be steadier.

**Worth per customer multiplies two averages.** `avg payment × avg months` isn't the same as working it out per person and then averaging. If the people paying most aren't the ones staying longest, that assumption matters. I used the simple version because it's the standard SaaS one, but it's an estimate.

**Only churned customers count towards average months.** Someone still here hasn't finished. Counting their time so far as if that's the end understates everyone still around.

---

## Tech

MySQL 8.0 — CTEs, window functions (`RANK`, `SUM OVER`, `MAX OVER`), views, `TIMESTAMPDIFF`, `DATE_FORMAT`, `NULLIF`, `FIELD`, indexes.
