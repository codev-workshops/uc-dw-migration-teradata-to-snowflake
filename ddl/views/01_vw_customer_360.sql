/**********************************************************************
 * OBJECT    : BANKING_DW.VW_CUSTOMER_360
 * TYPE      : View - customer 360
 * FILE      : ddl/views/01_vw_customer_360.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Single-row-per-customer profile for relationship managers and analytics:
 *   demographics, segment, risk, KYC, tenure, account counts, total balance
 *   and last-90-day transaction activity.
 *   Grain: one row per current, active customer.
 *
 * SOURCE OBJECTS
 *   - DIM_CUSTOMER (current, active rows)
 *   - DIM_ACCOUNT (current rows, joined on CUSTOMER_ID)
 *   - FACT_MONTHLY_ACCOUNT_SNAPSHOT (latest CLOSING_BALANCE per account)
 *   - FACT_TRANSACTION (last 90 days, joined on CUSTOMER_KEY)
 *
 * OUTPUT
 *   - CUSTOMER_ID, FULL_NAME, CUSTOMER_SEGMENT, RISK_SCORE, CREDIT_RATING,
 *     KYC_STATUS, ONBOARDING_DATE, TENURE_YEARS, TOTAL_ACCOUNTS,
 *     ACTIVE_ACCOUNTS, TOTAL_BALANCE, TXN_COUNT_LAST_90_DAYS,
 *     TXN_AMOUNT_LAST_90_DAYS, LAST_TXN_DATE, PRIMARY_CHANNEL, CITY,
 *     COUNTRY_CODE
 *
 * PARAMETERS
 *   None (view).
 *
 * KEY BUSINESS RULES
 *   - Customer filter: CURRENT_FLAG = 'Y' and IS_ACTIVE = 1
 *   - TENURE_YEARS = (CURRENT_DATE - ONBOARDING_DATE) / 365.25
 *   - ACTIVE_ACCOUNTS counts ACCOUNT_STATUS = 'ACTIVE'
 *   - TOTAL_BALANCE = sum of each current account's latest snapshot
 *     CLOSING_BALANCE
 *   - 90-day activity uses ABS(TRANSACTION_AMOUNT)
 *   - PRIMARY_CHANNEL is simplified to MAX(CHANNEL), not the true mode
 *   - Missing aggregates are reported as 0 (ZEROIFNULL)
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - REPLACE VIEW -> CREATE OR REPLACE VIEW
 *   - LOCKING ROW FOR ACCESS -> remove (MVCC reads never block)
 *   - SEL -> SELECT
 *   - ZEROIFNULL -> supported (or COALESCE(x, 0))
 *   - (FORMAT 'ZZZ,ZZZ,ZZ9.99') -> remove or TO_CHAR(x, '999,999,990.00')
 *   - QUALIFY inside a correlated scalar subquery -> rewrite as a CTE that
 *     picks the latest snapshot per ACCOUNT_KEY, then join
 *   - DATE - DATE / DATE - 90 -> DATEDIFF('day', ...) / DATEADD('day', -90, ...)
 **********************************************************************/

REPLACE VIEW BANKING_DW.VW_CUSTOMER_360 AS
LOCKING ROW FOR ACCESS
SEL
    c.CUSTOMER_ID,
    c.FIRST_NAME || ' ' || c.LAST_NAME AS FULL_NAME,
    c.CUSTOMER_SEGMENT,
    c.RISK_SCORE,
    c.CREDIT_RATING,
    c.KYC_STATUS,
    c.ONBOARDING_DATE,
    CAST((CURRENT_DATE - c.ONBOARDING_DATE) / 365.25 AS DECIMAL(5,1)) AS TENURE_YEARS,
    ZEROIFNULL(acct_summary.TOTAL_ACCOUNTS) AS TOTAL_ACCOUNTS,
    ZEROIFNULL(acct_summary.ACTIVE_ACCOUNTS) AS ACTIVE_ACCOUNTS,
    ZEROIFNULL(acct_summary.TOTAL_BALANCE) (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS TOTAL_BALANCE,
    ZEROIFNULL(txn_summary.TXN_COUNT_90D) AS TXN_COUNT_LAST_90_DAYS,
    ZEROIFNULL(txn_summary.TXN_AMOUNT_90D) (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS TXN_AMOUNT_LAST_90_DAYS,
    txn_summary.LAST_TXN_DATE,
    txn_summary.PRIMARY_CHANNEL,
    c.CITY,
    c.COUNTRY_CODE
FROM BANKING_DW.DIM_CUSTOMER c
LEFT JOIN (
    SEL
        CUSTOMER_ID,
        COUNT(*) AS TOTAL_ACCOUNTS,
        SUM(CASE WHEN ACCOUNT_STATUS = 'ACTIVE' THEN 1 ELSE 0 END) AS ACTIVE_ACCOUNTS,
        SUM(CASE WHEN CURRENT_FLAG = 'Y' THEN
            (SEL CLOSING_BALANCE
             FROM BANKING_DW.FACT_MONTHLY_ACCOUNT_SNAPSHOT snap
             WHERE snap.ACCOUNT_KEY = a.ACCOUNT_KEY
             QUALIFY ROW_NUMBER() OVER (PARTITION BY snap.ACCOUNT_KEY
                                        ORDER BY snap.SNAPSHOT_DATE DESC) = 1)
            ELSE 0 END) AS TOTAL_BALANCE
    FROM BANKING_DW.DIM_ACCOUNT a
    WHERE a.CURRENT_FLAG = 'Y'
    GROUP BY 1
) acct_summary
    ON c.CUSTOMER_ID = acct_summary.CUSTOMER_ID
LEFT JOIN (
    SEL
        ft.CUSTOMER_KEY,
        COUNT(*) AS TXN_COUNT_90D,
        SUM(ABS(ft.TRANSACTION_AMOUNT)) AS TXN_AMOUNT_90D,
        MAX(ft.TRANSACTION_DATE) AS LAST_TXN_DATE,
        MAX(ft.CHANNEL) AS PRIMARY_CHANNEL  -- simplified; real logic would use mode
    FROM BANKING_DW.FACT_TRANSACTION ft
    WHERE ft.TRANSACTION_DATE >= CURRENT_DATE - 90
    GROUP BY 1
) txn_summary
    ON c.CUSTOMER_KEY = txn_summary.CUSTOMER_KEY
WHERE c.CURRENT_FLAG = 'Y'
  AND c.IS_ACTIVE = 1;

COMMENT ON VIEW BANKING_DW.VW_CUSTOMER_360 IS 'Customer 360 view combining demographics, accounts, and recent transaction activity';
