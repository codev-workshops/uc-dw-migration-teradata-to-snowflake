/**********************************************************************
 * OBJECT    : BANKING_DW.SP_MONTHLY_SNAPSHOT
 * TYPE      : Stored procedure - month-end snapshot
 * FILE      : dml/stored_procedures/sp_monthly_snapshot.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Builds or refreshes the month-end snapshot for one calendar month:
 *   aggregates the month's transactions per account in a volatile table and
 *   MERGEs one row per current ACTIVE/DORMANT account into
 *   FACT_MONTHLY_ACCOUNT_SNAPSHOT (re-runnable for the same month).
 *
 * SOURCE OBJECTS
 *   - BANKING_DW.FACT_TRANSACTION (transactions in the month)
 *   - BANKING_DW.DIM_ACCOUNT (current rows), BANKING_DW.DIM_CUSTOMER
 *   - BANKING_DW.FACT_MONTHLY_ACCOUNT_SNAPSHOT (prior month, opening balance)
 *   - VT_TXN_AGGREGATES (volatile work table created and dropped here)
 *
 * TARGET OBJECTS
 *   - BANKING_DW.FACT_MONTHLY_ACCOUNT_SNAPSHOT (MERGE: update or insert)
 *
 * PARAMETERS
 *   - IN  p_snapshot_year   INTEGER  e.g. 2026
 *   - IN  p_snapshot_month  INTEGER  1-12
 *   - IN  p_batch_id        BIGINT   ETL batch id
 *   - OUT p_rows_merged     INTEGER  rows updated + inserted
 *   - OUT p_return_code     INTEGER  0 = success
 *
 * KEY BUSINESS RULES
 *   - Period = first to last day of the month, SNAPSHOT_DATE = last day,
 *     SNAPSHOT_MONTH_KEY = year * 100 + month
 *   - Debits = ABS(DEBIT + FEE amounts), credits = CREDIT + INTEREST amounts
 *   - INTEREST_EARNED = positive INTEREST, INTEREST_CHARGED = ABS(negative
 *     INTEREST), FEES_CHARGED = ABS(FEE)
 *   - OPENING_BALANCE = prior snapshot CLOSING_BALANCE (0 if none),
 *     CLOSING_BALANCE = opening + credits - debits
 *   - DAYS_IN_OVERDRAFT = count of transactions with negative running balance
 *   - DAYS_DORMANT = days in month when there were no transactions, else 0
 *   - Accounts in scope: CURRENT_FLAG = 'Y', status ACTIVE or DORMANT
 *   - MERGE key: (ACCOUNT_KEY, SNAPSHOT_MONTH_KEY)
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - REPLACE PROCEDURE -> CREATE OR REPLACE PROCEDURE ... LANGUAGE SQL
 *   - CREATE VOLATILE TABLE ... WITH DATA PRIMARY INDEX ON COMMIT PRESERVE
 *     ROWS -> CREATE TEMPORARY TABLE ... AS SELECT (drop PI and ON COMMIT)
 *   - CAST(string AS DATE FORMAT 'YYYY-MM-DD') with TRIM(x (FORMAT '9999'))
 *     -> DATE_FROM_PARTS(p_snapshot_year, p_snapshot_month, 1)
 *   - ADD_MONTHS(d, 1) - 1 -> LAST_DAY(d)
 *   - ZEROIFNULL -> supported, expr (SMALLINT) casts -> ::SMALLINT
 *   - ACTIVITY_COUNT -> SQLROWCOUNT
 *   - MERGE INTO -> supported, SEL -> SELECT
 *   - COLLECT STATISTICS -> remove
 **********************************************************************/

REPLACE PROCEDURE BANKING_DW.SP_MONTHLY_SNAPSHOT(
    IN p_snapshot_year   INTEGER,
    IN p_snapshot_month  INTEGER,
    IN p_batch_id        BIGINT,
    OUT p_rows_merged    INTEGER,
    OUT p_return_code    INTEGER
)
BEGIN
    DECLARE v_snapshot_date DATE;
    DECLARE v_period_start DATE;
    DECLARE v_period_end DATE;
    DECLARE v_prev_snapshot_date DATE;
    DECLARE v_snapshot_month_key INTEGER;

    SET p_return_code = 0;
    SET p_rows_merged = 0;

    -- Calculate period boundaries
    SET v_period_start = CAST(
        TRIM(p_snapshot_year (FORMAT '9999')) || '-' ||
        TRIM(p_snapshot_month (FORMAT '99')) || '-01' AS DATE FORMAT 'YYYY-MM-DD');
    SET v_period_end = ADD_MONTHS(v_period_start, 1) - 1;
    SET v_snapshot_date = v_period_end;
    SET v_snapshot_month_key = (p_snapshot_year * 100) + p_snapshot_month;
    SET v_prev_snapshot_date = ADD_MONTHS(v_period_start, -1);

    -- Create volatile table for aggregated transaction data
    CREATE VOLATILE TABLE VT_TXN_AGGREGATES AS (
        SEL
            ft.ACCOUNT_KEY,
            SUM(CASE WHEN ft.TRANSACTION_TYPE IN ('DEBIT', 'FEE')
                     THEN ABS(ft.TRANSACTION_AMOUNT) ELSE 0 END) AS TOTAL_DEBITS,
            SUM(CASE WHEN ft.TRANSACTION_TYPE IN ('CREDIT', 'INTEREST')
                     THEN ft.TRANSACTION_AMOUNT ELSE 0 END) AS TOTAL_CREDITS,
            SUM(CASE WHEN ft.TRANSACTION_TYPE IN ('DEBIT', 'FEE') THEN 1 ELSE 0 END) AS DEBIT_COUNT,
            SUM(CASE WHEN ft.TRANSACTION_TYPE IN ('CREDIT', 'INTEREST') THEN 1 ELSE 0 END) AS CREDIT_COUNT,
            SUM(CASE WHEN ft.TRANSACTION_TYPE = 'INTEREST' AND ft.TRANSACTION_AMOUNT > 0
                     THEN ft.TRANSACTION_AMOUNT ELSE 0 END) AS INTEREST_EARNED,
            SUM(CASE WHEN ft.TRANSACTION_TYPE = 'INTEREST' AND ft.TRANSACTION_AMOUNT < 0
                     THEN ABS(ft.TRANSACTION_AMOUNT) ELSE 0 END) AS INTEREST_CHARGED,
            SUM(CASE WHEN ft.TRANSACTION_TYPE = 'FEE'
                     THEN ABS(ft.TRANSACTION_AMOUNT) ELSE 0 END) AS FEES_CHARGED,
            MIN(ft.RUNNING_BALANCE) AS MIN_BALANCE,
            MAX(ft.RUNNING_BALANCE) AS MAX_BALANCE,
            AVG(ft.RUNNING_BALANCE) AS AVG_BALANCE,
            SUM(CASE WHEN ft.RUNNING_BALANCE < 0 THEN 1 ELSE 0 END) AS OVERDRAFT_DAYS
        FROM BANKING_DW.FACT_TRANSACTION ft
        WHERE ft.TRANSACTION_DATE BETWEEN v_period_start AND v_period_end
        GROUP BY ft.ACCOUNT_KEY
    ) WITH DATA
    PRIMARY INDEX (ACCOUNT_KEY)
    ON COMMIT PRESERVE ROWS;

    -- Merge into snapshot table
    MERGE INTO BANKING_DW.FACT_MONTHLY_ACCOUNT_SNAPSHOT tgt
    USING (
        SEL
            v_snapshot_date AS SNAPSHOT_DATE,
            v_snapshot_month_key AS SNAPSHOT_MONTH_KEY,
            a.ACCOUNT_KEY,
            a.CUSTOMER_KEY,
            a.PRODUCT_ID,
            a.BRANCH_ID,
            ZEROIFNULL(prev.CLOSING_BALANCE) AS OPENING_BALANCE,
            ZEROIFNULL(prev.CLOSING_BALANCE)
                + ZEROIFNULL(agg.TOTAL_CREDITS)
                - ZEROIFNULL(agg.TOTAL_DEBITS) AS CLOSING_BALANCE,
            ZEROIFNULL(agg.AVG_BALANCE) AS AVERAGE_BALANCE,
            ZEROIFNULL(agg.MIN_BALANCE) AS MINIMUM_BALANCE,
            ZEROIFNULL(agg.MAX_BALANCE) AS MAXIMUM_BALANCE,
            ZEROIFNULL(agg.TOTAL_DEBITS) AS TOTAL_DEBITS,
            ZEROIFNULL(agg.TOTAL_CREDITS) AS TOTAL_CREDITS,
            ZEROIFNULL(agg.DEBIT_COUNT) AS DEBIT_COUNT,
            ZEROIFNULL(agg.CREDIT_COUNT) AS CREDIT_COUNT,
            ZEROIFNULL(agg.INTEREST_EARNED) AS INTEREST_EARNED,
            ZEROIFNULL(agg.INTEREST_CHARGED) AS INTEREST_CHARGED,
            ZEROIFNULL(agg.FEES_CHARGED) AS FEES_CHARGED,
            ZEROIFNULL(agg.OVERDRAFT_DAYS) (SMALLINT) AS DAYS_IN_OVERDRAFT,
            CASE WHEN agg.ACCOUNT_KEY IS NULL
                 THEN (v_period_end - v_period_start + 1) (SMALLINT)
                 ELSE 0 (SMALLINT)
            END AS DAYS_DORMANT,
            a.CURRENCY_CODE,
            p_batch_id AS ETL_BATCH_ID
        FROM BANKING_DW.DIM_ACCOUNT a
        LEFT JOIN BANKING_DW.DIM_CUSTOMER c
            ON a.CUSTOMER_ID = c.CUSTOMER_ID
           AND c.CURRENT_FLAG = 'Y'
        LEFT JOIN VT_TXN_AGGREGATES agg
            ON a.ACCOUNT_KEY = agg.ACCOUNT_KEY
        LEFT JOIN BANKING_DW.FACT_MONTHLY_ACCOUNT_SNAPSHOT prev
            ON a.ACCOUNT_KEY = prev.ACCOUNT_KEY
           AND prev.SNAPSHOT_DATE = v_prev_snapshot_date
        WHERE a.CURRENT_FLAG = 'Y'
          AND a.ACCOUNT_STATUS IN ('ACTIVE', 'DORMANT')
    ) src
    ON tgt.ACCOUNT_KEY = src.ACCOUNT_KEY
       AND tgt.SNAPSHOT_MONTH_KEY = src.SNAPSHOT_MONTH_KEY
    WHEN MATCHED THEN UPDATE SET
        OPENING_BALANCE = src.OPENING_BALANCE,
        CLOSING_BALANCE = src.CLOSING_BALANCE,
        AVERAGE_BALANCE = src.AVERAGE_BALANCE,
        MINIMUM_BALANCE = src.MINIMUM_BALANCE,
        MAXIMUM_BALANCE = src.MAXIMUM_BALANCE,
        TOTAL_DEBITS = src.TOTAL_DEBITS,
        TOTAL_CREDITS = src.TOTAL_CREDITS,
        DEBIT_COUNT = src.DEBIT_COUNT,
        CREDIT_COUNT = src.CREDIT_COUNT,
        INTEREST_EARNED = src.INTEREST_EARNED,
        INTEREST_CHARGED = src.INTEREST_CHARGED,
        FEES_CHARGED = src.FEES_CHARGED,
        DAYS_IN_OVERDRAFT = src.DAYS_IN_OVERDRAFT,
        DAYS_DORMANT = src.DAYS_DORMANT,
        ETL_BATCH_ID = src.ETL_BATCH_ID,
        ETL_INSERT_TS = CURRENT_TIMESTAMP(0)
    WHEN NOT MATCHED THEN INSERT (
        SNAPSHOT_DATE, SNAPSHOT_MONTH_KEY, ACCOUNT_KEY, CUSTOMER_KEY,
        PRODUCT_ID, BRANCH_ID, OPENING_BALANCE, CLOSING_BALANCE,
        AVERAGE_BALANCE, MINIMUM_BALANCE, MAXIMUM_BALANCE,
        TOTAL_DEBITS, TOTAL_CREDITS, DEBIT_COUNT, CREDIT_COUNT,
        INTEREST_EARNED, INTEREST_CHARGED, FEES_CHARGED,
        DAYS_IN_OVERDRAFT, DAYS_DORMANT, CURRENCY_CODE,
        ETL_BATCH_ID, ETL_INSERT_TS
    ) VALUES (
        src.SNAPSHOT_DATE, src.SNAPSHOT_MONTH_KEY, src.ACCOUNT_KEY, src.CUSTOMER_KEY,
        src.PRODUCT_ID, src.BRANCH_ID, src.OPENING_BALANCE, src.CLOSING_BALANCE,
        src.AVERAGE_BALANCE, src.MINIMUM_BALANCE, src.MAXIMUM_BALANCE,
        src.TOTAL_DEBITS, src.TOTAL_CREDITS, src.DEBIT_COUNT, src.CREDIT_COUNT,
        src.INTEREST_EARNED, src.INTEREST_CHARGED, src.FEES_CHARGED,
        src.DAYS_IN_OVERDRAFT, src.DAYS_DORMANT, src.CURRENCY_CODE,
        src.ETL_BATCH_ID, CURRENT_TIMESTAMP(0)
    );

    SET p_rows_merged = ACTIVITY_COUNT;

    -- Clean up volatile table
    DROP TABLE VT_TXN_AGGREGATES;

    -- Collect stats
    COLLECT STATISTICS COLUMN (SNAPSHOT_MONTH_KEY) ON BANKING_DW.FACT_MONTHLY_ACCOUNT_SNAPSHOT;

END;
