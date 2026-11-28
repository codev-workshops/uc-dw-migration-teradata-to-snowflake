/**********************************************************************
 * OBJECT    : BANKING_DW.VW_REGULATORY_LARGE_TRANSACTIONS
 * TYPE      : View - regulatory reporting
 * FILE      : ddl/views/02_vw_regulatory_large_transactions.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Regulatory / compliance extract of transactions that exceed NOK
 *   reporting thresholds or were flagged as suspicious, enriched with
 *   customer, account and branch attributes and a reporting category.
 *   Exported by dml/scripts/bteq_extract_report.btq.
 *   Grain: one row per TRANSACTION_ID (deduplicated).
 *
 * SOURCE OBJECTS
 *   - FACT_TRANSACTION
 *   - DIM_ACCOUNT (current rows, on ACCOUNT_KEY)
 *   - DIM_CUSTOMER (current rows, on CUSTOMER_KEY)
 *   - DIM_BRANCH (left join, on BRANCH_ID)
 *
 * OUTPUT
 *   - Transaction, customer, account, merchant and branch attributes plus
 *     REPORTING_CATEGORY, ROW_HASH, ETL_BATCH_ID
 *
 * PARAMETERS
 *   None (view). Thresholds are hard-coded in NOK.
 *
 * KEY BUSINESS RULES
 *   - Included when BASE_CURRENCY_AMOUNT >= 100,000 NOK, or international
 *     and >= 25,000 NOK, or IS_FLAGGED = 1
 *   - REPORTING_CATEGORY (first match wins):
 *     THRESHOLD_EXCEEDED (>= 100,000), INTL_THRESHOLD (intl >= 25,000),
 *     FLAGGED_SUSPICIOUS (IS_FLAGGED = 1), otherwise REVIEW
 *   - Duplicates per TRANSACTION_ID resolved by highest ETL_BATCH_ID among
 *     rows that pass the inclusion filter (QUALIFY runs after WHERE)
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - REPLACE VIEW -> CREATE OR REPLACE VIEW
 *   - LOCKING ROW FOR ACCESS -> remove
 *   - SEL -> SELECT
 *   - column (NOT CASESPECIFIC) attribute -> remove, or COLLATE 'en-ci'
 *   - HASHROW(...) -> HASH(...) (values differ, do not compare across
 *     platforms)
 *   - QUALIFY ROW_NUMBER() -> supported natively
 *   - No SAMPLE clause is used in this view
 **********************************************************************/

REPLACE VIEW BANKING_DW.VW_REGULATORY_LARGE_TRANSACTIONS AS
LOCKING ROW FOR ACCESS
SEL
    ft.TRANSACTION_ID,
    ft.TRANSACTION_DATE,
    ft.TRANSACTION_TS,
    c.CUSTOMER_ID,
    c.FIRST_NAME (NOT CASESPECIFIC),
    c.LAST_NAME (NOT CASESPECIFIC),
    c.KYC_STATUS,
    a.ACCOUNT_ID,
    a.ACCOUNT_TYPE,
    ft.TRANSACTION_TYPE,
    ft.TRANSACTION_SUBTYPE,
    ft.TRANSACTION_AMOUNT,
    ft.TRANSACTION_CURRENCY,
    ft.BASE_CURRENCY_AMOUNT,
    ft.MERCHANT_NAME,
    ft.COUNTERPARTY_ACCT,
    ft.IS_INTERNATIONAL,
    ft.REFERENCE_NUMBER,
    ft.DESCRIPTION_TEXT,
    b.BRANCH_NAME,
    b.REGION,
    CASE
        WHEN ft.BASE_CURRENCY_AMOUNT >= 100000 THEN 'THRESHOLD_EXCEEDED'
        WHEN ft.IS_INTERNATIONAL = 1
             AND ft.BASE_CURRENCY_AMOUNT >= 25000 THEN 'INTL_THRESHOLD'
        WHEN ft.IS_FLAGGED = 1 THEN 'FLAGGED_SUSPICIOUS'
        ELSE 'REVIEW'
    END AS REPORTING_CATEGORY,
    HASHROW(ft.TRANSACTION_ID, ft.TRANSACTION_DATE) AS ROW_HASH,
    ft.ETL_BATCH_ID
FROM BANKING_DW.FACT_TRANSACTION ft
INNER JOIN BANKING_DW.DIM_ACCOUNT a
    ON ft.ACCOUNT_KEY = a.ACCOUNT_KEY
   AND a.CURRENT_FLAG = 'Y'
INNER JOIN BANKING_DW.DIM_CUSTOMER c
    ON ft.CUSTOMER_KEY = c.CUSTOMER_KEY
   AND c.CURRENT_FLAG = 'Y'
LEFT JOIN BANKING_DW.DIM_BRANCH b
    ON ft.BRANCH_ID = b.BRANCH_ID
WHERE (ft.BASE_CURRENCY_AMOUNT >= 100000
       OR (ft.IS_INTERNATIONAL = 1 AND ft.BASE_CURRENCY_AMOUNT >= 25000)
       OR ft.IS_FLAGGED = 1)
QUALIFY ROW_NUMBER() OVER (PARTITION BY ft.TRANSACTION_ID
                           ORDER BY ft.ETL_BATCH_ID DESC) = 1;

COMMENT ON VIEW BANKING_DW.VW_REGULATORY_LARGE_TRANSACTIONS IS 'Regulatory reporting: transactions exceeding NOK thresholds or flagged as suspicious';
