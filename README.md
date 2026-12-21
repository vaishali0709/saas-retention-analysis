# SaaS retention by acquisition channel

Paid Search brought in 886 customers, the second largest group in the data. By the end of 2024, 602 of them had left. I wanted to see how much of that gap remained when I compared companies of similar sizes.

[MySQL analysis](retention_analysis.sql) · [Customers](data/customers.csv) · [Subscriptions](data/subscriptions.csv)

## Who was still paying on 31 December 2024?

I counted each customer once. A customer who closed one subscription and opened another during an upgrade could still be active. Counting every closed subscription as a lost customer would overstate churn.

| Channel | Customers | Left | Active | Share who left |
|---|---:|---:|---:|---:|
| Paid Search | 886 | 602 | 284 | 67.9% |
| Outbound Sales | 706 | 437 | 269 | 61.9% |
| Organic Search | 1,027 | 516 | 511 | 50.2% |
| Content | 581 | 259 | 322 | 44.6% |
| Partner | 442 | 183 | 259 | 41.4% |
| Referral | 558 | 186 | 372 | 33.3% |
| **Total** | **4,200** | **2,183** | **2,017** | **52.0%** |

Referral brought in 328 fewer customers than Paid Search and still had 88 more active customers at the cutoff. The gap also appeared within each of the five company-size bands. Among companies with 1–10 employees, 79.9% of Paid Search customers had left compared with 42.2% of referrals.

Customers who joined in December had less time to leave than those who joined in January. The table combines those different lengths of follow-up. I wanted a second comparison that gave everyone the same time to churn.

## What changes with a 90-day window?

Section 9 uses whole months of tenure. Its `<= 3` condition can include a customer who stayed almost four months. For an exact 90-day check I limited the comparison to customers with at least 90 days of follow-up available.

```sql
SELECT acquisition_channel,
       COUNT(*) AS eligible,
       SUM(CASE WHEN DATEDIFF(churn_date, signup_date) BETWEEN 0 AND 90
                THEN 1 ELSE 0 END) AS left_by_day_90
FROM customer_lifetime
WHERE signup_date <= DATE_SUB('2024-12-31', INTERVAL 90 DAY)
  AND acquisition_channel IN ('Paid Search', 'Referral')
GROUP BY acquisition_channel;
```

| Channel | Eligible | Left by day 90 | Share |
|---|---:|---:|---:|
| Paid Search | 791 | 298 | 37.7% |
| Referral | 508 | 59 | 11.6% |

I'd look at the first few weeks of onboarding for these two groups. To decide how much to spend on either channel I'd also need acquisition costs and margins.

## What I checked in the source

- The 4,545 subscription rows contain 4,542 distinct subscription IDs. The customer-level view groups rows by customer. Sums over the raw subscriptions can still count repeats.
- The view calls one field `latest_mrr`, but it takes the highest monthly charge on record. A downgrade can make that different from the last charge. I wouldn't use it to report current revenue.
- The estimated value in section 10 multiplies averages and uses tenure among customers who left. A better next step would be to sum actual charges for each customer's first year using equally mature cohorts.

## Run the queries

Use MySQL 8 in a dedicated workspace. Section 0 of [retention_analysis.sql](retention_analysis.sql) recreates tables in `saas_retention` and drops prior copies.

1. Run section 0 and import `data/customers.csv` into `customers`.
2. In section 1a, create `subscriptions_raw` and pause to import `data/subscriptions.csv` into it. The remaining statements convert blank end dates to SQL nulls.
3. Check for 4,200 customers, 4,545 subscriptions, 2,017 blank end dates and 37 missing countries.
4. Run sections 1–12 in order. Section 4 creates the view used in the 90-day query above.
