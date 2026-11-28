/**********************************************************************
 * OBJECT    : BANKING_DW.AML_SCREENING
 * TYPE      : Macro - anti-money-laundering screening
 * FILE      : dml/macros/macro_aml_screening.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Screens recent transactions for three AML patterns and returns one
 *   result set per pattern for compliance review: STRUCTURING,
 *   RAPID_MOVEMENT and NEW_CUSTOMER_INTL. Run daily from
 *   dml/scripts/bteq_extract_report.btq as
 *   EXEC BANKING_DW.AML_SCREENING(CURRENT_DATE, 30, 50000.00).
 *
 * SOURCE OBJECTS
 *   - FACT_TRANSACTION, DIM_ACCOUNT (current), DIM_CUSTOMER (current)
 *
 * OUTPUT
 *   - Three result sets (no table writes), each tagged with PATTERN_TYPE
 *
 * PARAMETERS
 *   - screening_date   DATE           DEFAULT DATE (today)
 *   - lookback_days    INTEGER        DEFAULT 30
 *   - amount_threshold DECIMAL(15,2)  DEFAULT 50000.00 (NOK)
 *   Window for all patterns: screening_date - lookback_days .. screening_date
 *
 * KEY BUSINESS RULES
 *   - Pattern 1 STRUCTURING: CREDIT/DEBIT transactions with
 *     BASE_CURRENCY_AMOUNT between 80% and 100% of amount_threshold,
 *     3 or more per customer/account in the window
 *   - Pattern 2 RAPID_MOVEMENT: CREDIT >= amount_threshold followed by a
 *     DEBIT/TRANSFER >= 90% of amount_threshold on the same account with
 *     DEBIT_DATE between CREDIT_DATE and CREDIT_DATE + 3 (date, not time)
 *   - Pattern 3 NEW_CUSTOMER_INTL: ONBOARDING_DATE >= screening_date - 90
 *     (within 90 days inclusive, no upper bound) with international transactions totalling
 *     >= amount_threshold in the window
 *   - All amounts are NOK base-currency amounts
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - REPLACE MACRO -> CREATE OR REPLACE PROCEDURE (Snowflake has no macros)
 *   - Multi-statement macro with 3 result sets -> a procedure returns one
 *     result: split into 3 procedures/views or UNION ALL to a common shape
 *   - :param references -> procedure arguments / bind variables
 *   - DEFAULT DATE -> DEFAULT CURRENT_DATE() (procedure argument defaults)
 *   - SEL -> SELECT, (FORMAT ...) -> TO_CHAR or remove
 *   - DATE +/- INTEGER -> DATEADD('day', ...), DATE - DATE -> DATEDIFF
 **********************************************************************/

REPLACE MACRO BANKING_DW.AML_SCREENING (
    screening_date DATE FORMAT 'YYYY-MM-DD' DEFAULT DATE,
    lookback_days INTEGER DEFAULT 30,
    amount_threshold DECIMAL(15,2) DEFAULT 50000.00
) AS (
    -- Pattern 1: Structuring — multiple transactions just below threshold
    SEL
        'STRUCTURING' AS PATTERN_TYPE,
        c.CUSTOMER_ID,
        c.FIRST_NAME || ' ' || c.LAST_NAME AS CUSTOMER_NAME,
        c.KYC_STATUS,
        a.ACCOUNT_ID,
        COUNT(*) AS TXN_COUNT,
        SUM(ft.BASE_CURRENCY_AMOUNT) (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS TOTAL_AMOUNT,
        AVG(ft.BASE_CURRENCY_AMOUNT) (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS AVG_AMOUNT,
        MAX(ft.TRANSACTION_DATE) (FORMAT 'YYYY-MM-DD') AS LAST_TXN_DATE
    FROM BANKING_DW.FACT_TRANSACTION ft
    INNER JOIN BANKING_DW.DIM_ACCOUNT a
        ON ft.ACCOUNT_KEY = a.ACCOUNT_KEY AND a.CURRENT_FLAG = 'Y'
    INNER JOIN BANKING_DW.DIM_CUSTOMER c
        ON ft.CUSTOMER_KEY = c.CUSTOMER_KEY AND c.CURRENT_FLAG = 'Y'
    WHERE ft.TRANSACTION_DATE BETWEEN (:screening_date - :lookback_days) AND :screening_date
      AND ft.TRANSACTION_TYPE IN ('CREDIT', 'DEBIT')
      AND ft.BASE_CURRENCY_AMOUNT BETWEEN (:amount_threshold * 0.8) AND :amount_threshold
    GROUP BY c.CUSTOMER_ID, c.FIRST_NAME, c.LAST_NAME, c.KYC_STATUS, a.ACCOUNT_ID
    HAVING COUNT(*) >= 3
    ORDER BY SUM(ft.BASE_CURRENCY_AMOUNT) DESC;

    -- Pattern 2: Rapid movement — large deposits followed by immediate withdrawals
    SEL
        'RAPID_MOVEMENT' AS PATTERN_TYPE,
        c.CUSTOMER_ID,
        c.FIRST_NAME || ' ' || c.LAST_NAME AS CUSTOMER_NAME,
        a.ACCOUNT_ID,
        cr.CREDIT_DATE (FORMAT 'YYYY-MM-DD'),
        cr.CREDIT_AMOUNT (FORMAT 'ZZZ,ZZZ,ZZ9.99'),
        dr.DEBIT_DATE (FORMAT 'YYYY-MM-DD'),
        dr.DEBIT_AMOUNT (FORMAT 'ZZZ,ZZZ,ZZ9.99'),
        (dr.DEBIT_DATE - cr.CREDIT_DATE) AS DAYS_BETWEEN
    FROM BANKING_DW.DIM_CUSTOMER c
    INNER JOIN BANKING_DW.DIM_ACCOUNT a
        ON c.CUSTOMER_ID = a.CUSTOMER_ID AND a.CURRENT_FLAG = 'Y'
    INNER JOIN (
        SEL ACCOUNT_KEY, TRANSACTION_DATE AS CREDIT_DATE,
             BASE_CURRENCY_AMOUNT AS CREDIT_AMOUNT
        FROM BANKING_DW.FACT_TRANSACTION
        WHERE TRANSACTION_TYPE = 'CREDIT'
          AND BASE_CURRENCY_AMOUNT >= :amount_threshold
          AND TRANSACTION_DATE BETWEEN (:screening_date - :lookback_days) AND :screening_date
    ) cr ON a.ACCOUNT_KEY = cr.ACCOUNT_KEY
    INNER JOIN (
        SEL ACCOUNT_KEY, TRANSACTION_DATE AS DEBIT_DATE,
             BASE_CURRENCY_AMOUNT AS DEBIT_AMOUNT
        FROM BANKING_DW.FACT_TRANSACTION
        WHERE TRANSACTION_TYPE IN ('DEBIT', 'TRANSFER')
          AND BASE_CURRENCY_AMOUNT >= :amount_threshold * 0.9
          AND TRANSACTION_DATE BETWEEN (:screening_date - :lookback_days) AND :screening_date
    ) dr ON cr.ACCOUNT_KEY = dr.ACCOUNT_KEY
        AND dr.DEBIT_DATE BETWEEN cr.CREDIT_DATE AND cr.CREDIT_DATE + 3
    WHERE c.CURRENT_FLAG = 'Y'
    ORDER BY cr.CREDIT_AMOUNT DESC;

    -- Pattern 3: International high-value transactions from newly onboarded customers
    SEL
        'NEW_CUSTOMER_INTL' AS PATTERN_TYPE,
        c.CUSTOMER_ID,
        c.FIRST_NAME || ' ' || c.LAST_NAME AS CUSTOMER_NAME,
        c.ONBOARDING_DATE (FORMAT 'YYYY-MM-DD'),
        (:screening_date - c.ONBOARDING_DATE) AS DAYS_SINCE_ONBOARD,
        c.KYC_STATUS,
        COUNT(*) AS INTL_TXN_COUNT,
        SUM(ft.BASE_CURRENCY_AMOUNT) (FORMAT 'ZZZ,ZZZ,ZZ9.99') AS TOTAL_INTL_AMOUNT
    FROM BANKING_DW.FACT_TRANSACTION ft
    INNER JOIN BANKING_DW.DIM_CUSTOMER c
        ON ft.CUSTOMER_KEY = c.CUSTOMER_KEY AND c.CURRENT_FLAG = 'Y'
    WHERE ft.IS_INTERNATIONAL = 1
      AND ft.TRANSACTION_DATE BETWEEN (:screening_date - :lookback_days) AND :screening_date
      AND c.ONBOARDING_DATE >= (:screening_date - 90)
    GROUP BY c.CUSTOMER_ID, c.FIRST_NAME, c.LAST_NAME,
             c.ONBOARDING_DATE, c.KYC_STATUS
    HAVING SUM(ft.BASE_CURRENCY_AMOUNT) >= :amount_threshold
    ORDER BY SUM(ft.BASE_CURRENCY_AMOUNT) DESC;
);
