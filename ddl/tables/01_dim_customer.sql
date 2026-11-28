/**********************************************************************
 * OBJECT    : BANKING_DW.DIM_CUSTOMER
 * TYPE      : Table - SCD Type 2 customer dimension
 * FILE      : ddl/tables/01_dim_customer.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Customer master dimension for the retail bank. Holds demographics,
 *   contact/address details, segmentation, risk score, credit rating and
 *   KYC (Know Your Customer) status. Tracked as SCD Type 2: every change to
 *   a tracked attribute closes the current row and inserts a new version,
 *   so history is preserved for regulatory and analytical reporting.
 *   Grain: one row per customer per version.
 *
 * SOURCE OBJECTS (LOADED BY)
 *   - BANKING_DW.STG_CUSTOMER via BANKING_DW.SP_CUSTOMER_SCD2
 *
 * TARGET / DEPENDENT OBJECTS
 *   - FACT_TRANSACTION.CUSTOMER_KEY, FACT_MONTHLY_ACCOUNT_SNAPSHOT.CUSTOMER_KEY
 *   - DIM_ACCOUNT.CUSTOMER_ID (natural-key join)
 *   - VW_CUSTOMER_360, VW_REGULATORY_LARGE_TRANSACTIONS
 *   - Macros AML_SCREENING, CUSTOMER_TXN_HISTORY, DAILY_BALANCE_CHECK
 *
 * KEYS AND PHYSICAL DESIGN
 *   - Surrogate key : CUSTOMER_KEY (BIGINT identity, one per version)
 *   - Natural key   : CUSTOMER_ID (source system id, repeats across versions)
 *   - UPI_CUSTOMER_KEY on CUSTOMER_KEY
 *   - Secondary indexes: NUPI_CUSTOMER_ID (CUSTOMER_ID), IDX_CUST_SEGMENT,
 *     IDX_CUST_COUNTRY (despite the name, NUPI_CUSTOMER_ID is a NUSI)
 *   - PPI: RANGE_N on ONBOARDING_DATE, yearly, 2000-01-01 to 2030-12-31
 *
 * PARAMETERS
 *   None (table DDL).
 *
 * KEY BUSINESS RULES
 *   - SCD2 columns: EFFECTIVE_FROM, EFFECTIVE_TO (open = 9999-12-31 23:59:59),
 *     CURRENT_FLAG ('Y' current / 'N' expired)
 *   - SCD2 change-detection columns (see SP_CUSTOMER_SCD2): CUSTOMER_SEGMENT,
 *     RISK_SCORE, CREDIT_RATING, KYC_STATUS, ADDRESS_LINE_1, CITY,
 *     STATE_PROVINCE, POSTAL_CODE, PHONE_NUMBER, EMAIL_ADDRESS, MARITAL_STATUS
 *   - CUSTOMER_SEGMENT: RETAIL, PREMIUM, PRIVATE, CORPORATE
 *   - KYC_STATUS: VERIFIED, PENDING (default), REVIEW, EXPIRED
 *   - CREDIT_RATING: AAA, AA, A, BBB, BB, B, CCC
 *   - GENDER: M, F, O       MARITAL_STATUS: S, M, D, W
 *   - COUNTRY_CODE defaults to 'NOR' (ISO alpha-3, Norway)
 *   - IS_ACTIVE: 1 active / 0 inactive (default 1)
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - CREATE SET TABLE -> CREATE TABLE (Snowflake has no SET semantics,
 *     enforce uniqueness in the load)
 *   - NO FALLBACK, NO BEFORE/AFTER JOURNAL, CHECKSUM, MERGEBLOCKRATIO -> remove
 *   - GENERATED ALWAYS AS IDENTITY -> IDENTITY(1,1) / AUTOINCREMENT
 *     (Snowflake does not block explicit inserts into the column)
 *   - UNIQUE PRIMARY INDEX -> PRIMARY KEY (CUSTOMER_KEY), informational only
 *   - Secondary INDEX definitions -> remove (optionally search optimization)
 *   - PARTITION BY RANGE_N -> remove, optionally CLUSTER BY (ONBOARDING_DATE)
 *   - COMPRESS value lists -> remove (automatic columnar compression)
 *   - DATE FORMAT 'YYYY-MM-DD' -> plain DATE, format with TO_CHAR at query time
 *   - NOT CASESPECIFIC -> COLLATE 'en-ci' or UPPER()/LOWER() in comparisons
 *   - BYTEINT -> NUMBER(3,0) (Snowflake BYTEINT is NUMBER(38,0))
 *   - COLLECT STATISTICS -> remove (statistics are automatic)
 *   - COMMENT ON TABLE/COLUMN -> supported as is
 **********************************************************************/

CREATE SET TABLE BANKING_DW.DIM_CUSTOMER, NO FALLBACK,
     NO BEFORE JOURNAL,
     NO AFTER JOURNAL,
     CHECKSUM = DEFAULT,
     DEFAULT MERGEBLOCKRATIO
(
    CUSTOMER_ID         INTEGER          NOT NULL,
    CUSTOMER_KEY        BIGINT           NOT NULL GENERATED ALWAYS AS IDENTITY
                                         (START WITH 1 INCREMENT BY 1),
    FIRST_NAME          VARCHAR(50)      NOT CASESPECIFIC NOT NULL,
    LAST_NAME           VARCHAR(50)      NOT CASESPECIFIC NOT NULL,
    DATE_OF_BIRTH       DATE FORMAT 'YYYY-MM-DD',
    GENDER              CHAR(1)          COMPRESS ('M', 'F', 'O'),
    MARITAL_STATUS      CHAR(1)          COMPRESS ('S', 'M', 'D', 'W'),
    EMAIL_ADDRESS       VARCHAR(100)     NOT CASESPECIFIC,
    PHONE_NUMBER        VARCHAR(20),
    ADDRESS_LINE_1      VARCHAR(100)     NOT CASESPECIFIC,
    ADDRESS_LINE_2      VARCHAR(100)     NOT CASESPECIFIC COMPRESS '',
    CITY                VARCHAR(50)      NOT CASESPECIFIC,
    STATE_PROVINCE      VARCHAR(50)      NOT CASESPECIFIC,
    POSTAL_CODE         VARCHAR(10),
    COUNTRY_CODE        CHAR(3)          NOT CASESPECIFIC DEFAULT 'NOR',
    CUSTOMER_SEGMENT    VARCHAR(20)      NOT CASESPECIFIC
                                         COMPRESS ('RETAIL', 'PREMIUM', 'PRIVATE', 'CORPORATE'),
    RISK_SCORE          DECIMAL(5,2),
    CREDIT_RATING       CHAR(3)          COMPRESS ('AAA', 'AA', 'A', 'BBB', 'BB', 'B', 'CCC'),
    KYC_STATUS          VARCHAR(15)      NOT CASESPECIFIC DEFAULT 'PENDING'
                                         COMPRESS ('VERIFIED', 'PENDING', 'REVIEW', 'EXPIRED'),
    ONBOARDING_DATE     DATE FORMAT 'YYYY-MM-DD' NOT NULL,
    LAST_REVIEW_DATE    DATE FORMAT 'YYYY-MM-DD',
    IS_ACTIVE           BYTEINT          DEFAULT 1 COMPRESS (0, 1),
    EFFECTIVE_FROM      TIMESTAMP(0)     DEFAULT CURRENT_TIMESTAMP(0),
    EFFECTIVE_TO        TIMESTAMP(0)     DEFAULT TIMESTAMP '9999-12-31 23:59:59',
    CURRENT_FLAG        CHAR(1)          DEFAULT 'Y' COMPRESS ('Y', 'N'),
    ETL_BATCH_ID        BIGINT,
    ETL_INSERT_TS       TIMESTAMP(0)     DEFAULT CURRENT_TIMESTAMP(0),
    ETL_UPDATE_TS       TIMESTAMP(0)     DEFAULT CURRENT_TIMESTAMP(0)
)
UNIQUE PRIMARY INDEX UPI_CUSTOMER_KEY (CUSTOMER_KEY)
INDEX NUPI_CUSTOMER_ID (CUSTOMER_ID)
INDEX IDX_CUST_SEGMENT (CUSTOMER_SEGMENT)
INDEX IDX_CUST_COUNTRY (COUNTRY_CODE)
PARTITION BY RANGE_N(ONBOARDING_DATE BETWEEN DATE '2000-01-01'
                                     AND     DATE '2030-12-31'
                                     EACH INTERVAL '1' YEAR);

COLLECT STATISTICS COLUMN (CUSTOMER_ID) ON BANKING_DW.DIM_CUSTOMER;
COLLECT STATISTICS COLUMN (CUSTOMER_SEGMENT) ON BANKING_DW.DIM_CUSTOMER;
COLLECT STATISTICS COLUMN (COUNTRY_CODE) ON BANKING_DW.DIM_CUSTOMER;
COLLECT STATISTICS COLUMN (IS_ACTIVE) ON BANKING_DW.DIM_CUSTOMER;

COMMENT ON TABLE BANKING_DW.DIM_CUSTOMER IS 'SCD Type 2 customer dimension with KYC and risk attributes';
COMMENT ON COLUMN BANKING_DW.DIM_CUSTOMER.CUSTOMER_KEY IS 'Surrogate key for SCD Type 2';
COMMENT ON COLUMN BANKING_DW.DIM_CUSTOMER.CUSTOMER_ID IS 'Natural key from source system';
COMMENT ON COLUMN BANKING_DW.DIM_CUSTOMER.KYC_STATUS IS 'Know Your Customer verification status';
