-- ===========================================================================
--  SUBSCRIPTION RETENTION ANALYSIS
--  MySQL 8.0
--
--  We pay for customers through six marketing channels. Nobody knows which
--  ones are worth the money.
--
--  Signup counts don't answer it. A channel can bring in lots of people who
--  all leave after three months and still look good in a signup report.
--
--  Data: 4,200 customers, 4,545 subscriptions, Jan 2022 to Dec 2024.
--
--  Sections:
--     0   Build the tables
--     1a  Loading the CSVs                 <- read this before importing
--     1   Check the data is sound
--     2   How big is the business?
--     3   Are signups growing?
--     4   Build one row per customer
--     5   Do people stay? (retention by signup month)
--     6   Which channel loses the most customers?
--     7   Is it the channel, or the size of company it brings?
--     8   Why do people leave?
--     9   Do they leave early or late?
--     10  What is a customer worth?
--     11  How much revenue walks out?
--     12  Everything in one table
--
--  Longer explanations of the techniques are in ANALYSIS_WALKTHROUGH.md.
-- ===========================================================================

CREATE DATABASE IF NOT EXISTS saas_retention;
USE saas_retention;


-- ===========================================================================
-- SECTION 0 - Build the tables
--
-- A customer signs up once but can have several subscription rows, because
-- an upgrade closes the old row and opens a new one. So a customer is not
-- one row. Anything per customer needs a GROUP BY.
-- ===========================================================================

DROP TABLE IF EXISTS subscriptions;
DROP TABLE IF EXISTS customers;

CREATE TABLE customers (
    customer_id         INT PRIMARY KEY,
    signup_date         DATE NOT NULL,
    country             VARCHAR(50),
    industry            VARCHAR(50),
    company_size        VARCHAR(20),
    acquisition_channel VARCHAR(50)
);

CREATE TABLE subscriptions (
    subscription_id INT,
    customer_id     INT NOT NULL,
    plan            VARCHAR(20),
    mrr             DECIMAL(10,2),   -- money, so DECIMAL not FLOAT
    started_on      DATE NOT NULL,
    ended_on        DATE NULL,       -- empty = still paying
    end_reason      VARCHAR(50) NULL
);

CREATE INDEX idx_sub_customer ON subscriptions(customer_id);
CREATE INDEX idx_sub_dates    ON subscriptions(started_on, ended_on);

-- STOP. Don't import anything yet - go to section 1a first.
-- Importing subscriptions.csv straight into this table loses 2,017 rows.


-- ===========================================================================
-- SECTION 1a - Loading the CSVs
--
-- Don't run this section in one go. It has two stops in it where you have to
-- go and import a file by hand before the next bit will work.
--
-- Why it's fiddly: blank cells in a CSV don't arrive as empty values. The
-- import wizard puts empty text in instead.
--
--   A DATE column won't take empty text, so the wizard skips that row and
--   says nothing. subscriptions.csv has 2,017 blank end dates - every
--   customer still paying - so the table comes in at 2,528 instead of 4,545.
--
--   A VARCHAR column takes it happily, so blanks look like real values and
--   any count of missing data comes back as zero.
--
-- customers.csv has no blank dates, so that one imports normally.
-- subscriptions.csv needs to go through a text-only table first.
-- ===========================================================================


-- ---------------------------------------------------------------------------
-- STEP 1  >>> IMPORT customers.csv INTO THE customers TABLE NOW <<<
--
-- Right-click customers in the left panel, Table Data Import Wizard, choose
-- "use existing table". Then run this. Expect 4200.
-- ---------------------------------------------------------------------------

SELECT COUNT(*) AS customers_loaded FROM customers;


-- ---------------------------------------------------------------------------
-- STEP 2  Build a text-only holding table for the subscriptions file.
--
-- Every column is VARCHAR, so nothing can be rejected on the way in.
-- ---------------------------------------------------------------------------

DROP TABLE IF EXISTS subscriptions_raw;

CREATE TABLE subscriptions_raw (
    subscription_id VARCHAR(50),
    customer_id     VARCHAR(50),
    plan            VARCHAR(50),
    mrr             VARCHAR(50),
    started_on      VARCHAR(50),
    ended_on        VARCHAR(50),
    end_reason      VARCHAR(50)
);


-- ---------------------------------------------------------------------------
-- STEP 3  >>> IMPORT subscriptions.csv INTO subscriptions_raw NOW <<<
--
-- Into subscriptions_raw, NOT subscriptions. Then run this. Expect 4545.
-- If it says less, the wizard used the wrong table - do it again.
-- ---------------------------------------------------------------------------

SELECT COUNT(*) AS rows_in_holding_table FROM subscriptions_raw;


-- ---------------------------------------------------------------------------
-- STEP 4  Move it across, turning empty text into proper empty values.
--
-- Only run this once 4545 has come back above.
-- ---------------------------------------------------------------------------

INSERT INTO subscriptions
    (subscription_id, customer_id, plan, mrr, started_on, ended_on, end_reason)
SELECT
    subscription_id,
    customer_id,
    plan,
    mrr,
    started_on,
    NULLIF(TRIM(ended_on),   ''),   -- '' becomes empty, real dates pass through
    NULLIF(TRIM(end_reason), '')
FROM subscriptions_raw;


-- ---------------------------------------------------------------------------
-- STEP 5  Same fix for the text columns in customers.
--
-- Safe update mode blocks an UPDATE that isn't keyed, so switch it off and
-- back on around these.
-- ---------------------------------------------------------------------------

SET SQL_SAFE_UPDATES = 0;

UPDATE customers SET country  = NULL WHERE TRIM(country)  = '';
UPDATE customers SET industry = NULL WHERE TRIM(industry) = '';

SET SQL_SAFE_UPDATES = 1;


-- ---------------------------------------------------------------------------
-- STEP 6  Drop the holding table and check everything landed.
--
-- Expect 4200, 4545, 2017, 37.
-- ---------------------------------------------------------------------------

DROP TABLE subscriptions_raw;

SELECT
    (SELECT COUNT(*) FROM customers)                            AS customers,
    (SELECT COUNT(*) FROM subscriptions)                        AS subscriptions,
    (SELECT COUNT(*) FROM subscriptions WHERE ended_on IS NULL) AS still_paying,
    (SELECT COUNT(*) FROM customers WHERE country IS NULL)      AS missing_country;


-- ===========================================================================
-- SECTION 1 - Is the data sound?
--
-- If anything here comes back wrong, every number below it is wrong too.
-- ===========================================================================

-- Q: Are there repeated subscription rows?           Expect 3.
SELECT
    COUNT(*)                                   AS total_rows,
    COUNT(DISTINCT subscription_id)            AS unique_ids,
    COUNT(*) - COUNT(DISTINCT subscription_id) AS duplicates
FROM subscriptions;


-- Q: What's missing?                                 Expect 37 countries.
SELECT
    SUM(country IS NULL)             AS missing_country,
    SUM(industry IS NULL)            AS missing_industry,
    SUM(acquisition_channel IS NULL) AS missing_channel
FROM customers;


-- Q: Any dates that can't be real?                   Expect 0 and 0.
SELECT
    SUM(s.ended_on   < s.started_on)  AS ended_before_it_started,
    SUM(s.started_on < c.signup_date) AS started_before_signup
FROM subscriptions s
JOIN customers c ON c.customer_id = s.customer_id;


-- Q: Any subscriptions with no matching customer?    Expect 0.
-- A normal JOIN would drop these without saying anything, so check first.
SELECT COUNT(*) AS orphans
FROM subscriptions s
LEFT JOIN customers c ON c.customer_id = s.customer_id
WHERE c.customer_id IS NULL;


-- ===========================================================================
-- SECTION 2 - How big is the business?
--
-- Baseline numbers, so everything later has something to be read against.
-- ===========================================================================

SELECT
    COUNT(DISTINCT c.customer_id)                                       AS total_customers,
    COUNT(DISTINCT CASE WHEN s.ended_on IS NULL THEN c.customer_id END) AS still_paying,
    SUM(CASE WHEN s.ended_on IS NULL THEN s.mrr ELSE 0 END)             AS monthly_revenue,
    ROUND(SUM(CASE WHEN s.ended_on IS NULL THEN s.mrr ELSE 0 END)*12,0) AS yearly_revenue,
    ROUND(AVG(CASE WHEN s.ended_on IS NULL THEN s.mrr END), 2)          AS avg_per_customer
FROM customers c
JOIN subscriptions s ON s.customer_id = c.customer_id;


-- ===========================================================================
-- SECTION 3 - Are signups growing?
--
-- This is the report the business already looks at. The whole point of what
-- follows is that this chart and the retention chart disagree.
-- ===========================================================================

SELECT
    DATE_FORMAT(signup_date, '%Y-%m') AS signup_month,   -- year first, so it sorts right
    COUNT(*)                          AS new_customers
FROM customers
GROUP BY signup_month
ORDER BY signup_month;


-- ===========================================================================
-- SECTION 4 - Build one row per customer
--
-- Squashes the subscription rows into one line per customer: when they
-- joined, when they left, whether they're still here.
--
-- Upgrades are the tricky bit. Someone who upgraded twice and is still
-- paying has two closed rows and one open one. Rule: if any row is open,
-- the customer is still here.
-- ===========================================================================

DROP VIEW IF EXISTS customer_lifetime;

CREATE VIEW customer_lifetime AS
SELECT
    c.customer_id,
    c.signup_date,
    c.country,
    c.industry,
    c.company_size,
    c.acquisition_channel,
    DATE_FORMAT(c.signup_date, '%Y-%m')  AS cohort_month,
    MIN(s.started_on)                    AS first_started,
    MAX(s.mrr)                           AS latest_mrr,

    MAX(s.ended_on IS NULL)              AS is_active,     -- 1 if any row still open

    CASE WHEN MAX(s.ended_on IS NULL) = 1 THEN NULL
         ELSE MAX(s.ended_on) END        AS churn_date,

    -- Months from joining to leaving. Still here? Months up to 2024-12-31.
    -- Not CURDATE() - the data stops in Dec 2024, so today's date would keep
    -- adding months for a period we know nothing about.
    TIMESTAMPDIFF(
        MONTH,
        c.signup_date,
        COALESCE(
            CASE WHEN MAX(s.ended_on IS NULL) = 1 THEN NULL ELSE MAX(s.ended_on) END,
            '2024-12-31'
        )
    )                                    AS tenure_months,

    -- Upgrades also close a row, so they look like leaving. They aren't.
    MAX(CASE WHEN s.ended_on IS NOT NULL
              AND s.end_reason NOT IN ('Upgraded','Downgraded')
             THEN s.end_reason END)      AS churn_reason
FROM customers c
JOIN subscriptions s ON s.customer_id = c.customer_id
GROUP BY c.customer_id, c.signup_date, c.country, c.industry,
         c.company_size, c.acquisition_channel;


SELECT * FROM customer_lifetime LIMIT 10;


-- ===========================================================================
-- SECTION 5 - Do people stay?
--
-- Q: Of everyone who joined in a given month, how many were still here
--    1, 3, 6 and 12 months later?
--
-- Grouping by join month matters. One overall churn number hides whether
-- things are getting better or worse - the older, worse groups drag it down.
--
-- Recent groups are left blank. Someone who joined last month hasn't had a
-- month yet. Showing 0% would say they all left, which isn't true.
-- ===========================================================================

SELECT
    cohort_month,
    COUNT(*) AS joined,

    CASE WHEN MIN(signup_date) <= DATE_SUB('2024-12-31', INTERVAL 1 MONTH)
         THEN ROUND(100.0 * SUM(tenure_months >= 1) / COUNT(*), 1) END  AS still_here_1_month,

    CASE WHEN MIN(signup_date) <= DATE_SUB('2024-12-31', INTERVAL 3 MONTH)
         THEN ROUND(100.0 * SUM(tenure_months >= 3) / COUNT(*), 1) END  AS still_here_3_months,

    CASE WHEN MIN(signup_date) <= DATE_SUB('2024-12-31', INTERVAL 6 MONTH)
         THEN ROUND(100.0 * SUM(tenure_months >= 6) / COUNT(*), 1) END  AS still_here_6_months,

    CASE WHEN MIN(signup_date) <= DATE_SUB('2024-12-31', INTERVAL 12 MONTH)
         THEN ROUND(100.0 * SUM(tenure_months >= 12) / COUNT(*), 1) END AS still_here_12_months
FROM customer_lifetime
GROUP BY cohort_month
HAVING COUNT(*) >= 30       -- small groups swing too much to mean anything
ORDER BY cohort_month;


-- ===========================================================================
-- SECTION 6 - Which channel loses the most customers?
--
-- The question the whole analysis is for.
-- ===========================================================================

SELECT
    acquisition_channel,
    COUNT(*)                                                      AS customers,
    SUM(is_active)                                                AS still_here,
    SUM(is_active = 0)                                            AS left_us,
    ROUND(100.0 * SUM(is_active = 0) / COUNT(*), 1)               AS churn_rate_pct,
    ROUND(AVG(CASE WHEN is_active = 0 THEN tenure_months END), 1) AS avg_months_stayed,
    ROUND(AVG(latest_mrr), 0)                                     AS avg_monthly_payment
FROM customer_lifetime
GROUP BY acquisition_channel
ORDER BY churn_rate_pct DESC;


-- ===========================================================================
-- SECTION 7 - Is it the channel, or the size of company it brings?
--
-- Small companies leave more everywhere. If a channel mostly brings small
-- companies, the channel might not be the problem at all. Worth checking
-- before trusting section 6.
-- ===========================================================================

-- Q: Do small companies leave more?
SELECT
    company_size,
    COUNT(*)                                        AS customers,
    ROUND(100.0 * SUM(is_active = 0) / COUNT(*), 1) AS churn_rate_pct,
    ROUND(AVG(latest_mrr), 0)                       AS avg_monthly_payment
FROM customer_lifetime
GROUP BY company_size
ORDER BY FIELD(company_size, '1-10','11-50','51-200','201-1000','1000+');
-- FIELD() sorts by my list. Otherwise '1000+' lands before '11-50'.


-- Q: Is a bad channel still bad inside every size group?
-- If yes, it really is the channel.
SELECT
    company_size,
    acquisition_channel,
    COUNT(*)                                        AS customers,
    ROUND(100.0 * SUM(is_active = 0) / COUNT(*), 1) AS churn_rate_pct
FROM customer_lifetime
GROUP BY company_size, acquisition_channel
HAVING COUNT(*) >= 25
ORDER BY FIELD(company_size, '1-10','11-50','51-200','201-1000','1000+'),
         churn_rate_pct DESC;


-- ===========================================================================
-- SECTION 8 - Why do people leave?
--
-- Worth splitting, because these go to different teams. A dead card is a
-- billing job. Losing someone to a rival is a product job.
-- ===========================================================================

SELECT
    churn_reason,
    COUNT(*)                                           AS customers,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_all_churn,
    ROUND(AVG(tenure_months), 1)                       AS avg_months_stayed,
    ROUND(SUM(latest_mrr), 0)                          AS monthly_revenue_lost
FROM customer_lifetime
WHERE is_active = 0 AND churn_reason IS NOT NULL
GROUP BY churn_reason
ORDER BY customers DESC;
-- SUM(COUNT(*)) OVER () is the grand total on every row, so each reason can
-- be shown as a share without a second query.


-- ===========================================================================
-- SECTION 9 - Do they leave early or late?
--
-- Leaving in month 2 and leaving in month 18 are different problems.
-- Early usually means wrong fit or bad setup. Late means the product stopped
-- being worth paying for. Different teams, different fixes.
-- ===========================================================================

SELECT
    acquisition_channel,
    COUNT(*)                                                               AS customers,
    SUM(is_active = 0 AND tenure_months <= 3)                              AS left_within_90_days,
    ROUND(100.0 * SUM(is_active = 0 AND tenure_months <= 3) / COUNT(*), 1) AS early_leaving_pct,
    ROUND(100.0 * SUM(is_active = 0 AND tenure_months >  3) / COUNT(*), 1) AS later_leaving_pct
FROM customer_lifetime
GROUP BY acquisition_channel
ORDER BY early_leaving_pct DESC;


-- ===========================================================================
-- SECTION 10 - What is a customer worth?
--
-- Roughly: monthly payment times months stayed.
--
-- This is the number that belongs next to what we spend to get them. Only
-- customers who have already left count towards the months - someone still
-- here hasn't finished yet.
-- ===========================================================================

SELECT
    acquisition_channel,
    COUNT(*)                                                      AS customers,
    ROUND(AVG(latest_mrr), 0)                                     AS avg_monthly_payment,
    ROUND(AVG(CASE WHEN is_active = 0 THEN tenure_months END), 1) AS avg_months_stayed,
    ROUND(AVG(latest_mrr) *
          AVG(CASE WHEN is_active = 0 THEN tenure_months END), 0) AS worth_per_customer
FROM customer_lifetime
GROUP BY acquisition_channel
ORDER BY worth_per_customer DESC;


-- ===========================================================================
-- SECTION 11 - How much revenue walks out?
--
-- Churn rate counts people. Finance counts money, and the two don't rank the
-- same way.
-- ===========================================================================

SELECT
    acquisition_channel,
    ROUND(SUM(CASE WHEN is_active = 1 THEN latest_mrr ELSE 0 END), 0) AS revenue_kept,
    ROUND(SUM(CASE WHEN is_active = 0 THEN latest_mrr ELSE 0 END), 0) AS revenue_lost,
    ROUND(100.0 * SUM(CASE WHEN is_active = 0 THEN latest_mrr ELSE 0 END)
                / NULLIF(SUM(latest_mrr), 0), 1)                      AS pct_lost
FROM customer_lifetime
GROUP BY acquisition_channel
ORDER BY revenue_lost DESC;
-- NULLIF guards the division. A zero total would otherwise be a divide-by-zero.


-- ===========================================================================
-- SECTION 12 - Everything in one table
--
-- One row per channel with all the numbers needed to make the call.
-- This is the output that goes in the write-up.
-- ===========================================================================

WITH channel_stats AS (
    SELECT
        acquisition_channel,
        COUNT(*)                                                      AS customers,
        ROUND(100.0 * SUM(is_active = 0) / COUNT(*), 1)               AS churn_rate,
        ROUND(AVG(CASE WHEN is_active = 0 THEN tenure_months END), 1) AS avg_months,
        ROUND(AVG(latest_mrr), 0)                                     AS avg_payment,
        ROUND(AVG(latest_mrr) *
              AVG(CASE WHEN is_active = 0 THEN tenure_months END), 0) AS worth_per_customer
    FROM customer_lifetime
    GROUP BY acquisition_channel
)
SELECT
    acquisition_channel,
    customers,
    churn_rate,
    avg_months,
    avg_payment,
    worth_per_customer,
    RANK() OVER (ORDER BY worth_per_customer DESC) AS rank_position,
    ROUND(100.0 * worth_per_customer
        / MAX(worth_per_customer) OVER () - 100, 0) AS pct_below_best
FROM channel_stats
ORDER BY worth_per_customer DESC;
-- MAX(...) OVER () is the best channel's number on every row, so each one can
-- be shown as a gap from the best. "$951" alone means nothing.
