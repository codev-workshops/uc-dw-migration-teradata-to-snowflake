/**********************************************************************
 * OBJECT    : BANKING_DW.VW_BRANCH_PERFORMANCE
 * TYPE      : View - branch performance dashboard
 * FILE      : ddl/views/03_vw_branch_performance.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Monthly branch KPI view for the last 24 months: accounts and customers
 *   serviced, deposits, volume, fees, interest income, cumulative fees,
 *   3-month moving average volume and ranking within region.
 *   Grain: one row per active branch per snapshot month.
 *
 * SOURCE OBJECTS
 *   - FACT_MONTHLY_ACCOUNT_SNAPSHOT
 *   - DIM_BRANCH (on BRANCH_ID, IS_ACTIVE = 1)
 *   - DIM_DATE (on CALENDAR_DATE = SNAPSHOT_DATE)
 *
 * OUTPUT
 *   - BRANCH_ID, BRANCH_NAME, BRANCH_TYPE, REGION, CITY, SNAPSHOT_MONTH_KEY,
 *     MONTH_LABEL, ACCOUNTS_SERVICED, CUSTOMERS_SERVICED, TOTAL_DEPOSITS,
 *     TOTAL_VOLUME, TOTAL_FEES_EARNED, TOTAL_INTEREST_INCOME,
 *     AVG_ACCOUNT_BALANCE, CUMULATIVE_FEES_YTD, MOVING_AVG_VOLUME_3M,
 *     REGION_DEPOSIT_RANK, PCT_OF_REGION_DEPOSITS
 *
 * PARAMETERS
 *   None (view).
 *
 * KEY BUSINESS RULES
 *   - Window: SNAPSHOT_DATE >= ADD_MONTHS(CURRENT_DATE, -24)
 *   - TOTAL_DEPOSITS = SUM(CLOSING_BALANCE), TOTAL_VOLUME = debits + credits
 *   - REGION_DEPOSIT_RANK ranks deposits within REGION and month
 *   - PCT_OF_REGION_DEPOSITS = branch deposits / region deposits * 100
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - REPLACE VIEW -> CREATE OR REPLACE VIEW
 *   - LOCKING ROW FOR ACCESS -> remove, SEL -> SELECT
 *   - CSUM(expr, sort) -> SUM(expr) OVER (PARTITION BY ... ORDER BY
 *     SNAPSHOT_MONTH_KEY ROWS UNBOUNDED PRECEDING)
 *   - MAVG(expr, 3, sort) -> AVG(expr) OVER (PARTITION BY ... ORDER BY
 *     SNAPSHOT_MONTH_KEY ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
 *   - Teradata uses GROUP BY as the reset group for CSUM/MAVG, confirm the
 *     intended partition (likely BRANCH_ID) before converting
 *   - NULLIFZERO -> supported (or NULLIF(x, 0))
 *   - (FORMAT ...) / TRIM(year (FORMAT '9999')) -> TO_CHAR
 *   - ADD_MONTHS, RANK() OVER, nested SUM(SUM()) OVER -> supported
 **********************************************************************/

REPLACE VIEW BANKING_DW.VW_BRANCH_PERFORMANCE AS
LOCKING ROW FOR ACCESS
SEL
    b.BRANCH_ID,
    b.BRANCH_NAME,
    b.BRANCH_TYPE,
    b.REGION,
    b.CITY,
    snap.SNAPSHOT_MONTH_KEY,
    d.MONTH_NAME || ' ' || TRIM(d.CALENDAR_YEAR (FORMAT '9999')) AS MONTH_LABEL,
    COUNT(DISTINCT snap.ACCOUNT_KEY) AS ACCOUNTS_SERVICED,
    COUNT(DISTINCT snap.CUSTOMER_KEY) AS CUSTOMERS_SERVICED,
    SUM(snap.CLOSING_BALANCE) (FORMAT 'ZZZ,ZZZ,ZZZ,ZZ9.99') AS TOTAL_DEPOSITS,
    SUM(snap.TOTAL_DEBITS + snap.TOTAL_CREDITS) AS TOTAL_VOLUME,
    SUM(snap.FEES_CHARGED) AS TOTAL_FEES_EARNED,
    SUM(snap.INTEREST_CHARGED) AS TOTAL_INTEREST_INCOME,
    AVG(snap.CLOSING_BALANCE) AS AVG_ACCOUNT_BALANCE,
    /* Teradata CSUM — cumulative sum */
    CSUM(SUM(snap.FEES_CHARGED), snap.SNAPSHOT_MONTH_KEY) AS CUMULATIVE_FEES_YTD,
    /* Teradata MAVG — moving average (3-month window) */
    MAVG(SUM(snap.TOTAL_DEBITS + snap.TOTAL_CREDITS), 3, snap.SNAPSHOT_MONTH_KEY)
        AS MOVING_AVG_VOLUME_3M,
    /* Rank branches within region */
    RANK() OVER (PARTITION BY b.REGION, snap.SNAPSHOT_MONTH_KEY
                 ORDER BY SUM(snap.CLOSING_BALANCE) DESC) AS REGION_DEPOSIT_RANK,
    SUM(snap.CLOSING_BALANCE) /
        NULLIFZERO(SUM(SUM(snap.CLOSING_BALANCE))
                   OVER (PARTITION BY b.REGION, snap.SNAPSHOT_MONTH_KEY)) * 100
        (FORMAT 'ZZ9.99') AS PCT_OF_REGION_DEPOSITS
FROM BANKING_DW.FACT_MONTHLY_ACCOUNT_SNAPSHOT snap
INNER JOIN BANKING_DW.DIM_BRANCH b
    ON snap.BRANCH_ID = b.BRANCH_ID
INNER JOIN BANKING_DW.DIM_DATE d
    ON snap.SNAPSHOT_DATE = d.CALENDAR_DATE
WHERE b.IS_ACTIVE = 1
  AND snap.SNAPSHOT_DATE >= ADD_MONTHS(CURRENT_DATE, -24)
GROUP BY b.BRANCH_ID, b.BRANCH_NAME, b.BRANCH_TYPE, b.REGION, b.CITY,
         snap.SNAPSHOT_MONTH_KEY, d.MONTH_NAME, d.CALENDAR_YEAR;

COMMENT ON VIEW BANKING_DW.VW_BRANCH_PERFORMANCE IS 'Monthly branch performance with cumulative sums, moving averages, and regional rankings';
