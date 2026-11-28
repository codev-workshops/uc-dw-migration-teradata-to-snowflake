/**********************************************************************
 * OBJECT    : BANKING_DW.DAILY_BALANCE_CHECK
 * TYPE      : Macro - daily balance reconciliation
 * FILE      : dml/macros/macro_daily_balance_check.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Daily balance reconciliation run after the transaction load
 *   (dml/scripts/bteq_daily_load.btq, Step 5). Returns a balance summary by
 *   account type and currency, and an alert list of non-credit accounts
 *   with a negative balance.
 *
 * SOURCE OBJECTS
 *   - DIM_ACCOUNT (current), DIM_CUSTOMER (current), FACT_TRANSACTION
 *
 * OUTPUT
 *   - Result set 1 BALANCE_SUMMARY: count, total, avg, min, max balance per
 *     ACCOUNT_TYPE and CURRENCY_CODE
 *   - Result set 2 NEGATIVE_BALANCE_ALERT: account, customer, balance,
 *     OVERDRAFT_LIMIT, OVER_LIMIT_AMOUNT
 *
 * PARAMETERS
 *   - check_date DATE required (no default)
 *
 * KEY BUSINESS RULES
 *   - Balance = RUNNING_BALANCE of each account's last transaction
 *     (latest TRANSACTION_TS) on check_date
 *   - Summary covers ACCOUNT_STATUS = 'ACTIVE' accounts only
 *   - Alerts exclude CREDIT_CARD and LOAN accounts (negative is normal)
 *   - OVER_LIMIT_AMOUNT = RUNNING_BALANCE - OVERDRAFT_LIMIT
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - REPLACE MACRO -> CREATE OR REPLACE PROCEDURE (one result set per
 *     procedure, so split or UNION ALL)
 *   - :param references -> procedure arguments
 *   - SEL -> SELECT, (FORMAT ...) -> TO_CHAR or remove
 *   - QUALIFY placed before GROUP BY -> Snowflake requires QUALIFY after
 *     GROUP BY/HAVING and evaluates it after aggregation, so pick the
 *     latest row per account in a CTE first, then aggregate
 **********************************************************************/

REPLACE MACRO BANKING_DW.DAILY_BALANCE_CHECK (
    check_date DATE FORMAT 'YYYY-MM-DD'
) AS (
    -- Summary of all account balances as of the check date
    SEL
        'BALANCE_SUMMARY' AS CHECK_TYPE,
        a.ACCOUNT_TYPE,
        a.CURRENCY_CODE,
        COUNT(*) AS ACCOUNT_COUNT,
        SUM(ft.RUNNING_BALANCE) (FORMAT 'ZZZ,ZZZ,ZZZ,ZZ9.99') AS TOTAL_BALANCE,
        AVG(ft.RUNNING_BALANCE) (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS AVG_BALANCE,
        MIN(ft.RUNNING_BALANCE) (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS MIN_BALANCE,
        MAX(ft.RUNNING_BALANCE) (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS MAX_BALANCE
    FROM BANKING_DW.DIM_ACCOUNT a
    INNER JOIN BANKING_DW.FACT_TRANSACTION ft
        ON a.ACCOUNT_KEY = ft.ACCOUNT_KEY
    WHERE a.CURRENT_FLAG = 'Y'
      AND a.ACCOUNT_STATUS = 'ACTIVE'
      AND ft.TRANSACTION_DATE = :check_date
    QUALIFY ROW_NUMBER() OVER (PARTITION BY ft.ACCOUNT_KEY
                               ORDER BY ft.TRANSACTION_TS DESC) = 1
    GROUP BY a.ACCOUNT_TYPE, a.CURRENCY_CODE
    ORDER BY a.ACCOUNT_TYPE, a.CURRENCY_CODE;

    -- Accounts with negative balances (excluding credit products)
    SEL
        'NEGATIVE_BALANCE_ALERT' AS CHECK_TYPE,
        a.ACCOUNT_ID,
        c.FIRST_NAME || ' ' || c.LAST_NAME AS CUSTOMER_NAME,
        a.ACCOUNT_TYPE,
        ft.RUNNING_BALANCE (FORMAT 'S ZZZ,ZZZ,ZZ9.99') AS CURRENT_BALANCE,
        a.OVERDRAFT_LIMIT (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS OVERDRAFT_LIMIT,
        ft.RUNNING_BALANCE - a.OVERDRAFT_LIMIT (FORMAT 'S ZZZ,ZZZ,ZZ9.99') AS OVER_LIMIT_AMOUNT
    FROM BANKING_DW.DIM_ACCOUNT a
    INNER JOIN BANKING_DW.DIM_CUSTOMER c
        ON a.CUSTOMER_ID = c.CUSTOMER_ID AND c.CURRENT_FLAG = 'Y'
    INNER JOIN BANKING_DW.FACT_TRANSACTION ft
        ON a.ACCOUNT_KEY = ft.ACCOUNT_KEY
    WHERE a.CURRENT_FLAG = 'Y'
      AND a.ACCOUNT_TYPE NOT IN ('CREDIT_CARD', 'LOAN')
      AND ft.TRANSACTION_DATE = :check_date
      AND ft.RUNNING_BALANCE < 0
    QUALIFY ROW_NUMBER() OVER (PARTITION BY ft.ACCOUNT_KEY
                               ORDER BY ft.TRANSACTION_TS DESC) = 1
    ORDER BY ft.RUNNING_BALANCE ASC;
);
