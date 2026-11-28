/**********************************************************************
 * OBJECT    : BANKING_DW.DIM_PRODUCT
 * TYPE      : Table - SCD Type 1 product dimension
 * FILE      : ddl/tables/03_dim_product.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Catalog of banking products (deposits, lending, cards, investment,
 *   insurance, payments) with pricing attributes (base rate, balance limits,
 *   fee structure) and regulatory classification.
 *   Grain: one row per product (SCD Type 1, overwritten in place).
 *
 * SOURCE OBJECTS (LOADED BY)
 *   - Product reference data (seed: data/seed/dim_product_sample.csv)
 *
 * TARGET / DEPENDENT OBJECTS
 *   - DIM_ACCOUNT.PRODUCT_ID, FACT_TRANSACTION.PRODUCT_ID,
 *     FACT_MONTHLY_ACCOUNT_SNAPSHOT.PRODUCT_ID
 *
 * KEYS AND PHYSICAL DESIGN
 *   - Primary key : PRODUCT_ID (natural key, no surrogate)
 *   - UPI_PRODUCT_ID on PRODUCT_ID
 *   - Secondary indexes: IDX_PROD_CODE (PRODUCT_CODE), IDX_PROD_CATEGORY
 *   - No partitioning
 *
 * PARAMETERS
 *   None (table DDL).
 *
 * KEY BUSINESS RULES
 *   - PRODUCT_CATEGORY: DEPOSITS, LENDING, CARDS, INVESTMENT, INSURANCE,
 *     PAYMENTS
 *   - FEE_STRUCTURE: FIXED, TIERED, NONE, PERCENTAGE
 *   - MIN_BALANCE and MONTHLY_FEE default 0
 *   - IS_REGULATED default 1, REGULATORY_CODE identifies the regulation
 *   - IS_ACTIVE default 1, DISCONTINUE_DATE set when retired
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - CREATE SET TABLE -> CREATE TABLE (dedupe in the load)
 *   - NO FALLBACK, NO BEFORE/AFTER JOURNAL, CHECKSUM, MERGEBLOCKRATIO -> remove
 *   - UNIQUE PRIMARY INDEX -> PRIMARY KEY (PRODUCT_ID), informational only
 *   - Secondary INDEX definitions -> remove
 *   - COMPRESS -> remove, DATE FORMAT -> DATE, BYTEINT -> NUMBER
 *   - NOT CASESPECIFIC -> COLLATE 'en-ci' or UPPER()/LOWER()
 *   - COLLECT STATISTICS -> remove
 **********************************************************************/

CREATE SET TABLE BANKING_DW.DIM_PRODUCT, NO FALLBACK,
     NO BEFORE JOURNAL,
     NO AFTER JOURNAL,
     CHECKSUM = DEFAULT,
     DEFAULT MERGEBLOCKRATIO
(
    PRODUCT_ID          INTEGER          NOT NULL,
    PRODUCT_CODE        VARCHAR(20)      NOT NULL,
    PRODUCT_NAME        VARCHAR(100)     NOT CASESPECIFIC NOT NULL,
    PRODUCT_CATEGORY    VARCHAR(30)      NOT CASESPECIFIC NOT NULL
                                         COMPRESS ('DEPOSITS', 'LENDING', 'CARDS', 'INVESTMENT',
                                                   'INSURANCE', 'PAYMENTS'),
    PRODUCT_SUBCATEGORY VARCHAR(50)      NOT CASESPECIFIC,
    BASE_INTEREST_RATE  DECIMAL(7,4),
    MIN_BALANCE         DECIMAL(15,2)    DEFAULT 0,
    MAX_BALANCE         DECIMAL(15,2),
    FEE_STRUCTURE       VARCHAR(20)      COMPRESS ('FIXED', 'TIERED', 'NONE', 'PERCENTAGE'),
    MONTHLY_FEE         DECIMAL(10,2)    DEFAULT 0 COMPRESS 0,
    IS_REGULATED        BYTEINT          DEFAULT 1 COMPRESS (0, 1),
    REGULATORY_CODE     VARCHAR(20),
    LAUNCH_DATE         DATE FORMAT 'YYYY-MM-DD',
    DISCONTINUE_DATE    DATE FORMAT 'YYYY-MM-DD',
    IS_ACTIVE           BYTEINT          DEFAULT 1 COMPRESS (0, 1),
    ETL_BATCH_ID        BIGINT,
    ETL_INSERT_TS       TIMESTAMP(0)     DEFAULT CURRENT_TIMESTAMP(0)
)
UNIQUE PRIMARY INDEX UPI_PRODUCT_ID (PRODUCT_ID)
INDEX IDX_PROD_CODE (PRODUCT_CODE)
INDEX IDX_PROD_CATEGORY (PRODUCT_CATEGORY);

COLLECT STATISTICS COLUMN (PRODUCT_ID) ON BANKING_DW.DIM_PRODUCT;
COLLECT STATISTICS COLUMN (PRODUCT_CATEGORY) ON BANKING_DW.DIM_PRODUCT;

COMMENT ON TABLE BANKING_DW.DIM_PRODUCT IS 'Banking product catalog dimension';
