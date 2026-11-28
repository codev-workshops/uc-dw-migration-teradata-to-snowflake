/**********************************************************************
 * OBJECT    : BANKING_DW.CUSTOMER_TXN_HISTORY
 * TYPE      : Macro - customer transaction history
 * FILE      : dml/macros/macro_customer_txn_history.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Returns a customer's transaction statement (date, time, account, type,
 *   channel, signed amount, running balance, payee, reference) for a date
 *   range, optionally filtered to one transaction type. Used for customer
 *   service and statement look-ups.
 *
 * SOURCE OBJECTS
 *   - FACT_TRANSACTION, DIM_ACCOUNT (current), DIM_CUSTOMER (current)
 *
 * OUTPUT
 *   - One result set, newest first (no table writes)
 *
 * PARAMETERS
 *   - cust_id    INTEGER      required (DIM_CUSTOMER.CUSTOMER_ID)
 *   - start_date DATE         DEFAULT DATE - 30
 *   - end_date   DATE         DEFAULT DATE (today)
 *   - txn_type   VARCHAR(20)  DEFAULT 'ALL' (or a TRANSACTION_TYPE value)
 *
 * KEY BUSINESS RULES
 *   - Matches on the natural key CUSTOMER_ID via the current customer row
 *   - txn_type = 'ALL' disables the type filter
 *   - PAYEE = MERCHANT_NAME, else COUNTERPARTY_ACCT, else '--'
 *   - Output capped by SAMPLE 1000
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - REPLACE MACRO -> CREATE OR REPLACE PROCEDURE returning TABLE(...),
 *     or a secure UDTF
 *   - :param references, DEFAULT DATE - 30 -> argument defaults with
 *     DATEADD('day', -30, CURRENT_DATE())
 *   - SEL -> SELECT
 *   - (FORMAT 'YYYY-MM-DD' / 'HH:MI:SS' / 'S ZZZ,ZZZ,ZZ9.99') -> TO_CHAR
 *   - SAMPLE 1000 -> random rows in both platforms, use LIMIT 1000 if the
 *     intent is the 1000 most recent
 **********************************************************************/

REPLACE MACRO BANKING_DW.CUSTOMER_TXN_HISTORY (
    cust_id INTEGER,
    start_date DATE FORMAT 'YYYY-MM-DD' DEFAULT DATE - 30,
    end_date DATE FORMAT 'YYYY-MM-DD' DEFAULT DATE,
    txn_type VARCHAR(20) DEFAULT 'ALL'
) AS (
    SEL
        ft.TRANSACTION_DATE (FORMAT 'YYYY-MM-DD') AS TXN_DATE,
        ft.TRANSACTION_TIME (FORMAT 'HH:MI:SS') AS TXN_TIME,
        a.ACCOUNT_ID,
        a.ACCOUNT_TYPE,
        ft.TRANSACTION_TYPE,
        ft.TRANSACTION_SUBTYPE,
        ft.CHANNEL,
        ft.TRANSACTION_AMOUNT (FORMAT 'S ZZZ,ZZZ,ZZ9.99') AS AMOUNT,
        ft.TRANSACTION_CURRENCY AS CCY,
        ft.RUNNING_BALANCE (FORMAT 'S ZZZ,ZZZ,ZZ9.99') AS BALANCE,
        COALESCE(ft.MERCHANT_NAME, ft.COUNTERPARTY_ACCT, '--') AS PAYEE,
        ft.DESCRIPTION_TEXT AS DESCRIPTION,
        ft.REFERENCE_NUMBER AS REF_NO
    FROM BANKING_DW.FACT_TRANSACTION ft
    INNER JOIN BANKING_DW.DIM_ACCOUNT a
        ON ft.ACCOUNT_KEY = a.ACCOUNT_KEY AND a.CURRENT_FLAG = 'Y'
    INNER JOIN BANKING_DW.DIM_CUSTOMER c
        ON ft.CUSTOMER_KEY = c.CUSTOMER_KEY AND c.CURRENT_FLAG = 'Y'
    WHERE c.CUSTOMER_ID = :cust_id
      AND ft.TRANSACTION_DATE BETWEEN :start_date AND :end_date
      AND (ft.TRANSACTION_TYPE = :txn_type OR :txn_type = 'ALL')
    ORDER BY ft.TRANSACTION_DATE DESC, ft.TRANSACTION_TIME DESC
    SAMPLE 1000;
);
