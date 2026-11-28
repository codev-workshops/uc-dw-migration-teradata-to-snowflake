/**********************************************************************
 * OBJECT    : BANKING_DW.DIM_DATE
 * TYPE      : Table - static calendar dimension
 * FILE      : ddl/tables/05_dim_date.sql
 * SCHEMA    : BANKING_DW (retail banking data warehouse)
 *
 * PURPOSE
 *   Pre-populated calendar with week, month, quarter, half-year, calendar and
 *   fiscal attributes, Norwegian public holidays and business-day, month-end,
 *   quarter-end and year-end flags.
 *   Grain: one row per calendar day (static, expected 2000-01-01 to
 *   2029-12-31, see data/validation/expected_row_counts.csv).
 *
 * SOURCE OBJECTS (LOADED BY)
 *   - Generated calendar load (no generator in this repo)
 *
 * TARGET / DEPENDENT OBJECTS
 *   - FACT_TRANSACTION.DATE_KEY, VW_BRANCH_PERFORMANCE (joined on
 *     CALENDAR_DATE = SNAPSHOT_DATE)
 *
 * KEYS AND PHYSICAL DESIGN
 *   - Primary key : DATE_KEY (INTEGER, YYYYMMDD smart key)
 *   - UPI_DATE_KEY on DATE_KEY
 *   - Secondary indexes: IDX_CALENDAR_DATE, IDX_YEAR_MONTH
 *     (CALENDAR_YEAR, MONTH_NUM)
 *   - No partitioning
 *
 * PARAMETERS
 *   None (table DDL).
 *
 * KEY BUSINESS RULES
 *   - DATE_KEY = YYYYMMDD of CALENDAR_DATE
 *   - DAY_OF_WEEK: 1 = Monday ... 7 = Sunday (ISO)
 *   - QUARTER_NAME: Q1..Q4, HALF_YEAR: 1 or 2
 *   - IS_BUSINESS_DAY = not weekend and not a Norwegian holiday
 *   - Flags are BYTEINT 0/1
 *
 * TERADATA FEATURES REQUIRING SNOWFLAKE CONVERSION
 *   - CREATE SET TABLE -> CREATE TABLE
 *   - NO FALLBACK, NO BEFORE/AFTER JOURNAL, CHECKSUM, MERGEBLOCKRATIO -> remove
 *   - UNIQUE PRIMARY INDEX -> PRIMARY KEY (DATE_KEY), informational only
 *   - Secondary INDEX definitions -> remove
 *   - COMPRESS -> remove, DATE FORMAT -> DATE, BYTEINT -> NUMBER
 *   - COLLECT STATISTICS -> remove
 *   - Snowflake DAYOFWEEK depends on WEEK_START, use DAYOFWEEKISO to keep
 *     1 = Monday when regenerating the calendar
 **********************************************************************/

CREATE SET TABLE BANKING_DW.DIM_DATE, NO FALLBACK,
     NO BEFORE JOURNAL,
     NO AFTER JOURNAL,
     CHECKSUM = DEFAULT,
     DEFAULT MERGEBLOCKRATIO
(
    DATE_KEY            INTEGER          NOT NULL,   -- YYYYMMDD format
    CALENDAR_DATE       DATE FORMAT 'YYYY-MM-DD' NOT NULL,
    DAY_OF_WEEK         BYTEINT          NOT NULL,   -- 1=Monday, 7=Sunday
    DAY_NAME            VARCHAR(10)      NOT NULL,
    DAY_OF_MONTH        BYTEINT          NOT NULL,
    DAY_OF_YEAR         SMALLINT         NOT NULL,
    WEEK_OF_YEAR        BYTEINT          NOT NULL,
    ISO_WEEK            BYTEINT          NOT NULL,
    MONTH_NUM           BYTEINT          NOT NULL,
    MONTH_NAME          VARCHAR(15)      NOT NULL,
    MONTH_SHORT         CHAR(3)          NOT NULL,
    QUARTER_NUM         BYTEINT          NOT NULL COMPRESS (1, 2, 3, 4),
    QUARTER_NAME        CHAR(2)          NOT NULL,    -- Q1, Q2, Q3, Q4
    HALF_YEAR           BYTEINT          NOT NULL COMPRESS (1, 2),
    CALENDAR_YEAR       SMALLINT         NOT NULL,
    FISCAL_YEAR         SMALLINT         NOT NULL,
    FISCAL_QUARTER      BYTEINT          NOT NULL,
    IS_WEEKEND          BYTEINT          NOT NULL COMPRESS (0, 1),
    IS_NORWEGIAN_HOLIDAY BYTEINT         DEFAULT 0 COMPRESS (0, 1),
    HOLIDAY_NAME        VARCHAR(50)      COMPRESS '',
    IS_BUSINESS_DAY     BYTEINT          NOT NULL COMPRESS (0, 1),
    IS_MONTH_END        BYTEINT          NOT NULL COMPRESS (0, 1),
    IS_QUARTER_END      BYTEINT          NOT NULL COMPRESS (0, 1),
    IS_YEAR_END         BYTEINT          NOT NULL COMPRESS (0, 1),
    PRIOR_DAY_DATE      DATE FORMAT 'YYYY-MM-DD',
    NEXT_DAY_DATE       DATE FORMAT 'YYYY-MM-DD',
    SAME_DAY_PREV_YEAR  DATE FORMAT 'YYYY-MM-DD'
)
UNIQUE PRIMARY INDEX UPI_DATE_KEY (DATE_KEY)
INDEX IDX_CALENDAR_DATE (CALENDAR_DATE)
INDEX IDX_YEAR_MONTH (CALENDAR_YEAR, MONTH_NUM);

COLLECT STATISTICS COLUMN (DATE_KEY) ON BANKING_DW.DIM_DATE;
COLLECT STATISTICS COLUMN (CALENDAR_YEAR) ON BANKING_DW.DIM_DATE;
COLLECT STATISTICS COLUMN (IS_BUSINESS_DAY) ON BANKING_DW.DIM_DATE;

COMMENT ON TABLE BANKING_DW.DIM_DATE IS 'Calendar dimension with Norwegian holidays and fiscal year alignment';
