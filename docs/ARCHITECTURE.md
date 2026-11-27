# Healthcare Migration ETL Architecture (`HEALTHCARE_MIGRATION_DB`)

## 1. End-to-End Pipeline & Schema Architecture
```text
  [LOCAL MAC / GITHUB REPO]               [SNOWFLAKE: HEALTHCARE_MIGRATION_DB]
  ~/healthcare-migration-etl/
  ├── data/ (CSVs)  ──── PUT ────►  ┌───────────────────────────────────────────────┐
  ├── sql/  (DDL/ETL)               │ SCHEMA 1: RAW_STG (Landing Zone - All VARCHAR)│
  └── qa/   (Checks)                │  • Stage: @HEALTHCARE_LOCAL_STAGE             │
                                    │  • Table: STG_MEMBERS    (3 rows)             │
                                    │  • Table: STG_PROVIDERS  (2 rows)             │
                                    │  • Table: STG_CLAIMS     (3 rows)             │
                                    └───────────────────────┬───────────────────────┘
                                                            │
                                          Transform, Cast Types & Flag Orphans
                                                            │
                          ┌─────────────────────────────────┴─────────────────────────────────┐
                          ▼                                                                   ▼
  ┌───────────────────────────────────────────────┐   ┌───────────────────────────────────────────────┐
  │ SCHEMA 2: DW_CURATED (Typed Star Schema)      │   │ SCHEMA 3: QA_AUDIT (Reconciliation & Logs)    │
  │  • DIM_MEMBERS    (PK: MEMBER_ID, DOB: DATE)  │   │  • VALIDATION_RESULTS                         │
  │  • DIM_PROVIDERS  (PK: PROVIDER_ID)           │   │    (Tracks RUN_ID, CHECK_NAME, FAILED_ROWS,   │
  │  • FACT_CLAIMS    (PK: CLAIM_ID, FK: MEMBER_ID│   │     PASS/FAIL status across layers)           │
  │                    & PROVIDER_ID,             │   └───────────────────────────────────────────────┘
  │                    IS_ORPHAN_MEMBER flag)     │
  └───────────────────────────────────────────────┘

```


## Layer-by-Layer Breakdown

| Layer / Schema | Purpose | Objects Inside | Key Design & QA Behavior |
| :--- | :--- | :--- | :--- |
| `RAW_STG` | Raw Landing Zone | `@HEALTHCARE_LOCAL_STAGE`, `STG_MEMBERS`, `STG_PROVIDERS`, `STG_CLAIMS` | All columns `VARCHAR` so malformed rows do not crash `COPY INTO`. |
| `DW_CURATED` | Analytics & Reporting Layer | `DIM_MEMBERS`, `DIM_PROVIDERS`, `FACT_CLAIMS` | Typed columns (`DATE`, `DECIMAL(12,2)`) with `IS_ORPHAN_MEMBER` flag. |
| `QA_AUDIT` | QA Gate & Observability | `VALIDATION_RESULTS`, `RUN_RAW_STG_CHECKS` | Logs automated check results and `PASS`/`FAIL` status per `RUN_ID`. |
