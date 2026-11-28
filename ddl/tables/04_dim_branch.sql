/**********************************************************************
 * OBJECT    : BANKING_DW.DIM_BRANCH
 * TYPE      : Table - SCD Type 1 branch dimension
 * FILE      : ddl/tables/04_dim_branch.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Branch and service-location dimension with the Norwegian geographic
 *   hierarchy (city -> county -> region), coordinates, manager and staffing.
 *   Grain: one row per branch (SCD Type 1).
 *
 * SOURCE OBJECTS (LOADED BY)
 *   - Branch reference data (seed: data/seed/dim_branch_sample.csv)
 *
 * TARGET / DEPENDENT OBJECTS
 *   - DIM_ACCOUNT.BRANCH_ID, FACT_TRANSACTION.BRANCH_ID,
 *     FACT_MONTHLY_ACCOUNT_SNAPSHOT.BRANCH_ID
 *   - VW_BRANCH_PERFORMANCE, VW_REGULATORY_LARGE_TRANSACTIONS
 *
 * KEYS AND PHYSICAL DESIGN
 *   - Primary key : BRANCH_ID (natural key), alternate code BRANCH_CODE
 *   - UPI_BRANCH_ID on BRANCH_ID
 *   - Secondary indexes: IDX_BRANCH_CODE, IDX_BRANCH_REGION
 *   - No partitioning
 *
 * PARAMETERS
 *   None (table DDL).
 *
 * KEY BUSINESS RULES
 *   - BRANCH_TYPE: FULL_SERVICE, DIGITAL, KIOSK, REGIONAL_HQ
 *   - REGION: OSTLANDET, VESTLANDET, SORLANDET, TRONDELAG, NORD-NORGE
 *   - COUNTRY_CODE defaults to 'NOR'
 *   - IS_ACTIVE default 1 (VW_BRANCH_PERFORMANCE reports active only)
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - CREATE SET TABLE -> CREATE TABLE
 *   - NO FALLBACK, NO BEFORE/AFTER JOURNAL, CHECKSUM, MERGEBLOCKRATIO -> remove
 *   - UNIQUE PRIMARY INDEX -> PRIMARY KEY (BRANCH_ID), informational only
 *   - Secondary INDEX definitions -> remove
 *   - COMPRESS -> remove, DATE FORMAT -> DATE, BYTEINT -> NUMBER
 *   - NOT CASESPECIFIC -> COLLATE 'en-ci' or UPPER()/LOWER()
 *   - COLLECT STATISTICS -> remove
 **********************************************************************/

CREATE SET TABLE BANKING_DW.DIM_BRANCH, NO FALLBACK,
     NO BEFORE JOURNAL,
     NO AFTER JOURNAL,
     CHECKSUM = DEFAULT,
     DEFAULT MERGEBLOCKRATIO
(
    BRANCH_ID           INTEGER          NOT NULL,
    BRANCH_CODE         CHAR(6)          NOT NULL,
    BRANCH_NAME         VARCHAR(100)     NOT CASESPECIFIC NOT NULL,
    BRANCH_TYPE         VARCHAR(20)      NOT CASESPECIFIC
                                         COMPRESS ('FULL_SERVICE', 'DIGITAL', 'KIOSK', 'REGIONAL_HQ'),
    ADDRESS_LINE_1      VARCHAR(100)     NOT CASESPECIFIC,
    CITY                VARCHAR(50)      NOT CASESPECIFIC,
    COUNTY              VARCHAR(50)      NOT CASESPECIFIC,
    REGION              VARCHAR(50)      NOT CASESPECIFIC
                                         COMPRESS ('OSTLANDET', 'VESTLANDET', 'SORLANDET',
                                                   'TRONDELAG', 'NORD-NORGE'),
    POSTAL_CODE         VARCHAR(10),
    COUNTRY_CODE        CHAR(3)          DEFAULT 'NOR',
    LATITUDE            DECIMAL(10,7),
    LONGITUDE           DECIMAL(10,7),
    MANAGER_ID          INTEGER,
    OPENING_DATE        DATE FORMAT 'YYYY-MM-DD',
    CLOSING_DATE        DATE FORMAT 'YYYY-MM-DD',
    IS_ACTIVE           BYTEINT          DEFAULT 1 COMPRESS (0, 1),
    EMPLOYEE_COUNT      SMALLINT         COMPRESS 0,
    ETL_BATCH_ID        BIGINT,
    ETL_INSERT_TS       TIMESTAMP(0)     DEFAULT CURRENT_TIMESTAMP(0)
)
UNIQUE PRIMARY INDEX UPI_BRANCH_ID (BRANCH_ID)
INDEX IDX_BRANCH_CODE (BRANCH_CODE)
INDEX IDX_BRANCH_REGION (REGION);

COLLECT STATISTICS COLUMN (BRANCH_ID) ON BANKING_DW.DIM_BRANCH;
COLLECT STATISTICS COLUMN (REGION) ON BANKING_DW.DIM_BRANCH;

COMMENT ON TABLE BANKING_DW.DIM_BRANCH IS 'Branch dimension with Norwegian regional hierarchy';
