# Walkthrough

Notes on why each query is written the way it is. Mostly for my own reference, and for anyone who wants to follow what's going on without reading all 400 lines of SQL.

---

## The one thing that explains most of this

MySQL doesn't read a query top to bottom. It runs the parts in this order:

**FROM** → **WHERE** → **GROUP BY** → **HAVING** → **SELECT** → **ORDER BY**

That's why `WHERE` can't use a name you made up in `SELECT` — when `WHERE` runs, that name doesn't exist yet. And why `HAVING` can filter on `COUNT(*)` but `WHERE` can't. And why `ORDER BY` *can* use those names, since it runs last.

Once that clicks, a lot of SQL rules stop feeling arbitrary.

---

## The tables

```sql
mrr DECIMAL(10,2)
```

Money is always `DECIMAL`, never `FLOAT`. `FLOAT` stores an approximation, so adding up a few thousand of them gives you things like `605882.9999999998`. `DECIMAL(10,2)` is exact to two places.

```sql
ended_on DATE NULL
```

Empty here means "still paying". It isn't missing data — it's a real fact about the customer. That's what empty values are for.

```sql
subscription_id INT      -- not a primary key
```

Because the source data has repeats. If I made it a key the import would fail and I'd never see which rows were duplicated. Better to load everything and find the problem in section 1.

```sql
CREATE INDEX idx_sub_customer ON subscriptions(customer_id);
```

Every query below joins on `customer_id`. Without an index MySQL reads all 4,545 rows every time. You won't feel it at this size, but at ten million rows it's the difference between a second and a minute.

---

## Section 1a — cleaning up after the import

Not really analysis, but it has to happen and it caught me out.

The Workbench import wizard doesn't turn blank CSV cells into proper empty values. It puts empty text in instead. That breaks two different ways:

**In a DATE column** the empty text won't fit, so the wizard skips the whole row. That lost 2,017 subscriptions on this data — every customer still paying — and said nothing about it. The count came back 2,528 instead of 4,545.

**In a VARCHAR column** the empty text fits fine, so it goes in. The 37 customers with no country ended up looking like they had one, and `country IS NULL` returned zero.

Same underlying problem, opposite symptoms. One loses rows loudly enough to notice if you check counts; the other loses nothing and just gives wrong answers.

`NULLIF(TRIM(x), '')` fixes the second. For the first you have to import into an all-text table first and convert on the way across.

The lesson I'd keep: after any CSV import, check the row count and check the NULLs. Both. Neither one on its own would have caught both of these.

---

## Section 1 — the checks

### Finding repeats

```sql
COUNT(*) - COUNT(DISTINCT subscription_id) AS duplicates
```

`COUNT(*)` counts rows, `COUNT(DISTINCT x)` counts different values. Subtract one from the other and you have the repeats.

Worth knowing: `COUNT(*)` counts everything, but `COUNT(some_column)` skips empty values. Mixing those up gives you wrong numbers with no warning.

### Counting empty values

```sql
SUM(country IS NULL) AS missing_country
```

`country IS NULL` gives 1 when true and 0 when false. Adding those up counts them.

This trick shows up all over this file. Anywhere you'd want `COUNT(*) WHERE something`, you can write `SUM(something)` instead and get several different counts in one go.

The longer way is `SUM(CASE WHEN country IS NULL THEN 1 ELSE 0 END)`. Same answer. The short version only works in MySQL — if you move to PostgreSQL or BigQuery you need the `CASE` version.

### Impossible dates

A subscription that ended before it started can't exist. Neither can one that started before the customer signed up. If either turns up something, there's a problem upstream and every "months stayed" number below is junk.

### Finding orphans

```sql
FROM subscriptions s
LEFT JOIN customers c ON c.customer_id = s.customer_id
WHERE c.customer_id IS NULL
```

This is the standard way to find rows on one side of a join with nothing matching on the other.

`LEFT JOIN` keeps every subscription whether or not a customer matches. Where nothing matches, all the customer columns come back empty. So `WHERE c.customer_id IS NULL` gives you exactly the orphans.

Worth checking because everything after this uses a normal `JOIN`, which silently drops anything that doesn't match. If 200 subscriptions had no customer they'd just vanish and nothing would tell you.

---

## Section 3 — why '%Y-%m' and not '%m-%y'

`DATE_FORMAT` gives back **text**, and text sorts letter by letter from the left.

`'%m-%y'` gives `'01-24'` for January 2024 and `'02-23'` for February 2023. Sorting those compares the first character (both `0`), then the second (`1` against `2`), and `1` wins. So January 2024 comes before February 2023 — eleven months out of order.

`'%Y-%m'` gives `'2024-01'` and `'2023-02'`. Year first, so sorting by text and sorting by time are the same thing.

The general rule: any date you're going to sort as text has to go biggest unit to smallest. That's the whole reason the `YYYY-MM-DD` format exists.

---

## Section 4 — the view

### Why a view at all

Customers can have several subscription rows because upgrading closes one and opens another. Getting that down to one row per customer is fiddly and easy to get wrong.

If I copied that logic into eight queries and later changed my mind about something, I'd have to change it eight times. The day I miss one, two queries disagree and I have no idea which one is right. Writing it once means there's only one place it can be wrong.

### Working out who's still here

```sql
MAX(s.ended_on IS NULL) AS is_active
```

Reading it from the inside: `s.ended_on IS NULL` is 1 for an open subscription and 0 for a closed one. `MAX()` across a customer's rows gives 1 if **any** of them is open.

So: still here if any subscription is still running, no matter how many are closed. Someone who upgraded twice has two closed rows and one open one, and they're obviously still a customer.

Using `MIN()` would say the opposite — that anyone who ever closed a subscription has gone. That's exactly the bug this line avoids.

### Working out how long they stayed

```sql
TIMESTAMPDIFF(MONTH, c.signup_date, COALESCE(churn_date, CURDATE()))
```

Three things going on:

`TIMESTAMPDIFF(MONTH, a, b)` gives whole months between two dates. Plain subtraction in MySQL gives you days, not months.

`COALESCE(x, y)` means "use x, unless it's empty, then use y". So: use the leaving date if there is one, otherwise the last date in the data.

Together that gives "signup to leaving" for people who left, and "signup to the end of the data" for people still here.

Without `COALESCE` this breaks. For someone still here the leaving date is empty, and anything minus empty is empty — so every current customer would have no number at all and drop out of every average.

### Why 2024-12-31 and not CURDATE()

I wrote `CURDATE()` here first and it was wrong.

The data stops on 31 December 2024. `CURDATE()` is whatever today happens to be. So an active customer who joined in February 2024 came back with 30 months instead of 10 — it kept counting through a period there's no data for.

Nothing errored. The number was just wrong, and it would get wronger every day the file sat there unused.

It also broke section 5. The guards there are meant to blank out groups that are too new to have a 12-month figure. Measured from a date well after the data ends, every group looks old enough, so they all passed and the December 2024 group showed a 12-month retention number based on nothing.

The fix is to measure everything against the last date in the data. Anything that says "as of now" in an analysis of old data is worth a second look.

### Not counting upgrades as leaving

```sql
MAX(CASE WHEN s.ended_on IS NOT NULL
          AND s.end_reason NOT IN ('Upgraded','Downgraded')
         THEN s.end_reason END)
```

This is the subtlest thing in the file.

An upgrade closes a subscription row. The row has an end date, so on the face of it it looks like someone left. They didn't — they went from paying $199 to paying $749. Counting that as churn would punish a channel for its best customers.

Also worth noting: this `CASE` has no `ELSE`. A `CASE` that matches nothing returns empty by default, and `MAX()` ignores empty values. So you get a real reason if there is one, and nothing otherwise, without writing an `ELSE`.

### Why everything is in the GROUP BY

Every column in the `SELECT` that isn't wrapped in a function has to be in the `GROUP BY`. MySQL 8 enforces this by default.

The reason: if you group by customer and pick out `country` without aggregating, and a customer somehow had two countries, which one should MySQL give you? There's no right answer, so it refuses. Older MySQL used to just pick one quietly, which was worse.

---

## Section 5 — retention by signup month

### Why group by month

Everyone who joined in the same month, tracked together. So the June 2022 group is the 49 people who joined then, and we ask how many were still around 1, 3, 6, 12 months later.

One overall churn number would hide the direction. If retention got better this year, an average across everyone won't show it, because the older worse groups are still in there dragging it down.

### Why 100.0 and not 100

```sql
100.0 * SUM(tenure_months >= 1) / COUNT(*)
```

With `100`, MySQL might do whole-number division and throw away the decimal — 48.7% becomes 48, or a ratio of 0.487 becomes 0. Writing `100.0` forces it to keep the decimals.

Same trap exists in Python 2, Java, C. If a percentage ever comes out as 0 or oddly round, this is the first thing to check.

### Why new groups are left blank

```sql
CASE WHEN MIN(signup_date) <= DATE_SUB(CURDATE(), INTERVAL 12 MONTH)
     THEN ROUND(...) END
```

A group that joined two months ago **can't** have a 12-month number. Nobody has had the chance.

Without this, the query returns `0.0%`, which reads as "every single one left" — completely false. Blank says "we don't know yet", which is the truth.

This one is worth remembering generally. In any retention report the most recent periods are incomplete, and putting them next to complete ones makes it look like everything fell apart. It's one of the most common mistakes in dashboards.

### HAVING vs WHERE

```sql
HAVING COUNT(*) >= 30
```

`WHERE` filters rows before grouping. `HAVING` filters groups after. Since `COUNT(*)` doesn't exist until the grouping is done, this has to be `HAVING`.

Why 30: in a group of 12, one person leaving moves the rate 8 points. That's noise being shown as a trend. 30 is a convention, not a law, but reporting rates on tiny groups misleads people.

---

## Section 7 — checking my own answer

```sql
GROUP BY company_size, acquisition_channel
```

This is here to try and break my own conclusion.

Paid Search looked bad. But Paid Search also brings in mostly small companies, and small companies leave more everywhere. So maybe there's no channel problem — maybe it's a size problem wearing a channel's clothes.

Grouping by both at once splits them apart. If Paid Search is worse than Referral **inside every size group**, then it's really the channel. If the gap disappears once size is fixed, the original finding was nothing.

It held up. But doing the check is the point. Finding a pattern and then trying to knock it down is what makes it analysis rather than just reporting.

---

## Section 8 — share of the total without a second query

```sql
ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)
```

`SUM(COUNT(*)) OVER ()` looks odd. From the inside out:

- `COUNT(*)` — how many in this group
- `SUM(...) OVER ()` — a window function adding that up across **all** groups
- the empty `OVER ()` means the window is everything

So each row gets its own count and the overall total side by side, and dividing gives a percentage.

The alternative is working out the total in a subquery and joining it back, which is more code and reads the table twice.

The general idea: a normal aggregate squashes rows together. A window function calculates across rows while keeping every row. That's the whole difference, and it's probably the most common window function interview question.

---

## Section 11 — protecting a division

```sql
/ NULLIF(SUM(latest_mrr), 0)
```

`NULLIF(x, y)` returns empty if x equals y, otherwise x. So `NULLIF(SUM(...), 0)` turns a zero total into empty. Dividing by empty gives empty — no crash, and an honest blank instead of a made-up number.

It doesn't happen with this data. But if this ran every night and one channel had a month with no revenue, the query would fail and the dashboard would break. Two extra words stop that.

This kind of thing is most of what "production-ready" means. Not clever code. Just code that doesn't fall over on something you didn't think of.

---

## Section 12 — CTE and ranking

### The WITH bit

`WITH name AS (...)` names a temporary result you can then query. Needed here because `worth_per_customer` is calculated, and you can't rank by something in the same `SELECT` that creates it — `RANK()` would have nothing to look at.

So the CTE works it out first, then the outer query ranks it.

A CTE and a subquery do the same job, but a CTE reads top to bottom instead of inside out. With three or four stacked up that stops being a matter of taste.

### RANK vs ROW_NUMBER vs DENSE_RANK

| Function | When two are tied |
|---|---|
| `RANK()` | Both get 1, next one gets 3 |
| `DENSE_RANK()` | Both get 1, next one gets 2 |
| `ROW_NUMBER()` | Picks one at random to be 1, other gets 2 |

`RANK()` here because ties mean something. Referral at $1,423 and Partner at $1,417 are basically level, and `ROW_NUMBER()` would invent an order between two channels I'd treat as the same.

### MAX(...) OVER ()

Same idea as section 8. `MAX(worth_per_customer) OVER ()` is the best channel's number repeated on every row. Divide by it, subtract 100, and each channel becomes a gap from the best.

"$865" on its own doesn't mean anything. "39% below the best channel" does.

---

## Things I'd want to be able to answer

**Why a view instead of repeating the logic?** Because collapsing to one row per customer is subtle, and the definition should live in one place. Copy it eight times and eventually two of them disagree.

**How do you know Paid Search is really worse?** I don't, not completely. I checked the gap survives once you account for company size, which rules out the obvious explanation. But this is looking backwards at old data. Proving it needs a real test.

**Why is the "worth per customer" only based on people who left?** Because someone still here hasn't finished yet. Counting their three months so far as if that's the end makes everyone still around look worse than they are.

**What would you do differently?** Get the cost per customer. Worth without cost is half a decision. I can say a Paid Search customer is worth $865. I can't say whether that's a profit.

**What's the weakest part?** The worth calculation. `average payment × average months` multiplies two averages together, which isn't the same as averaging the two multiplied per person. If the people paying the most aren't the ones staying longest, that assumption is doing real work. Working it out per customer and then averaging would be more accurate. I used the simpler version because it's what everyone in SaaS uses and it's recognisable, but it's an estimate and I'd say so before anyone moved money based on it.
