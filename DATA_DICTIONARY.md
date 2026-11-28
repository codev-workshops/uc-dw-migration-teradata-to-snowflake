# BANKING_DW Data Dictionary

This is the reference for every object in the Teradata `BANKING_DW` schema, the source of the Teradata → Snowflake migration lab. Everything here is derived from the DDL/DML in [`ddl/`](ddl) and [`dml/`](dml). See also [`schemas/er_diagram.md`](schemas/er_diagram.md) for the ER diagram and [`docs/teradata_features_reference.md`](docs/teradata_features_reference.md) for the general feature mapping.

## Contents

1. [Overview](#overview)
2. [Object inventory](#object-inventory)
3. [Keys and relationships](#keys-and-relationships)
4. [Tables](#tables)
5. [Views](#views)
6. [Macros](#macros)
7. [Stored procedures](#stored-procedures)
8. [Referenced objects not defined in this repo](#referenced-objects-not-defined-in-this-repo)
9. [Cross-cutting Teradata → Snowflake conversion notes](#cross-cutting-teradata--snowflake-conversion-notes)
10. [Migration observations](#migration-observations)

## Overview

`BANKING_DW` is a **star-schema** analytics warehouse for a Norwegian **retail bank**. It covers customers (with KYC and risk attributes), their accounts, banking products, branches across five Norwegian regions, and every posted transaction. The warehouse supports:

- **Customer analytics**: the Customer 360 view and transaction history look-ups.
- **Regulatory and compliance reporting**: the large/suspicious transaction view and Anti-Money-Laundering (AML) screening.
- **Finance and branch performance**: month-end account snapshots, branch KPIs and daily balance reconciliation.

The base currency is **NOK**, and the default country is **NOR**. The schema has two fact tables, `FACT_TRANSACTION` (transaction grain) and `FACT_MONTHLY_ACCOUNT_SNAPSHOT` (periodic snapshot grain). Five dimensions surround them: two are SCD Type 2 (customer, account), two are Type 1 (product, branch) and one is static (date).

The daily batch ([`dml/scripts/bteq_daily_load.btq`](dml/scripts/bteq_daily_load.btq)) runs in this order:

1. Run `SP_CUSTOMER_SCD2`.
2. Run `SP_LOAD_DAILY_TRANSACTIONS`.
3. Run the `DAILY_BALANCE_CHECK` macro.

The daily batch does not call the monthly extract. [`dml/scripts/bteq_extract_report.btq`](dml/scripts/bteq_extract_report.btq) is a separate script. It always exports the last month of `VW_REGULATORY_LARGE_TRANSACTIONS`. Only when that export returns rows does it go on to export `VW_BRANCH_PERFORMANCE` and run `AML_SCREENING`; otherwise it jumps to `NODATA`.

### Conventions

| Convention | Meaning |
|---|---|
| `*_KEY` | Warehouse surrogate key (`BIGINT` identity, or `INTEGER` smart key for dates) |
| `*_ID` | Natural/business key from a source system |
| `IS_*` | `BYTEINT` flag, 1 = true, 0 = false |
| `EFFECTIVE_FROM` / `EFFECTIVE_TO` / `CURRENT_FLAG` | SCD Type 2 versioning. The open version has `EFFECTIVE_TO = 9999-12-31 23:59:59` and `CURRENT_FLAG = 'Y'` |
| `ETL_BATCH_ID` / `ETL_INSERT_TS` / `ETL_UPDATE_TS` | ETL audit columns |
| `BASE_CURRENCY_*` | Amount converted to NOK |
| Null column below | `N` = declared `NOT NULL`, `Y` = nullable |

## Object inventory

| Object | Type | File | Grain / output |
|---|---|---|---|
| `DIM_CUSTOMER` | Table, SCD2 dimension | [`ddl/tables/01_dim_customer.sql`](ddl/tables/01_dim_customer.sql) | Customer version |
| `DIM_ACCOUNT` | Table, SCD2 dimension | [`ddl/tables/02_dim_account.sql`](ddl/tables/02_dim_account.sql) | Account version |
| `DIM_PRODUCT` | Table, SCD1 dimension | [`ddl/tables/03_dim_product.sql`](ddl/tables/03_dim_product.sql) | Product |
| `DIM_BRANCH` | Table, SCD1 dimension | [`ddl/tables/04_dim_branch.sql`](ddl/tables/04_dim_branch.sql) | Branch |
| `DIM_DATE` | Table, static dimension | [`ddl/tables/05_dim_date.sql`](ddl/tables/05_dim_date.sql) | Calendar day |
| `FACT_TRANSACTION` | Table, transaction fact | [`ddl/tables/06_fact_transaction.sql`](ddl/tables/06_fact_transaction.sql) | Transaction |
| `FACT_MONTHLY_ACCOUNT_SNAPSHOT` | Table, periodic snapshot fact | [`ddl/tables/07_fact_monthly_snapshot.sql`](ddl/tables/07_fact_monthly_snapshot.sql) | Account × month |
| `VW_CUSTOMER_360` | View | [`ddl/views/01_vw_customer_360.sql`](ddl/views/01_vw_customer_360.sql) | Current active customer |
| `VW_REGULATORY_LARGE_TRANSACTIONS` | View | [`ddl/views/02_vw_regulatory_large_transactions.sql`](ddl/views/02_vw_regulatory_large_transactions.sql) | Reportable transaction |
| `VW_BRANCH_PERFORMANCE` | View | [`ddl/views/03_vw_branch_performance.sql`](ddl/views/03_vw_branch_performance.sql) | Branch × month |
| `AML_SCREENING` | Macro | [`dml/macros/macro_aml_screening.sql`](dml/macros/macro_aml_screening.sql) | 3 result sets |
| `CUSTOMER_TXN_HISTORY` | Macro | [`dml/macros/macro_customer_txn_history.sql`](dml/macros/macro_customer_txn_history.sql) | 1 result set |
| `DAILY_BALANCE_CHECK` | Macro | [`dml/macros/macro_daily_balance_check.sql`](dml/macros/macro_daily_balance_check.sql) | 2 result sets |
| `SP_CUSTOMER_SCD2` | Stored procedure | [`dml/stored_procedures/sp_customer_scd2.sql`](dml/stored_procedures/sp_customer_scd2.sql) | Writes `DIM_CUSTOMER` |
| `SP_LOAD_DAILY_TRANSACTIONS` | Stored procedure | [`dml/stored_procedures/sp_load_daily_transactions.sql`](dml/stored_procedures/sp_load_daily_transactions.sql) | Writes `FACT_TRANSACTION` |
| `SP_MONTHLY_SNAPSHOT` | Stored procedure | [`dml/stored_procedures/sp_monthly_snapshot.sql`](dml/stored_procedures/sp_monthly_snapshot.sql) | Writes `FACT_MONTHLY_ACCOUNT_SNAPSHOT` |

## Keys and relationships

This section expands the ER diagram in [`schemas/er_diagram.md`](schemas/er_diagram.md). No foreign keys are declared in the DDL, so the relationships below are **logical**. `SP_LOAD_DAILY_TRANSACTIONS` resolves `ACCOUNT_KEY`/`CUSTOMER_KEY` through inner joins to the current dimension rows. It copies `PRODUCT_ID`/`BRANCH_ID` and derives `DATE_KEY` without checking that they exist in `DIM_PRODUCT`, `DIM_BRANCH` or `DIM_DATE`.

### Surrogate and natural keys

| Entity | Surrogate key | Natural key | Notes |
|---|---|---|---|
| Customer | `CUSTOMER_KEY` (identity, one per SCD2 version) | `CUSTOMER_ID` | A customer has many `CUSTOMER_KEY`s over time; exactly one has `CURRENT_FLAG = 'Y'` |
| Account | `ACCOUNT_KEY` (identity, one per SCD2 version) | `ACCOUNT_ID` | Same SCD2 pattern |
| Product | none | `PRODUCT_ID` | Type 1, natural key used directly |
| Branch | none | `BRANCH_ID` (alt. `BRANCH_CODE`) | Type 1, natural key used directly |
| Date | `DATE_KEY` (YYYYMMDD smart key) | `CALENDAR_DATE` | Static |
| Transaction | none | `TRANSACTION_ID` | Not declared unique |
| Monthly snapshot | none | (`ACCOUNT_KEY`, `SNAPSHOT_MONTH_KEY`) | Maintained unique by MERGE |

### Relationships

| From (child) | Column(s) | To (parent) | Cardinality | Join note |
|---|---|---|---|---|
| `FACT_TRANSACTION` | `CUSTOMER_KEY` | `DIM_CUSTOMER.CUSTOMER_KEY` | N:1 | Points at the customer version current at load time |
| `FACT_TRANSACTION` | `ACCOUNT_KEY` | `DIM_ACCOUNT.ACCOUNT_KEY` | N:1 | Points at the account version current at load time |
| `FACT_TRANSACTION` | `PRODUCT_ID` | `DIM_PRODUCT.PRODUCT_ID` | N:1 | Copied from the account at load |
| `FACT_TRANSACTION` | `BRANCH_ID` | `DIM_BRANCH.BRANCH_ID` | N:1 (optional) | Copied from the account at load |
| `FACT_TRANSACTION` | `DATE_KEY` | `DIM_DATE.DATE_KEY` | N:1 | YYYYMMDD of `TRANSACTION_DATE` |
| `FACT_MONTHLY_ACCOUNT_SNAPSHOT` | `ACCOUNT_KEY` | `DIM_ACCOUNT.ACCOUNT_KEY` | N:1 | |
| `FACT_MONTHLY_ACCOUNT_SNAPSHOT` | `CUSTOMER_KEY` | `DIM_CUSTOMER.CUSTOMER_KEY` | N:1 | |
| `FACT_MONTHLY_ACCOUNT_SNAPSHOT` | `PRODUCT_ID` | `DIM_PRODUCT.PRODUCT_ID` | N:1 | |
| `FACT_MONTHLY_ACCOUNT_SNAPSHOT` | `BRANCH_ID` | `DIM_BRANCH.BRANCH_ID` | N:1 (optional) | |
| `FACT_MONTHLY_ACCOUNT_SNAPSHOT` | `SNAPSHOT_DATE` | `DIM_DATE.CALENDAR_DATE` | N:1 | Joined on date, not `DATE_KEY` |
| `DIM_ACCOUNT` | `CUSTOMER_ID` | `DIM_CUSTOMER.CUSTOMER_ID` | N:1 (natural key) | Filter `DIM_CUSTOMER.CURRENT_FLAG = 'Y'` to avoid fan-out |
| `DIM_ACCOUNT` | `PRODUCT_ID` | `DIM_PRODUCT.PRODUCT_ID` | N:1 | |
| `DIM_ACCOUNT` | `BRANCH_ID` | `DIM_BRANCH.BRANCH_ID` | N:1 (optional) | |

Because facts reference **version** surrogate keys, two joins behave differently. A join from a fact to `DIM_CUSTOMER` on `CUSTOMER_KEY` with `CURRENT_FLAG = 'Y'` (as the views and macros do) returns only transactions recorded against the current version. A join through `CUSTOMER_ID` returns the full history. The same applies to accounts.

## Tables

### DIM_CUSTOMER

Source: [`ddl/tables/01_dim_customer.sql`](ddl/tables/01_dim_customer.sql)

Customer master: demographics, contact details, segment, risk score, credit rating and KYC status. Feeds Customer 360, AML screening and regulatory reporting.

| Property | Value |
|---|---|
| Grain | One row per customer **version** |
| SCD type | Type 2 (loaded by `SP_CUSTOMER_SCD2`) |
| Table kind | `SET`, `NO FALLBACK` |
| Primary index | `UNIQUE PRIMARY INDEX UPI_CUSTOMER_KEY (CUSTOMER_KEY)` |
| Secondary indexes | `NUPI_CUSTOMER_ID (CUSTOMER_ID)`, `IDX_CUST_SEGMENT (CUSTOMER_SEGMENT)`, `IDX_CUST_COUNTRY (COUNTRY_CODE)` (all `INDEX` = non-unique secondary indexes, despite the `NUPI_` name) |
| Partitioning (PPI) | `RANGE_N(ONBOARDING_DATE BETWEEN 2000-01-01 AND 2030-12-31 EACH INTERVAL '1' YEAR)` |
| Statistics collected | CUSTOMER_ID, CUSTOMER_SEGMENT, COUNTRY_CODE, IS_ACTIVE |
| Columns | 28 |

| # | Column | Type | Null | Teradata attributes | Description |
|---|---|---|---|---|---|
| 1 | `CUSTOMER_ID` | `INTEGER` | N |  | Natural key from the source customer system; repeats across SCD2 versions |
| 2 | `CUSTOMER_KEY` | `BIGINT` | N | `GENERATED ALWAYS AS IDENTITY (START WITH 1 INCREMENT BY 1)` | Surrogate key, one value per customer version (SCD2) |
| 3 | `FIRST_NAME` | `VARCHAR(50)` | N | `NOT CASESPECIFIC` | Given name |
| 4 | `LAST_NAME` | `VARCHAR(50)` | N | `NOT CASESPECIFIC` | Family name |
| 5 | `DATE_OF_BIRTH` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Date of birth |
| 6 | `GENDER` | `CHAR(1)` | Y | `COMPRESS ('M', 'F', 'O')` | M, F, O |
| 7 | `MARITAL_STATUS` | `CHAR(1)` | Y | `COMPRESS ('S', 'M', 'D', 'W')` | S single, M married, D divorced, W widowed (SCD2-tracked) |
| 8 | `EMAIL_ADDRESS` | `VARCHAR(100)` | Y | `NOT CASESPECIFIC` | E-mail (SCD2-tracked) |
| 9 | `PHONE_NUMBER` | `VARCHAR(20)` | Y |  | Phone (SCD2-tracked) |
| 10 | `ADDRESS_LINE_1` | `VARCHAR(100)` | Y | `NOT CASESPECIFIC` | Street address line 1 (SCD2-tracked) |
| 11 | `ADDRESS_LINE_2` | `VARCHAR(100)` | Y | `NOT CASESPECIFIC COMPRESS ''` | Street address line 2 |
| 12 | `CITY` | `VARCHAR(50)` | Y | `NOT CASESPECIFIC` | City (SCD2-tracked) |
| 13 | `STATE_PROVINCE` | `VARCHAR(50)` | Y | `NOT CASESPECIFIC` | County / state (SCD2-tracked) |
| 14 | `POSTAL_CODE` | `VARCHAR(10)` | Y |  | Postal code (SCD2-tracked) |
| 15 | `COUNTRY_CODE` | `CHAR(3)` | Y | `NOT CASESPECIFIC DEFAULT 'NOR'` | ISO 3166 alpha-3 country, default NOR |
| 16 | `CUSTOMER_SEGMENT` | `VARCHAR(20)` | Y | `NOT CASESPECIFIC COMPRESS ('RETAIL', 'PREMIUM', 'PRIVATE', 'CORPORATE')` | RETAIL, PREMIUM, PRIVATE, CORPORATE (SCD2-tracked) |
| 17 | `RISK_SCORE` | `DECIMAL(5,2)` | Y |  | Customer risk score (SCD2-tracked) |
| 18 | `CREDIT_RATING` | `CHAR(3)` | Y | `COMPRESS ('AAA', 'AA', 'A', 'BBB', 'BB', 'B', 'CCC')` | AAA, AA, A, BBB, BB, B, CCC (SCD2-tracked) |
| 19 | `KYC_STATUS` | `VARCHAR(15)` | Y | `NOT CASESPECIFIC DEFAULT 'PENDING' COMPRESS ('VERIFIED', 'PENDING', 'REVIEW', 'EXPIRED')` | Know Your Customer status: VERIFIED, PENDING, REVIEW, EXPIRED (SCD2-tracked) |
| 20 | `ONBOARDING_DATE` | `DATE` | N | `FORMAT 'YYYY-MM-DD'` | Date the customer relationship started; PPI column; used by AML new-customer rule |
| 21 | `LAST_REVIEW_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Last KYC/profile review date (set to load date on each new version) |
| 22 | `IS_ACTIVE` | `BYTEINT` | Y | `DEFAULT 1 COMPRESS (0, 1)` | Active flag: 1 active, 0 inactive |
| 23 | `EFFECTIVE_FROM` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | SCD2 version start timestamp |
| 24 | `EFFECTIVE_TO` | `TIMESTAMP(0)` | Y | `DEFAULT TIMESTAMP '9999-12-31 23:59:59'` | SCD2 version end timestamp; `9999-12-31 23:59:59` = open/current |
| 25 | `CURRENT_FLAG` | `CHAR(1)` | Y | `DEFAULT 'Y' COMPRESS ('Y', 'N')` | SCD2 current-version flag: `Y` current, `N` expired |
| 26 | `ETL_BATCH_ID` | `BIGINT` | Y |  | ETL batch that last inserted/updated the row |
| 27 | `ETL_INSERT_TS` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | Timestamp the row was inserted by ETL |
| 28 | `ETL_UPDATE_TS` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | Timestamp the row was last updated by ETL |

**Snowflake conversion notes**

- `CREATE SET TABLE` → `CREATE TABLE`; Snowflake does not drop duplicate rows, so the SCD2 load must enforce one current row per `CUSTOMER_ID`.
- `GENERATED ALWAYS AS IDENTITY` → `CUSTOMER_KEY NUMBER IDENTITY(1,1)` (or `AUTOINCREMENT`). Identity values are not guaranteed gap-free, and Snowflake allows explicit inserts. To keep keys stable during history migration, load existing `CUSTOMER_KEY` values explicitly and start the identity above `MAX(CUSTOMER_KEY)`.
- UPI → `PRIMARY KEY (CUSTOMER_KEY)`. It is informational only, so enforce uniqueness in the load. Drop the secondary indexes. Optionally use `CLUSTER BY (ONBOARDING_DATE)`, though it is rarely needed at dimension size.
- `NOT CASESPECIFIC` name, address and code columns → `COLLATE 'en-ci'` or `UPPER()` on both sides of comparisons. Otherwise joins and filters like `KYC_STATUS = 'verified'` change behaviour.
- Drop `COMPRESS` and `FORMAT`. `BYTEINT` → `NUMBER(3,0)` or `BOOLEAN`. `TIMESTAMP(0)` → `TIMESTAMP_NTZ(0)`.
- Teradata only allows a unique PI on a partitioned table if the PI includes the partitioning column (`ONBOARDING_DATE`). As written, the UPI + PPI combination would be rejected by Teradata. This does not matter for the Snowflake target.

### DIM_ACCOUNT

Source: [`ddl/tables/02_dim_account.sql`](ddl/tables/02_dim_account.sql)

Accounts held by customers (deposit, lending, card, investment) with currency, status, rates, limits, branch, product and relationship manager.

| Property | Value |
|---|---|
| Grain | One row per account **version** |
| SCD type | Type 2 for status and rate changes (per table comment; no SCD loader for this table in the repo) |
| Table kind | `MULTISET`, `NO FALLBACK` |
| Primary index | `UNIQUE PRIMARY INDEX UPI_ACCOUNT_KEY (ACCOUNT_KEY)` (single column) |
| Secondary indexes | `NUPI_ACCOUNT_ID (ACCOUNT_ID)`, `IDX_ACCT_CUSTOMER (CUSTOMER_ID)`, `IDX_ACCT_TYPE (ACCOUNT_TYPE)`, `IDX_ACCT_BRANCH (BRANCH_ID)` |
| Partitioning (PPI) | `RANGE_N(OPENING_DATE BETWEEN 2000-01-01 AND 2030-12-31 EACH INTERVAL '1' YEAR)` |
| Statistics collected | ACCOUNT_ID, CUSTOMER_ID, ACCOUNT_TYPE, ACCOUNT_STATUS, BRANCH_ID |
| Columns | 23 |

| # | Column | Type | Null | Teradata attributes | Description |
|---|---|---|---|---|---|
| 1 | `ACCOUNT_KEY` | `BIGINT` | N | `GENERATED ALWAYS AS IDENTITY (START WITH 1 INCREMENT BY 1)` | Surrogate key, one value per account version (SCD2) |
| 2 | `ACCOUNT_ID` | `VARCHAR(20)` | N |  | Natural account number from the core banking system |
| 3 | `CUSTOMER_ID` | `INTEGER` | N |  | Owning customer (natural key, joins to `DIM_CUSTOMER.CUSTOMER_ID`) |
| 4 | `ACCOUNT_TYPE` | `VARCHAR(20)` | N | `NOT CASESPECIFIC COMPRESS ('CHECKING', 'SAVINGS', 'LOAN', 'CREDIT_CARD', 'MORTGAGE', 'DEPOSIT', 'INVESTMENT')` | CHECKING, SAVINGS, LOAN, CREDIT_CARD, MORTGAGE, DEPOSIT, INVESTMENT |
| 5 | `ACCOUNT_SUBTYPE` | `VARCHAR(30)` | Y | `NOT CASESPECIFIC COMPRESS ('PERSONAL', 'BUSINESS', 'JOINT', 'TRUST')` | PERSONAL, BUSINESS, JOINT, TRUST |
| 6 | `CURRENCY_CODE` | `CHAR(3)` | Y | `NOT CASESPECIFIC DEFAULT 'NOK' COMPRESS ('NOK', 'EUR', 'USD', 'GBP', 'SEK', 'DKK')` | Account currency, default NOK |
| 7 | `OPENING_DATE` | `DATE` | N | `FORMAT 'YYYY-MM-DD'` | Account opening date; PPI column |
| 8 | `CLOSING_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Date closed (NULL while open) |
| 9 | `ACCOUNT_STATUS` | `VARCHAR(15)` | Y | `NOT CASESPECIFIC DEFAULT 'ACTIVE' COMPRESS ('ACTIVE', 'DORMANT', 'CLOSED', 'FROZEN', 'SUSPENDED')` | ACTIVE, DORMANT, CLOSED, FROZEN, SUSPENDED |
| 10 | `INTEREST_RATE` | `DECIMAL(7,4)` | Y |  | Current account interest rate |
| 11 | `CREDIT_LIMIT` | `DECIMAL(15,2)` | Y | `COMPRESS 0` | Credit limit (cards/credit lines) |
| 12 | `OVERDRAFT_LIMIT` | `DECIMAL(15,2)` | Y | `DEFAULT 0` | Authorised overdraft limit |
| 13 | `BRANCH_ID` | `INTEGER` | Y |  | Servicing branch (FK to `DIM_BRANCH`) |
| 14 | `RELATIONSHIP_MGR_ID` | `INTEGER` | Y | `COMPRESS 0` | Relationship manager employee id (0/NULL = none) |
| 15 | `PRODUCT_ID` | `INTEGER` | N |  | Product (FK to `DIM_PRODUCT.PRODUCT_ID`) |
| 16 | `IS_JOINT_ACCOUNT` | `BYTEINT` | Y | `DEFAULT 0 COMPRESS (0, 1)` | 1 = joint account |
| 17 | `TAX_REPORTING_FLAG` | `BYTEINT` | Y | `DEFAULT 1 COMPRESS (0, 1)` | 1 = included in tax reporting |
| 18 | `EFFECTIVE_FROM` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | SCD2 version start timestamp |
| 19 | `EFFECTIVE_TO` | `TIMESTAMP(0)` | Y | `DEFAULT TIMESTAMP '9999-12-31 23:59:59'` | SCD2 version end timestamp; `9999-12-31 23:59:59` = open/current |
| 20 | `CURRENT_FLAG` | `CHAR(1)` | Y | `DEFAULT 'Y' COMPRESS ('Y', 'N')` | SCD2 current-version flag: `Y` current, `N` expired |
| 21 | `ETL_BATCH_ID` | `BIGINT` | Y |  | ETL batch that last inserted/updated the row |
| 22 | `ETL_INSERT_TS` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | Timestamp the row was inserted by ETL |
| 23 | `ETL_UPDATE_TS` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | Timestamp the row was last updated by ETL |

**Snowflake conversion notes**

- `MULTISET` → `CREATE TABLE`. Identity, PK, index, `COMPRESS`/`FORMAT` and `NOT CASESPECIFIC` handling is the same as `DIM_CUSTOMER`.
- There is no `CUSTOMER_KEY` column. Customers are linked via the natural key `CUSTOMER_ID`, so a join must add `CURRENT_FLAG = 'Y'` on `DIM_CUSTOMER` to avoid fan-out across customer versions.
- The UPI + PPI combination has the same Teradata restriction noted for `DIM_CUSTOMER`.

### DIM_PRODUCT

Source: [`ddl/tables/03_dim_product.sql`](ddl/tables/03_dim_product.sql)

Banking product catalog with pricing (base rate, balance limits, fees) and regulatory classification.

| Property | Value |
|---|---|
| Grain | One row per product |
| SCD type | Type 1 |
| Table kind | `SET`, `NO FALLBACK` |
| Primary index | `UNIQUE PRIMARY INDEX UPI_PRODUCT_ID (PRODUCT_ID)` |
| Secondary indexes | `IDX_PROD_CODE (PRODUCT_CODE)`, `IDX_PROD_CATEGORY (PRODUCT_CATEGORY)` |
| Partitioning (PPI) | None |
| Statistics collected | PRODUCT_ID, PRODUCT_CATEGORY |
| Columns | 17 |

| # | Column | Type | Null | Teradata attributes | Description |
|---|---|---|---|---|---|
| 1 | `PRODUCT_ID` | `INTEGER` | N |  | Product identifier (PK) |
| 2 | `PRODUCT_CODE` | `VARCHAR(20)` | N |  | Business product code |
| 3 | `PRODUCT_NAME` | `VARCHAR(100)` | N | `NOT CASESPECIFIC` | Product name |
| 4 | `PRODUCT_CATEGORY` | `VARCHAR(30)` | N | `NOT CASESPECIFIC COMPRESS ('DEPOSITS', 'LENDING', 'CARDS', 'INVESTMENT', 'INSURANCE', 'PAYMENTS')` | DEPOSITS, LENDING, CARDS, INVESTMENT, INSURANCE, PAYMENTS |
| 5 | `PRODUCT_SUBCATEGORY` | `VARCHAR(50)` | Y | `NOT CASESPECIFIC` | Free-text subcategory |
| 6 | `BASE_INTEREST_RATE` | `DECIMAL(7,4)` | Y |  | Standard interest rate |
| 7 | `MIN_BALANCE` | `DECIMAL(15,2)` | Y | `DEFAULT 0` | Minimum balance |
| 8 | `MAX_BALANCE` | `DECIMAL(15,2)` | Y |  | Maximum balance |
| 9 | `FEE_STRUCTURE` | `VARCHAR(20)` | Y | `COMPRESS ('FIXED', 'TIERED', 'NONE', 'PERCENTAGE')` | FIXED, TIERED, NONE, PERCENTAGE |
| 10 | `MONTHLY_FEE` | `DECIMAL(10,2)` | Y | `DEFAULT 0 COMPRESS 0` | Monthly fee |
| 11 | `IS_REGULATED` | `BYTEINT` | Y | `DEFAULT 1 COMPRESS (0, 1)` | 1 = regulated product |
| 12 | `REGULATORY_CODE` | `VARCHAR(20)` | Y |  | Regulatory classification code |
| 13 | `LAUNCH_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Launch date |
| 14 | `DISCONTINUE_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Retirement date |
| 15 | `IS_ACTIVE` | `BYTEINT` | Y | `DEFAULT 1 COMPRESS (0, 1)` | Active flag: 1 active, 0 inactive |
| 16 | `ETL_BATCH_ID` | `BIGINT` | Y |  | ETL batch that last inserted/updated the row |
| 17 | `ETL_INSERT_TS` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | Timestamp the row was inserted by ETL |

**Snowflake conversion notes**

- Converts to a plain `CREATE TABLE` with `PRIMARY KEY (PRODUCT_ID)`. Drop the indexes, `COMPRESS` and `FORMAT`. Handle `NOT CASESPECIFIC` columns as for `DIM_CUSTOMER`.

### DIM_BRANCH

Source: [`ddl/tables/04_dim_branch.sql`](ddl/tables/04_dim_branch.sql)

Branch and service locations with the Norwegian geographic hierarchy (city → county → region), coordinates, manager and headcount.

| Property | Value |
|---|---|
| Grain | One row per branch |
| SCD type | Type 1 |
| Table kind | `SET`, `NO FALLBACK` |
| Primary index | `UNIQUE PRIMARY INDEX UPI_BRANCH_ID (BRANCH_ID)` |
| Secondary indexes | `IDX_BRANCH_CODE (BRANCH_CODE)`, `IDX_BRANCH_REGION (REGION)` |
| Partitioning (PPI) | None |
| Statistics collected | BRANCH_ID, REGION |
| Columns | 19 |

| # | Column | Type | Null | Teradata attributes | Description |
|---|---|---|---|---|---|
| 1 | `BRANCH_ID` | `INTEGER` | N |  | Branch identifier (PK) |
| 2 | `BRANCH_CODE` | `CHAR(6)` | N |  | 6-character branch code |
| 3 | `BRANCH_NAME` | `VARCHAR(100)` | N | `NOT CASESPECIFIC` | Branch name |
| 4 | `BRANCH_TYPE` | `VARCHAR(20)` | Y | `NOT CASESPECIFIC COMPRESS ('FULL_SERVICE', 'DIGITAL', 'KIOSK', 'REGIONAL_HQ')` | FULL_SERVICE, DIGITAL, KIOSK, REGIONAL_HQ |
| 5 | `ADDRESS_LINE_1` | `VARCHAR(100)` | Y | `NOT CASESPECIFIC` | Street address line 1 |
| 6 | `CITY` | `VARCHAR(50)` | Y | `NOT CASESPECIFIC` | City |
| 7 | `COUNTY` | `VARCHAR(50)` | Y | `NOT CASESPECIFIC` | Norwegian county (fylke) |
| 8 | `REGION` | `VARCHAR(50)` | Y | `NOT CASESPECIFIC COMPRESS ('OSTLANDET', 'VESTLANDET', 'SORLANDET', 'TRONDELAG', 'NORD-NORGE')` | OSTLANDET, VESTLANDET, SORLANDET, TRONDELAG, NORD-NORGE |
| 9 | `POSTAL_CODE` | `VARCHAR(10)` | Y |  | Postal code |
| 10 | `COUNTRY_CODE` | `CHAR(3)` | Y | `DEFAULT 'NOR'` | ISO alpha-3 country, default NOR |
| 11 | `LATITUDE` | `DECIMAL(10,7)` | Y |  | Latitude (WGS84) |
| 12 | `LONGITUDE` | `DECIMAL(10,7)` | Y |  | Longitude (WGS84) |
| 13 | `MANAGER_ID` | `INTEGER` | Y |  | Branch manager employee id |
| 14 | `OPENING_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Branch opening date |
| 15 | `CLOSING_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Branch closing date |
| 16 | `IS_ACTIVE` | `BYTEINT` | Y | `DEFAULT 1 COMPRESS (0, 1)` | Active flag: 1 active, 0 inactive |
| 17 | `EMPLOYEE_COUNT` | `SMALLINT` | Y | `COMPRESS 0` | Headcount |
| 18 | `ETL_BATCH_ID` | `BIGINT` | Y |  | ETL batch that last inserted/updated the row |
| 19 | `ETL_INSERT_TS` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | Timestamp the row was inserted by ETL |

**Snowflake conversion notes**

- Converts to a plain `CREATE TABLE` with `PRIMARY KEY (BRANCH_ID)`. `LATITUDE`/`LONGITUDE` can stay `NUMBER(10,7)`, or you can derive a `GEOGRAPHY` column.

### DIM_DATE

Source: [`ddl/tables/05_dim_date.sql`](ddl/tables/05_dim_date.sql)

Static calendar with calendar and fiscal attributes, Norwegian holidays and business-day/period-end flags.

| Property | Value |
|---|---|
| Grain | One row per calendar day (10,958 rows, 2000-01-01 to 2029-12-31 per `data/validation/expected_row_counts.csv`) |
| SCD type | Static |
| Table kind | `SET`, `NO FALLBACK` |
| Primary index | `UNIQUE PRIMARY INDEX UPI_DATE_KEY (DATE_KEY)` |
| Secondary indexes | `IDX_CALENDAR_DATE (CALENDAR_DATE)`, `IDX_YEAR_MONTH (CALENDAR_YEAR, MONTH_NUM)` |
| Partitioning (PPI) | None |
| Statistics collected | DATE_KEY, CALENDAR_YEAR, IS_BUSINESS_DAY |
| Columns | 27 |

| # | Column | Type | Null | Teradata attributes | Description |
|---|---|---|---|---|---|
| 1 | `DATE_KEY` | `INTEGER` | N |  | Smart key YYYYMMDD (PK) |
| 2 | `CALENDAR_DATE` | `DATE` | N | `FORMAT 'YYYY-MM-DD'` | Calendar date |
| 3 | `DAY_OF_WEEK` | `BYTEINT` | N |  | 1 = Monday ... 7 = Sunday |
| 4 | `DAY_NAME` | `VARCHAR(10)` | N |  | Day name |
| 5 | `DAY_OF_MONTH` | `BYTEINT` | N |  | 1-31 |
| 6 | `DAY_OF_YEAR` | `SMALLINT` | N |  | 1-366 |
| 7 | `WEEK_OF_YEAR` | `BYTEINT` | N |  | Week number |
| 8 | `ISO_WEEK` | `BYTEINT` | N |  | ISO 8601 week number |
| 9 | `MONTH_NUM` | `BYTEINT` | N |  | 1-12 |
| 10 | `MONTH_NAME` | `VARCHAR(15)` | N |  | Month name |
| 11 | `MONTH_SHORT` | `CHAR(3)` | N |  | 3-letter month |
| 12 | `QUARTER_NUM` | `BYTEINT` | N | `COMPRESS (1, 2, 3, 4)` | 1-4 |
| 13 | `QUARTER_NAME` | `CHAR(2)` | N |  | Q1-Q4 |
| 14 | `HALF_YEAR` | `BYTEINT` | N | `COMPRESS (1, 2)` | 1 or 2 |
| 15 | `CALENDAR_YEAR` | `SMALLINT` | N |  | Calendar year |
| 16 | `FISCAL_YEAR` | `SMALLINT` | N |  | Fiscal year |
| 17 | `FISCAL_QUARTER` | `BYTEINT` | N |  | Fiscal quarter |
| 18 | `IS_WEEKEND` | `BYTEINT` | N | `COMPRESS (0, 1)` | 1 = Saturday/Sunday |
| 19 | `IS_NORWEGIAN_HOLIDAY` | `BYTEINT` | Y | `DEFAULT 0 COMPRESS (0, 1)` | 1 = Norwegian public holiday |
| 20 | `HOLIDAY_NAME` | `VARCHAR(50)` | Y | `COMPRESS ''` | Holiday name |
| 21 | `IS_BUSINESS_DAY` | `BYTEINT` | N | `COMPRESS (0, 1)` | 1 = Norwegian business day |
| 22 | `IS_MONTH_END` | `BYTEINT` | N | `COMPRESS (0, 1)` | 1 = last day of month |
| 23 | `IS_QUARTER_END` | `BYTEINT` | N | `COMPRESS (0, 1)` | 1 = last day of quarter |
| 24 | `IS_YEAR_END` | `BYTEINT` | N | `COMPRESS (0, 1)` | 1 = 31 December |
| 25 | `PRIOR_DAY_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Previous calendar date |
| 26 | `NEXT_DAY_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Next calendar date |
| 27 | `SAME_DAY_PREV_YEAR` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Same date one year earlier |

**Snowflake conversion notes**

- When you regenerate the calendar in Snowflake, use `DAYOFWEEKISO` and `WEEKISO` to keep 1 = Monday. `DAYOFWEEK` depends on the `WEEK_START` parameter.

### FACT_TRANSACTION

Source: [`ddl/tables/06_fact_transaction.sql`](ddl/tables/06_fact_transaction.sql)

Atomic posted transactions with channel, merchant, counterparty, original and NOK amounts and AML flags. This is the largest table in the warehouse.

| Property | Value |
|---|---|
| Grain | One row per transaction |
| SCD type | n/a (transaction fact, append-only daily load) |
| Table kind | `MULTISET`, `NO FALLBACK` |
| Primary index | `PRIMARY INDEX PI_FACT_TXN (ACCOUNT_KEY, TRANSACTION_DATE)` (NUPI) |
| Secondary indexes | None |
| Partitioning (PPI) | `RANGE_N(TRANSACTION_DATE BETWEEN 2018-01-01 AND 2030-12-31 EACH INTERVAL '1' MONTH, NO RANGE)` |
| Statistics collected | TRANSACTION_ID, TRANSACTION_DATE, ACCOUNT_KEY, CUSTOMER_KEY, TRANSACTION_TYPE, CHANNEL, PARTITION |
| Columns | 30 |

| # | Column | Type | Null | Teradata attributes | Description |
|---|---|---|---|---|---|
| 1 | `TRANSACTION_ID` | `BIGINT` | N |  | Source transaction id (business key) |
| 2 | `TRANSACTION_DATE` | `DATE` | N | `FORMAT 'YYYY-MM-DD'` | Transaction date; PI and PPI column |
| 3 | `TRANSACTION_TIME` | `TIME(0)` | Y |  | Transaction time of day |
| 4 | `TRANSACTION_TS` | `TIMESTAMP(6)` | Y |  | Date + time combined |
| 5 | `ACCOUNT_KEY` | `BIGINT` | N |  | Account version (FK to `DIM_ACCOUNT.ACCOUNT_KEY`); PI column |
| 6 | `CUSTOMER_KEY` | `BIGINT` | N |  | Customer version surrogate key (FK to `DIM_CUSTOMER.CUSTOMER_KEY`) |
| 7 | `PRODUCT_ID` | `INTEGER` | N |  | Product (FK to `DIM_PRODUCT.PRODUCT_ID`) |
| 8 | `BRANCH_ID` | `INTEGER` | Y |  | Account's branch at load time (FK to `DIM_BRANCH`) |
| 9 | `DATE_KEY` | `INTEGER` | N |  | YYYYMMDD (FK to `DIM_DATE.DATE_KEY`) |
| 10 | `TRANSACTION_TYPE` | `VARCHAR(20)` | N | `NOT CASESPECIFIC COMPRESS ('DEBIT', 'CREDIT', 'TRANSFER', 'FEE', 'INTEREST', 'REVERSAL', 'ADJUSTMENT')` | DEBIT, CREDIT, TRANSFER, FEE, INTEREST, REVERSAL, ADJUSTMENT |
| 11 | `TRANSACTION_SUBTYPE` | `VARCHAR(30)` | Y | `NOT CASESPECIFIC COMPRESS ('ATM_WITHDRAWAL', 'POS_PURCHASE', 'ONLINE_TRANSFER', 'DIRECT_DEBIT', 'SALARY', 'STANDING_ORDER', 'CARD_PAYMENT', 'MOBILE_PAYMENT', 'VIPPS')` | ATM_WITHDRAWAL, POS_PURCHASE, ONLINE_TRANSFER, DIRECT_DEBIT, SALARY, STANDING_ORDER, CARD_PAYMENT, MOBILE_PAYMENT, VIPPS |
| 12 | `CHANNEL` | `VARCHAR(20)` | Y | `NOT CASESPECIFIC COMPRESS ('BRANCH', 'ATM', 'ONLINE', 'MOBILE', 'POS', 'API')` | BRANCH, ATM, ONLINE, MOBILE, POS, API |
| 13 | `TRANSACTION_AMOUNT` | `DECIMAL(15,2)` | N |  | Amount in transaction currency |
| 14 | `TRANSACTION_CURRENCY` | `CHAR(3)` | Y | `NOT CASESPECIFIC DEFAULT 'NOK' COMPRESS ('NOK', 'EUR', 'USD', 'GBP', 'SEK', 'DKK')` | Transaction currency, default NOK |
| 15 | `BASE_CURRENCY_AMOUNT` | `DECIMAL(15,2)` | Y |  | Amount converted to NOK (used by AML and regulatory thresholds) |
| 16 | `EXCHANGE_RATE` | `DECIMAL(12,6)` | Y | `DEFAULT 1.000000` | Rate to NOK used for conversion |
| 17 | `RUNNING_BALANCE` | `DECIMAL(15,2)` | Y |  | Account balance after the transaction |
| 18 | `MERCHANT_ID` | `VARCHAR(20)` | Y |  | Merchant id |
| 19 | `MERCHANT_NAME` | `VARCHAR(100)` | Y | `NOT CASESPECIFIC` | Merchant name |
| 20 | `MERCHANT_CATEGORY` | `VARCHAR(4)` | Y |  | Merchant Category Code (MCC, 4 chars) |
| 21 | `COUNTERPARTY_ACCT` | `VARCHAR(20)` | Y |  | Counterparty account number |
| 22 | `REFERENCE_NUMBER` | `VARCHAR(30)` | Y |  | Payment reference |
| 23 | `DESCRIPTION_TEXT` | `VARCHAR(200)` | Y | `NOT CASESPECIFIC` | Transaction narrative |
| 24 | `IS_INTERNATIONAL` | `BYTEINT` | Y | `DEFAULT 0 COMPRESS (0, 1)` | 1 = international (non-NOK) transaction |
| 25 | `IS_FLAGGED` | `BYTEINT` | Y | `DEFAULT 0 COMPRESS (0, 1)` | 1 = flagged as suspicious |
| 26 | `FLAG_REASON` | `VARCHAR(50)` | Y | `COMPRESS ''` | Reason for the flag |
| 27 | `POSTING_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Date posted to the ledger |
| 28 | `VALUE_DATE` | `DATE` | Y | `FORMAT 'YYYY-MM-DD'` | Interest value date |
| 29 | `ETL_BATCH_ID` | `BIGINT` | Y |  | ETL batch that last inserted/updated the row |
| 30 | `ETL_INSERT_TS` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | Timestamp the row was inserted by ETL |

**Snowflake conversion notes**

- NUPI + monthly PPI → `CLUSTER BY (TRANSACTION_DATE)` (optionally `(TRANSACTION_DATE, ACCOUNT_KEY)`). Micro-partition pruning replaces partition elimination. `NO RANGE` has no equivalent and is not needed.
- `TRANSACTION_ID` is not declared unique (MULTISET). Snowflake will not enforce it either, so keep the dedupe in `VW_REGULATORY_LARGE_TRANSACTIONS` (`QUALIFY` on `ETL_BATCH_ID`) or add a load-time check.
- `TIMESTAMP(6)` → `TIMESTAMP_NTZ(6)`, `TIME(0)` → `TIME(0)`. Drop `COMPRESS`, `FORMAT` and `COLLECT STATISTICS ... (PARTITION)`.
- `SP_LOAD_DAILY_TRANSACTIONS` does not populate `RUNNING_BALANCE` (NULL) or `IS_FLAGGED`/`FLAG_REASON` (default 0/NULL), but `DAILY_BALANCE_CHECK`, `SP_MONTHLY_SNAPSHOT` and the regulatory view rely on them. Confirm the upstream source of these columns before migration.

### FACT_MONTHLY_ACCOUNT_SNAPSHOT

Source: [`ddl/tables/07_fact_monthly_snapshot.sql`](ddl/tables/07_fact_monthly_snapshot.sql)

Month-end balance and activity snapshot per account, the basis for branch performance and Customer 360 balances.

| Property | Value |
|---|---|
| Grain | One row per account per calendar month (key `ACCOUNT_KEY`, `SNAPSHOT_MONTH_KEY`) |
| SCD type | n/a (periodic snapshot, MERGE re-runnable) |
| Table kind | `MULTISET`, `NO FALLBACK` |
| Primary index | `PRIMARY INDEX PI_MONTHLY_SNAP (ACCOUNT_KEY, SNAPSHOT_MONTH_KEY)` (NUPI) |
| Secondary indexes | None |
| Partitioning (PPI) | `RANGE_N(SNAPSHOT_DATE BETWEEN 2018-01-01 AND 2030-12-31 EACH INTERVAL '1' MONTH, NO RANGE)` |
| Statistics collected | SNAPSHOT_MONTH_KEY, ACCOUNT_KEY, PARTITION |
| Columns | 24 |

| # | Column | Type | Null | Teradata attributes | Description |
|---|---|---|---|---|---|
| 1 | `SNAPSHOT_DATE` | `DATE` | N | `FORMAT 'YYYY-MM-DD'` | Month-end date; PPI column |
| 2 | `SNAPSHOT_MONTH_KEY` | `INTEGER` | N |  | YYYYMM; PI column |
| 3 | `ACCOUNT_KEY` | `BIGINT` | N |  | Account version (FK to `DIM_ACCOUNT.ACCOUNT_KEY`); PI column |
| 4 | `CUSTOMER_KEY` | `BIGINT` | N |  | Customer version surrogate key (FK to `DIM_CUSTOMER.CUSTOMER_KEY`) |
| 5 | `PRODUCT_ID` | `INTEGER` | N |  | Product (FK to `DIM_PRODUCT.PRODUCT_ID`) |
| 6 | `BRANCH_ID` | `INTEGER` | Y |  | Branch (FK to `DIM_BRANCH.BRANCH_ID`) |
| 7 | `OPENING_BALANCE` | `DECIMAL(15,2)` | N |  | Prior month closing balance (0 if none) |
| 8 | `CLOSING_BALANCE` | `DECIMAL(15,2)` | N |  | OPENING_BALANCE + TOTAL_CREDITS - TOTAL_DEBITS |
| 9 | `AVERAGE_BALANCE` | `DECIMAL(15,2)` | Y |  | Average running balance over the month's transactions |
| 10 | `MINIMUM_BALANCE` | `DECIMAL(15,2)` | Y |  | Lowest running balance in the month |
| 11 | `MAXIMUM_BALANCE` | `DECIMAL(15,2)` | Y |  | Highest running balance in the month |
| 12 | `TOTAL_DEBITS` | `DECIMAL(15,2)` | Y | `DEFAULT 0` | ABS sum of DEBIT and FEE amounts |
| 13 | `TOTAL_CREDITS` | `DECIMAL(15,2)` | Y | `DEFAULT 0` | Sum of CREDIT and INTEREST amounts |
| 14 | `DEBIT_COUNT` | `INTEGER` | Y | `DEFAULT 0` | Count of DEBIT + FEE transactions |
| 15 | `CREDIT_COUNT` | `INTEGER` | Y | `DEFAULT 0` | Count of CREDIT + INTEREST transactions |
| 16 | `INTEREST_EARNED` | `DECIMAL(12,2)` | Y | `DEFAULT 0` | Positive INTEREST amounts |
| 17 | `INTEREST_CHARGED` | `DECIMAL(12,2)` | Y | `DEFAULT 0` | ABS of negative INTEREST amounts |
| 18 | `FEES_CHARGED` | `DECIMAL(12,2)` | Y | `DEFAULT 0` | ABS of FEE amounts |
| 19 | `DAYS_IN_OVERDRAFT` | `SMALLINT` | Y | `DEFAULT 0 COMPRESS 0` | Count of month's transactions leaving a negative running balance |
| 20 | `DAYS_DORMANT` | `SMALLINT` | Y | `DEFAULT 0 COMPRESS 0` | Days in month if the account had no transactions, else 0 |
| 21 | `CURRENCY_CODE` | `CHAR(3)` | Y | `DEFAULT 'NOK' COMPRESS ('NOK', 'EUR', 'USD', 'GBP', 'SEK', 'DKK')` | Account currency, default NOK |
| 22 | `BASE_CURRENCY_CLOSING` | `DECIMAL(15,2)` | Y |  | Closing balance in NOK (not populated by `SP_MONTHLY_SNAPSHOT`) |
| 23 | `ETL_BATCH_ID` | `BIGINT` | Y |  | ETL batch that last inserted/updated the row |
| 24 | `ETL_INSERT_TS` | `TIMESTAMP(0)` | Y | `DEFAULT CURRENT_TIMESTAMP(0)` | Timestamp the row was inserted by ETL |

**Snowflake conversion notes**

- NUPI + PPI → `CLUSTER BY (SNAPSHOT_MONTH_KEY)` or `(SNAPSHOT_DATE)`. You can declare an informational `PRIMARY KEY (ACCOUNT_KEY, SNAPSHOT_MONTH_KEY)` because the MERGE in `SP_MONTHLY_SNAPSHOT` maintains uniqueness.

## Views

All views are defined with `REPLACE VIEW ... AS LOCKING ROW FOR ACCESS SEL ...`. In Snowflake, use `CREATE OR REPLACE VIEW ... AS SELECT ...` and drop the locking modifier, because reads never block under Snowflake's concurrency model.

### VW_CUSTOMER_360

Source: [`ddl/views/01_vw_customer_360.sql`](ddl/views/01_vw_customer_360.sql)

- **Purpose:** One-row customer profile for relationship managers and analytics.
- **Grain:** One row per customer with `CURRENT_FLAG = 'Y'` and `IS_ACTIVE = 1`.
- **Source tables:**
  - `DIM_CUSTOMER`
  - `DIM_ACCOUNT` (current rows, on `CUSTOMER_ID`)
  - `FACT_MONTHLY_ACCOUNT_SNAPSHOT` (latest snapshot per account)
  - `FACT_TRANSACTION` (last 90 days, on `CUSTOMER_KEY`)

| Column | Derivation |
|---|---|
| `CUSTOMER_ID`, `CUSTOMER_SEGMENT`, `RISK_SCORE`, `CREDIT_RATING`, `KYC_STATUS`, `ONBOARDING_DATE`, `CITY`, `COUNTRY_CODE` | From `DIM_CUSTOMER` |
| `FULL_NAME` | `FIRST_NAME || ' ' || LAST_NAME` |
| `TENURE_YEARS` | `(CURRENT_DATE - ONBOARDING_DATE) / 365.25` as `DECIMAL(5,1)` |
| `TOTAL_ACCOUNTS` / `ACTIVE_ACCOUNTS` | Count of current accounts / those with `ACCOUNT_STATUS = 'ACTIVE'` |
| `TOTAL_BALANCE` | Sum of each current account's latest snapshot `CLOSING_BALANCE` |
| `TXN_COUNT_LAST_90_DAYS` / `TXN_AMOUNT_LAST_90_DAYS` | Count / `SUM(ABS(TRANSACTION_AMOUNT))` for the last 90 days |
| `LAST_TXN_DATE` | `MAX(TRANSACTION_DATE)` |
| `PRIMARY_CHANNEL` | `MAX(CHANNEL)`, a simplification of the most-used channel |

**Snowflake conversion notes**

- `SEL` → `SELECT`. `ZEROIFNULL` is supported. Remove `(FORMAT 'ZZZ,ZZZ,ZZ9.99')` or replace it with `TO_CHAR`.
- `TOTAL_BALANCE` uses a correlated scalar subquery containing `QUALIFY` inside `SUM(CASE ...)`. Snowflake supports only limited correlated subqueries. Rewrite it as a CTE that picks the latest snapshot per `ACCOUNT_KEY` (`QUALIFY ROW_NUMBER() OVER (PARTITION BY ACCOUNT_KEY ORDER BY SNAPSHOT_DATE DESC) = 1`), then join.
- Date arithmetic: use `DATEDIFF('day', ONBOARDING_DATE, CURRENT_DATE)` and `DATEADD('day', -90, CURRENT_DATE)` for clarity.

### VW_REGULATORY_LARGE_TRANSACTIONS

Source: [`ddl/views/02_vw_regulatory_large_transactions.sql`](ddl/views/02_vw_regulatory_large_transactions.sql)

- **Purpose:** Regulatory extract of transactions above NOK thresholds or flagged as suspicious.
- **Grain:** One row per `TRANSACTION_ID`: the highest `ETL_BATCH_ID` among the rows that pass the inclusion filter (`QUALIFY` runs after `WHERE`).
- **Source tables:**
  - `FACT_TRANSACTION`
  - `DIM_ACCOUNT` (current, on `ACCOUNT_KEY`)
  - `DIM_CUSTOMER` (current, on `CUSTOMER_KEY`)
  - `DIM_BRANCH` (left join)

| Rule | Value |
|---|---|
| Inclusion | `BASE_CURRENCY_AMOUNT >= 100000`, or `IS_INTERNATIONAL = 1 AND BASE_CURRENCY_AMOUNT >= 25000`, or `IS_FLAGGED = 1` |
| `REPORTING_CATEGORY` | `THRESHOLD_EXCEEDED` (≥ 100,000) → `INTL_THRESHOLD` (international ≥ 25,000) → `FLAGGED_SUSPICIOUS` → `REVIEW` (first match wins) |
| `ROW_HASH` | `HASHROW(TRANSACTION_ID, TRANSACTION_DATE)` |

The key columns are `TRANSACTION_ID`, `TRANSACTION_DATE`, `TRANSACTION_TS`, `CUSTOMER_ID`, `FIRST_NAME`, `LAST_NAME`, `KYC_STATUS`, `ACCOUNT_ID`, `ACCOUNT_TYPE`, the transaction type/subtype/amount/currency, `BASE_CURRENCY_AMOUNT`, the merchant and counterparty columns, `IS_INTERNATIONAL`, `REFERENCE_NUMBER`, `DESCRIPTION_TEXT`, `BRANCH_NAME`, `REGION`, `REPORTING_CATEGORY`, `ROW_HASH` and `ETL_BATCH_ID`.

**Snowflake conversion notes**

- `HASHROW()` → `HASH()`. The hash values differ, so do not compare `ROW_HASH` across platforms during validation.
- Remove the `(NOT CASESPECIFIC)` column attributes on `FIRST_NAME`/`LAST_NAME`. `QUALIFY` is supported natively.
- The old file header mentioned `SAMPLE`, but this view does not use it.

### VW_BRANCH_PERFORMANCE

Source: [`ddl/views/03_vw_branch_performance.sql`](ddl/views/03_vw_branch_performance.sql)

- **Purpose:** Monthly branch KPIs for the last 24 months.
- **Grain:** One row per active branch per `SNAPSHOT_MONTH_KEY`.
- **Source tables:**
  - `FACT_MONTHLY_ACCOUNT_SNAPSHOT`
  - `DIM_BRANCH` (`IS_ACTIVE = 1`)
  - `DIM_DATE` (on `CALENDAR_DATE = SNAPSHOT_DATE`)

| Column | Derivation |
|---|---|
| `BRANCH_ID`, `BRANCH_NAME`, `BRANCH_TYPE`, `REGION`, `CITY`, `SNAPSHOT_MONTH_KEY` | Group-by attributes |
| `MONTH_LABEL` | `MONTH_NAME || ' ' || CALENDAR_YEAR` |
| `ACCOUNTS_SERVICED` / `CUSTOMERS_SERVICED` | `COUNT(DISTINCT ACCOUNT_KEY / CUSTOMER_KEY)` |
| `TOTAL_DEPOSITS` / `AVG_ACCOUNT_BALANCE` | `SUM` / `AVG` of `CLOSING_BALANCE` |
| `TOTAL_VOLUME` | `SUM(TOTAL_DEBITS + TOTAL_CREDITS)` |
| `TOTAL_FEES_EARNED` / `TOTAL_INTEREST_INCOME` | `SUM(FEES_CHARGED)` / `SUM(INTEREST_CHARGED)` |
| `CUMULATIVE_FEES_YTD` | `CSUM(SUM(FEES_CHARGED), SNAPSHOT_MONTH_KEY)` |
| `MOVING_AVG_VOLUME_3M` | `MAVG(SUM(volume), 3, SNAPSHOT_MONTH_KEY)` |
| `REGION_DEPOSIT_RANK` | `RANK()` of deposits within `REGION` and month |
| `PCT_OF_REGION_DEPOSITS` | Branch deposits / `NULLIFZERO(region deposits)` × 100 |

**Snowflake conversion notes**

- `CSUM` → `SUM(...) OVER (PARTITION BY BRANCH_ID ORDER BY SNAPSHOT_MONTH_KEY ROWS UNBOUNDED PRECEDING)`. For a true YTD, also partition by year.
- `MAVG(x, 3, k)` → `AVG(x) OVER (PARTITION BY BRANCH_ID ORDER BY SNAPSHOT_MONTH_KEY ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)`.
- Teradata treats `GROUP BY` as the reset grouping for `CSUM`/`MAVG` when the two are mixed. Confirm the intended partition with the business before translating.
- `NULLIFZERO`, `ADD_MONTHS`, `RANK() OVER` and nested `SUM(SUM()) OVER` are supported. `TRIM(CALENDAR_YEAR (FORMAT '9999'))` → `TO_CHAR(CALENDAR_YEAR)`.

## Macros

Snowflake has no macros. Convert each macro to a stored procedure (`RETURNS TABLE(...)` with `RETURN TABLE(resultset)`), a UDTF, or a parameterised view. A Snowflake procedure returns **one** result set, so the multi-statement macros must be split or unioned. Replace `:param` references with procedure arguments. Teradata `DEFAULT DATE` (today) maps to `CURRENT_DATE()`.

### AML_SCREENING

Source: [`dml/macros/macro_aml_screening.sql`](dml/macros/macro_aml_screening.sql)

```
EXEC BANKING_DW.AML_SCREENING(screening_date, lookback_days, amount_threshold)
```

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `screening_date` | `DATE` | `DATE` (today) | End of the screening window |
| `lookback_days` | `INTEGER` | `30` | Window length; window = `screening_date - lookback_days` .. `screening_date` |
| `amount_threshold` | `DECIMAL(15,2)` | `50000.00` | NOK reporting threshold |

- **Sources:** `FACT_TRANSACTION`, `DIM_ACCOUNT` (current), `DIM_CUSTOMER` (current).
- **Output:** 3 result sets, each with a `PATTERN_TYPE` column.

| Pattern | Rule | Output columns |
|---|---|---|
| `STRUCTURING` | `CREDIT`/`DEBIT` transactions with `BASE_CURRENCY_AMOUNT` between 80% and 100% of the threshold, **3 or more** per customer + account | `CUSTOMER_ID`, `CUSTOMER_NAME`, `KYC_STATUS`, `ACCOUNT_ID`, `TXN_COUNT`, `TOTAL_AMOUNT`, `AVG_AMOUNT`, `LAST_TXN_DATE` |
| `RAPID_MOVEMENT` | A `CREDIT` ≥ threshold followed by a `DEBIT`/`TRANSFER` ≥ 90% of the threshold on the same account with `DEBIT_DATE` between `CREDIT_DATE` and `CREDIT_DATE + 3` (compared by **date**, not timestamp) | `CUSTOMER_ID`, `CUSTOMER_NAME`, `ACCOUNT_ID`, `CREDIT_DATE`, `CREDIT_AMOUNT`, `DEBIT_DATE`, `DEBIT_AMOUNT`, `DAYS_BETWEEN` |
| `NEW_CUSTOMER_INTL` | Customer with `ONBOARDING_DATE >= screening_date - 90` (within 90 days **inclusive**, with no upper bound), with international transactions in the window totalling ≥ threshold | `CUSTOMER_ID`, `CUSTOMER_NAME`, `ONBOARDING_DATE`, `DAYS_SINCE_ONBOARD`, `KYC_STATUS`, `INTL_TXN_COUNT`, `TOTAL_INTL_AMOUNT` |

The macro is invoked from [`bteq_extract_report.btq`](dml/scripts/bteq_extract_report.btq) as `EXEC BANKING_DW.AML_SCREENING(CURRENT_DATE, 30, 50000.00)`.

**Snowflake conversion:** Use one procedure per pattern, or one procedure that `UNION ALL`s the three queries into a common column shape (e.g. `PATTERN_TYPE`, `CUSTOMER_ID`, `ACCOUNT_ID`, `METRIC_1..n`). Replace date ± integer with `DATEADD`, and remove `FORMAT`.

### CUSTOMER_TXN_HISTORY

Source: [`dml/macros/macro_customer_txn_history.sql`](dml/macros/macro_customer_txn_history.sql)

```
EXEC BANKING_DW.CUSTOMER_TXN_HISTORY(cust_id, start_date, end_date, txn_type)
```

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `cust_id` | `INTEGER` | required | `DIM_CUSTOMER.CUSTOMER_ID` |
| `start_date` | `DATE` | `DATE - 30` | Range start |
| `end_date` | `DATE` | `DATE` (today) | Range end |
| `txn_type` | `VARCHAR(20)` | `'ALL'` | A `TRANSACTION_TYPE`, or `ALL` for no filter |

- **Sources:** `FACT_TRANSACTION`, `DIM_ACCOUNT` (current), `DIM_CUSTOMER` (current).
- **Output:** `TXN_DATE`, `TXN_TIME`, `ACCOUNT_ID`, `ACCOUNT_TYPE`, `TRANSACTION_TYPE`, `TRANSACTION_SUBTYPE`, `CHANNEL`, `AMOUNT`, `CCY`, `BALANCE`, `PAYEE` (`COALESCE(MERCHANT_NAME, COUNTERPARTY_ACCT, '--')`), `DESCRIPTION`, `REF_NO`. Rows are ordered newest first and capped with `SAMPLE 1000`.

**Snowflake conversion:** Use a procedure or UDTF with argument defaults (`DATEADD('day', -30, CURRENT_DATE())`). `SAMPLE 1000` returns 1000 **random** rows on both platforms. If the intent is the 1000 most recent, use `LIMIT 1000`.

### DAILY_BALANCE_CHECK

Source: [`dml/macros/macro_daily_balance_check.sql`](dml/macros/macro_daily_balance_check.sql)

```
EXEC BANKING_DW.DAILY_BALANCE_CHECK(check_date)
```

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `check_date` | `DATE` | required | Business date to reconcile |

- **Sources:** `DIM_ACCOUNT` (current), `DIM_CUSTOMER` (current), `FACT_TRANSACTION`.
- **Output:** 2 result sets.

| Result set | Logic |
|---|---|
| `BALANCE_SUMMARY` | For `ACTIVE` accounts, takes the `RUNNING_BALANCE` of each account's last transaction (latest `TRANSACTION_TS`) on `check_date`, aggregated as count/sum/avg/min/max by `ACCOUNT_TYPE`, `CURRENCY_CODE` |
| `NEGATIVE_BALANCE_ALERT` | Non-`CREDIT_CARD`/`LOAN` accounts with `RUNNING_BALANCE < 0` on `check_date` (latest such transaction). Returns `ACCOUNT_ID`, `CUSTOMER_NAME`, `ACCOUNT_TYPE`, `CURRENT_BALANCE`, `OVERDRAFT_LIMIT`, `OVER_LIMIT_AMOUNT` (= balance − overdraft limit) |

The macro is invoked from [`bteq_daily_load.btq`](dml/scripts/bteq_daily_load.btq) Step 5 as `EXEC BANKING_DW.DAILY_BALANCE_CHECK(CURRENT_DATE)`.

**Snowflake conversion:** Split into two procedures, or union both result sets. The first query places `QUALIFY` before `GROUP BY`. Snowflake requires `QUALIFY` after `GROUP BY`/`HAVING` and evaluates it after aggregation, so pick the latest transaction per account in a CTE first, then aggregate.

## Stored procedures

All procedures use `REPLACE PROCEDURE` with `IN`/`OUT` parameters and `ACTIVITY_COUNT`. In Snowflake, use `CREATE OR REPLACE PROCEDURE ... LANGUAGE SQL` (Snowflake Scripting) and `SQLROWCOUNT`. Snowflake procedures have no `OUT` parameters, so return the counters and return code as an `OBJECT`/`VARIANT` (e.g. `RETURN OBJECT_CONSTRUCT('new_rows', ...)`) or write them to a log table.

### SP_CUSTOMER_SCD2

Source: [`dml/stored_procedures/sp_customer_scd2.sql`](dml/stored_procedures/sp_customer_scd2.sql)

```
CALL BANKING_DW.SP_CUSTOMER_SCD2(p_batch_id, p_new_rows, p_changed, p_return_code)
```

| Parameter | Mode | Type | Meaning |
|---|---|---|---|
| `p_batch_id` | IN | `BIGINT` | ETL batch id |
| `p_new_rows` | OUT | `INTEGER` | Rows inserted (new customers + new versions) |
| `p_changed` | OUT | `INTEGER` | Current rows expired |
| `p_return_code` | OUT | `INTEGER` | 0 = success |

- **Reads:** `STG_CUSTOMER`, `DIM_CUSTOMER`.
- **Writes:** `DIM_CUSTOMER`.

**Logic**

1. **Expire changed rows.** `UPDATE DIM_CUSTOMER ... FROM (changed staging rows)` sets `CURRENT_FLAG = 'N'`, `EFFECTIVE_TO = now`, `ETL_UPDATE_TS`, `ETL_BATCH_ID`. A row counts as changed when any of these differ: `CUSTOMER_SEGMENT`, `RISK_SCORE`, `CREDIT_RATING`, `KYC_STATUS`, `ADDRESS_LINE_1`, `CITY`, `STATE_PROVINCE`, `POSTAL_CODE`, `MARITAL_STATUS`, `PHONE_NUMBER`, `EMAIL_ADDRESS`. Phone and e-mail are compared null-safe with `COALESCE`. Sets `p_changed`.
2. **Insert new versions.** For every staging customer without a current row (brand new, or just expired in step 1), inserts a row with `CURRENT_FLAG = 'Y'`, `EFFECTIVE_FROM = now` and `EFFECTIVE_TO = 9999-12-31 23:59:59`. `ONBOARDING_DATE` is carried over from the latest expired version (else `CURRENT_DATE`), `LAST_REVIEW_DATE = CURRENT_DATE`, `IS_ACTIVE = 1` and `COUNTRY_CODE` defaults to `NOR`. Sets `p_new_rows`.
3. Runs `COLLECT STATISTICS` on `CUSTOMER_ID` and `CURRENT_FLAG`.

**Snowflake conversion**

- Rewrite Teradata `UPDATE tgt FROM src SET ... WHERE` as `UPDATE tgt SET ... FROM src WHERE`.
- Move `QUALIFY` after `WHERE` and use `SQLROWCOUNT` for row counts. Drop `COLLECT STATISTICS`.
- Alternatively, implement steps 1 and 2 as a single `MERGE` with a union-staged source (the standard Snowflake SCD2 pattern).
- Use null-safe comparison (`IS DISTINCT FROM` or `EQUAL_NULL`) for all tracked columns.

### SP_LOAD_DAILY_TRANSACTIONS

Source: [`dml/stored_procedures/sp_load_daily_transactions.sql`](dml/stored_procedures/sp_load_daily_transactions.sql)

```
CALL BANKING_DW.SP_LOAD_DAILY_TRANSACTIONS(p_batch_date, p_batch_id, p_rows_inserted, p_rows_rejected, p_return_code)
```

| Parameter | Mode | Type | Meaning |
|---|---|---|---|
| `p_batch_date` | IN | `DATE` | Staging `LOAD_DATE` to process |
| `p_batch_id` | IN | `BIGINT` | ETL batch id |
| `p_rows_inserted` | OUT | `INTEGER` | Rows inserted into `FACT_TRANSACTION` |
| `p_rows_rejected` | OUT | `INTEGER` | Rows written to `STG_TRANSACTION_ERRORS` |
| `p_return_code` | OUT | `INTEGER` | 0 = success, else `SQLCODE` |

- **Reads:** `STG_TRANSACTIONS`, `DIM_ACCOUNT`, `DIM_CUSTOMER`, `DIM_EXCHANGE_RATES`.
- **Writes:** `FACT_TRANSACTION`, `STG_TRANSACTION_ERRORS`, `ETL_LOG`.

**Logic**

1. An `EXIT HANDLER FOR SQLEXCEPTION` sets `p_return_code = SQLCODE` and writes an `ERROR` row to `ETL_LOG`.
2. Writes an `INFO` start row to `ETL_LOG`.
3. **Reject:** staging rows for `p_batch_date` whose `ACCOUNT_ID` is not a current `DIM_ACCOUNT` row go to `STG_TRANSACTION_ERRORS` with `ERROR_REASON = 'INVALID_ACCOUNT'`. The load in step 4 also inner-joins the current `DIM_CUSTOMER` row, so a row with a valid account but no current customer reaches neither table.
4. **Load:** valid rows are inserted into `FACT_TRANSACTION`:
   - `ACCOUNT_KEY`, `PRODUCT_ID` and `BRANCH_ID` come from the current account; `CUSTOMER_KEY` comes from the current customer.
   - `DATE_KEY` = YYYYMMDD, and `TRANSACTION_TS` = date + time.
   - `BASE_CURRENCY_AMOUNT` = amount × NOK rate for non-NOK currencies (rate from `DIM_EXCHANGE_RATES` on `RATE_DATE`), else amount.
   - `IS_INTERNATIONAL` = 1 when the currency is not NOK.
5. Collects statistics on `TRANSACTION_DATE` and writes an `INFO` completion row with the inserted/rejected counts and duration.

**Snowflake conversion**

| Teradata | Snowflake |
|---|---|
| `DECLARE EXIT HANDLER FOR SQLEXCEPTION` | `EXCEPTION WHEN OTHER THEN ...` block, using `SQLCODE`/`SQLERRM` |
| `ACTIVITY_COUNT` | `SQLROWCOUNT` |
| `date (TIMESTAMP(6)) + (time - TIME '00:00:00' HOUR TO SECOND)` | `TIMESTAMP_NTZ_FROM_PARTS(date, time)` |
| `CAST(CAST(d AS DATE FORMAT 'YYYYMMDD') AS INTEGER)` | `TO_NUMBER(TO_CHAR(d, 'YYYYMMDD'))` |
| `TRIM(n (FORMAT 'Z(9)9'))`, `(FORMAT '-999999')` | `TO_CHAR(n)` / `n::VARCHAR` |
| `(ts2 - ts1) SECOND(4)` | `DATEDIFF('second', ts1, ts2)` |
| `INSERT ... SEL stg.*, ...` | Explicit column list recommended |

### SP_MONTHLY_SNAPSHOT

Source: [`dml/stored_procedures/sp_monthly_snapshot.sql`](dml/stored_procedures/sp_monthly_snapshot.sql)

```
CALL BANKING_DW.SP_MONTHLY_SNAPSHOT(p_snapshot_year, p_snapshot_month, p_batch_id, p_rows_merged, p_return_code)
```

| Parameter | Mode | Type | Meaning |
|---|---|---|---|
| `p_snapshot_year` | IN | `INTEGER` | Year, e.g. 2026 |
| `p_snapshot_month` | IN | `INTEGER` | Month 1–12 |
| `p_batch_id` | IN | `BIGINT` | ETL batch id |
| `p_rows_merged` | OUT | `INTEGER` | Rows updated + inserted |
| `p_return_code` | OUT | `INTEGER` | 0 = success |

- **Reads:** `FACT_TRANSACTION`, `DIM_ACCOUNT`, `DIM_CUSTOMER`, the prior month of `FACT_MONTHLY_ACCOUNT_SNAPSHOT`, and the volatile table `VT_TXN_AGGREGATES`.
- **Writes:** `FACT_MONTHLY_ACCOUNT_SNAPSHOT`.

**Logic**

1. Derives the period: the 1st to the last day of the month, `SNAPSHOT_DATE` = last day, `SNAPSHOT_MONTH_KEY = year * 100 + month`.
2. Creates `VT_TXN_AGGREGATES` (volatile, `PRIMARY INDEX (ACCOUNT_KEY)`, `ON COMMIT PRESERVE ROWS`) with per-account monthly totals:
   - Debits = ABS(`DEBIT` + `FEE`); credits = `CREDIT` + `INTEREST`, plus their counts.
   - Interest earned (positive `INTEREST`) and charged (ABS of negative `INTEREST`), and fees.
   - Min/max/avg running balance, and the count of negative-balance transactions.
3. `MERGE`s one row per current `ACTIVE`/`DORMANT` account on (`ACCOUNT_KEY`, `SNAPSHOT_MONTH_KEY`):
   - `OPENING_BALANCE` = prior snapshot closing balance; `CLOSING_BALANCE` = opening + credits − debits.
   - `DAYS_DORMANT` = days in month when the account had no transactions.
   - Missing values are set to 0 via `ZEROIFNULL`.
4. Drops the volatile table and collects statistics.

**Snowflake conversion**

| Teradata | Snowflake |
|---|---|
| `CREATE VOLATILE TABLE ... AS (...) WITH DATA PRIMARY INDEX (...) ON COMMIT PRESERVE ROWS` | `CREATE TEMPORARY TABLE ... AS SELECT ...` |
| `CAST(TRIM(y (FORMAT '9999')) || '-' || ... AS DATE FORMAT 'YYYY-MM-DD')` | `DATE_FROM_PARTS(p_snapshot_year, p_snapshot_month, 1)` |
| `ADD_MONTHS(d, 1) - 1` | `LAST_DAY(d)` |
| `expr (SMALLINT)` | `expr::SMALLINT` |
| `MERGE INTO`, `ADD_MONTHS`, `ZEROIFNULL` | Supported |
| `ACTIVITY_COUNT` | `SQLROWCOUNT` |

## Referenced objects not defined in this repo

The procedures and scripts reference these objects, but they have no DDL here. Their structure must be sourced before you migrate the DML.

| Object | Used by | Known columns (from usage) |
|---|---|---|
| `STG_CUSTOMER` | `SP_CUSTOMER_SCD2` | Same business columns as `DIM_CUSTOMER` (`CUSTOMER_ID` … `KYC_STATUS`) |
| `STG_TRANSACTIONS` | `SP_LOAD_DAILY_TRANSACTIONS`, `bteq_daily_load.btq` | `TRANSACTION_ID`, `TRANSACTION_DATE`, `TRANSACTION_TIME`, `ACCOUNT_ID`, `TRANSACTION_TYPE`, `TRANSACTION_SUBTYPE`, `CHANNEL`, `TRANSACTION_AMOUNT`, `CURRENCY_CODE`, merchant/counterparty/reference/description columns, `POSTING_DATE`, `VALUE_DATE`, `LOAD_DATE` |
| `STG_TRANSACTION_ERRORS` | `SP_LOAD_DAILY_TRANSACTIONS` | `STG_TRANSACTIONS.*` + `ERROR_REASON`, `BATCH_ID` |
| `DIM_EXCHANGE_RATES` | `SP_LOAD_DAILY_TRANSACTIONS` | `FROM_CURRENCY`, `TO_CURRENCY`, `RATE_DATE`, `EXCHANGE_RATE` |
| `ETL_LOG` | `SP_LOAD_DAILY_TRANSACTIONS` | `PROCEDURE_NAME`, `BATCH_ID`, `LOG_LEVEL`, `LOG_MESSAGE`, `LOG_TS` |
| `ETL_BATCH_CONTROL` | `bteq_daily_load.btq` | Batch id control table |

## Cross-cutting Teradata → Snowflake conversion notes

| Teradata feature | Where used | Snowflake approach |
|---|---|---|
| `CREATE SET TABLE` / `MULTISET` | All tables | `CREATE TABLE`. Snowflake has no duplicate-row elimination, so enforce uniqueness in loads |
| `NO FALLBACK`, `NO BEFORE/AFTER JOURNAL`, `CHECKSUM = DEFAULT`, `DEFAULT MERGEBLOCKRATIO` | All tables | Remove |
| `UNIQUE PRIMARY INDEX` (UPI) | All dimensions | `PRIMARY KEY` (informational, not enforced) |
| `PRIMARY INDEX` (NUPI) | Facts | Remove; optionally `CLUSTER BY` |
| `INDEX ...` (secondary) | All dimensions | Remove; optionally search optimization |
| `PARTITION BY RANGE_N(... EACH INTERVAL ...)` | `DIM_CUSTOMER`, `DIM_ACCOUNT`, both facts | Remove; `CLUSTER BY` date column on large tables |
| `COMPRESS (...)` | Most tables | Remove (automatic compression) |
| `FORMAT '...'` (DDL and `SELECT`) | Tables, views, macros, procs | Remove from DDL; `TO_CHAR`/`TO_DATE` in queries |
| `CASESPECIFIC` / `NOT CASESPECIFIC` | Name/code columns, regulatory view | `COLLATE 'en-ci'` or `UPPER()` comparisons |
| `GENERATED ALWAYS AS IDENTITY` | `CUSTOMER_KEY`, `ACCOUNT_KEY` | `IDENTITY(1,1)` / `AUTOINCREMENT`; reseed above migrated max |
| `BYTEINT` | Flags | `NUMBER(3,0)` or `BOOLEAN` (Snowflake `BYTEINT` = `NUMBER(38,0)`) |
| `COLLECT STATISTICS` | DDL, all procedures | Remove |
| `REPLACE VIEW` / `MACRO` / `PROCEDURE` | Views, macros, procs | `CREATE OR REPLACE VIEW` / `PROCEDURE` (macros become procedures/UDTFs) |
| `LOCKING ROW FOR ACCESS` | All views | Remove |
| `SEL` | Views, macros, procs | `SELECT` |
| `QUALIFY` | Views, macros, `SP_CUSTOMER_SCD2` | Supported; must follow `WHERE`/`GROUP BY`/`HAVING` |
| `ZEROIFNULL` / `NULLIFZERO` | Views, procs | Supported |
| `CSUM` / `MAVG` | `VW_BRANCH_PERFORMANCE` | `SUM`/`AVG ... OVER (... ROWS ...)` |
| `HASHROW` | `VW_REGULATORY_LARGE_TRANSACTIONS` | `HASH()` |
| `SAMPLE n` | `CUSTOMER_TXN_HISTORY` | `SAMPLE (n ROWS)` or `LIMIT n` |
| `ACTIVITY_COUNT` | All procedures | `SQLROWCOUNT` |
| `UPDATE ... FROM ... SET` | `SP_CUSTOMER_SCD2` | `UPDATE ... SET ... FROM ...` or `MERGE` |
| `DECLARE EXIT HANDLER` | `SP_LOAD_DAILY_TRANSACTIONS` | `EXCEPTION WHEN OTHER THEN` |
| `VOLATILE TABLE` | `SP_MONTHLY_SNAPSHOT` | `TEMPORARY TABLE` |
| `DATE ± n`, `DATE - DATE` | Views, macros, procs | `DATEADD` / `DATEDIFF` |

## Migration observations

These issues surfaced while documenting the source objects. The SQL was **not changed**. Review each one with the business before or during conversion so the Snowflake version reproduces the intended behaviour rather than a defect.

| # | Object | Observation |
|---|---|---|
| 1 | `SP_MONTHLY_SNAPSHOT` | Selects `a.CUSTOMER_KEY` from `DIM_ACCOUNT`, which has no such column (only `CUSTOMER_ID`). Resolve via the current `DIM_CUSTOMER` row (the procedure already left-joins `c`). |
| 2 | `SP_MONTHLY_SNAPSHOT` | `v_prev_snapshot_date = ADD_MONTHS(v_period_start, -1)` is the **first** day of the prior month, but snapshots are stored at month **end**, so `OPENING_BALANCE` would always be 0. The likely intent is `v_period_start - 1`. |
| 3 | `SP_MONTHLY_SNAPSHOT` | `DAYS_IN_OVERDRAFT` counts transactions with a negative running balance, not days. `BASE_CURRENCY_CLOSING` is never populated. |
| 4 | `SP_CUSTOMER_SCD2` | `QUALIFY ROW_NUMBER() OVER (PARTITION BY existing.CUSTOMER_ID ...)`: for brand-new customers `existing.CUSTOMER_ID` is NULL, so all new customers share one partition and only one is inserted per run. Partition by `stg.CUSTOMER_ID` instead. |
| 5 | `SP_CUSTOMER_SCD2` | Change detection uses `<>` for most columns, so a change from or to NULL is not detected (only phone/e-mail are null-safe). |
| 6 | `SP_LOAD_DAILY_TRANSACTIONS` | `EXCHANGE_RATE = ZEROIFNULL(fx.EXCHANGE_RATE)`, with the FX join on `FROM_CURRENCY = CURRENCY_CODE AND TO_CURRENCY = 'NOK'`. NOK amounts are never converted, but their stored `EXCHANGE_RATE` is the NOK→NOK rate if one exists and 0 otherwise. A missing foreign rate yields `BASE_CURRENCY_AMOUNT = 0`. |
| 7 | `SP_LOAD_DAILY_TRANSACTIONS` | `RUNNING_BALANCE`, `IS_FLAGGED` and `FLAG_REASON` are not loaded but are used downstream. `IS_INTERNATIONAL` is derived from currency, not from counterparty country. |
| 8 | `DAILY_BALANCE_CHECK` | In the summary query, `QUALIFY ... PARTITION BY ft.ACCOUNT_KEY` is evaluated after `GROUP BY a.ACCOUNT_TYPE, a.CURRENCY_CODE`, so it cannot pick the latest row per account as intended. In the alert query, the `RUNNING_BALANCE < 0` filter runs before `QUALIFY`, so it returns the latest negative transaction rather than accounts whose final balance is negative. |
| 9 | `VW_BRANCH_PERFORMANCE` | `CUMULATIVE_FEES_YTD` is not reset per year, and the `CSUM`/`MAVG` partitioning follows Teradata `GROUP BY` reset rules (see the view notes). |
| 10 | `VW_CUSTOMER_360`, regulatory view, macros | Facts are joined to the **current** customer/account version by surrogate key. Transactions recorded against earlier SCD2 versions drop out after a customer or account changes. |
| 11 | `DIM_CUSTOMER`, `DIM_ACCOUNT` | The UPI on the surrogate key plus `PARTITION BY` on a non-PI column is not valid Teradata DDL (a unique PI on a PPI table must include the partitioning column). This has no impact on the Snowflake target. |
| 12 | `SP_LOAD_DAILY_TRANSACTIONS` | Rejects check only the account, but the load also requires a current customer. Staging rows with a valid account and no current `DIM_CUSTOMER` row are neither loaded nor rejected, so they are silently dropped. |
| 13 | `VW_REGULATORY_LARGE_TRANSACTIONS` | Deduplication runs after the threshold filter. If a newer batch corrects a transaction below every threshold, the older reportable version is still returned. |
| 14 | `AML_SCREENING` | `RAPID_MOVEMENT` compares dates, so a same-day debit that happened *before* the credit still matches. `NEW_CUSTOMER_INTL` includes customers onboarded exactly 90 days earlier, and also any onboarding date after `screening_date`. |
