-- =============================================================================
-- 03_qa_raw_checks.sql
-- Purpose : Data quality checks on the RAW_STG landing tables.
-- Run in  : Snowsight (SnowSQL splits procedure bodies on semicolons).
-- Usage   : CALL QA_AUDIT.RUN_RAW_STG_CHECKS('RUN_YYYY_MM_DD_NN')
-- Output  : One row per check, written to QA_AUDIT.VALIDATION_RESULTS and
--           also returned to the caller. STATUS is PASS when the failed
--           row count is 0, otherwise FAIL.
-- Re-runs : Safe. Rows for the same RUN_ID from RAW_STG are replaced.
-- =============================================================================
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE COMPUTE_WH;
USE DATABASE HEALTHCARE_MIGRATION_DB;

CREATE OR REPLACE PROCEDURE QA_AUDIT.RUN_RAW_STG_CHECKS(RUN_ID VARCHAR)
RETURNS TABLE (RUN_ID VARCHAR, CHECK_NAME VARCHAR, TARGET_OBJECT VARCHAR,
               FAILED_ROW_COUNT NUMBER, STATUS VARCHAR)
LANGUAGE SQL
AS
$$
BEGIN
  -- Make the run repeatable: remove earlier RAW_STG results for this RUN_ID.
  -- Results for other layers (for example DW_CURATED) under the same RUN_ID
  -- are kept, because the filter only matches targets starting with RAW_STG.
  DELETE FROM QA_AUDIT.VALIDATION_RESULTS
   WHERE RUN_ID = :RUN_ID AND TARGET_OBJECT LIKE 'RAW_STG.%';

  -- Run all checks in one statement. CTE "c" returns one row per check with
  -- its failed row count in column N. The final SELECT adds PASS or FAIL.
  INSERT INTO QA_AUDIT.VALIDATION_RESULTS (RUN_ID, CHECK_NAME, TARGET_OBJECT, FAILED_ROW_COUNT, STATUS)
  WITH c AS (

    -- CHECK 1: Referential integrity, claims to members.
    -- Counts claims whose MEMBER_ID has no match in STG_MEMBERS.
    -- Expected today: 1 (claim C303 points at orphan member M999).
    SELECT 'ORPHAN_MEMBER_ID' AS CHECK_NAME, 'RAW_STG.STG_CLAIMS' AS TARGET_OBJECT,
      (SELECT COUNT(*) FROM RAW_STG.STG_CLAIMS c
        WHERE NOT EXISTS (SELECT 1 FROM RAW_STG.STG_MEMBERS m
                          WHERE TRIM(m.MEMBER_ID) = TRIM(c.MEMBER_ID))) AS N
    UNION ALL

    -- CHECK 2: Referential integrity, claims to providers.
    -- Counts claims whose PROVIDER_ID has no match in STG_PROVIDERS.
    SELECT 'ORPHAN_PROVIDER_ID', 'RAW_STG.STG_CLAIMS',
      (SELECT COUNT(*) FROM RAW_STG.STG_CLAIMS c
        WHERE NOT EXISTS (SELECT 1 FROM RAW_STG.STG_PROVIDERS p
                          WHERE TRIM(p.PROVIDER_ID) = TRIM(c.PROVIDER_ID)))
    UNION ALL

    -- CHECK 3: Required keys are present.
    -- Counts rows where a key is NULL or only spaces, across all three tables:
    -- claims (CLAIM_ID, MEMBER_ID, PROVIDER_ID), members (MEMBER_ID) and
    -- providers (PROVIDER_ID). NULLIF turns blank text into NULL for the test.
    SELECT 'NULL_OR_BLANK_KEYS', 'RAW_STG.*',
      (SELECT COUNT(*) FROM RAW_STG.STG_CLAIMS
        WHERE NULLIF(TRIM(CLAIM_ID),'') IS NULL OR NULLIF(TRIM(MEMBER_ID),'') IS NULL
           OR NULLIF(TRIM(PROVIDER_ID),'') IS NULL)
      + (SELECT COUNT(*) FROM RAW_STG.STG_MEMBERS WHERE NULLIF(TRIM(MEMBER_ID),'') IS NULL)
      + (SELECT COUNT(*) FROM RAW_STG.STG_PROVIDERS WHERE NULLIF(TRIM(PROVIDER_ID),'') IS NULL)
    UNION ALL

    -- CHECK 4: Claim ID uniqueness.
    -- For each CLAIM_ID that appears more than once, counts the extra copies
    -- (cnt - 1). Blank IDs are skipped here because check 3 already flags them.
    SELECT 'DUPLICATE_CLAIM_ID', 'RAW_STG.STG_CLAIMS',
      COALESCE((SELECT SUM(cnt - 1) FROM (
        SELECT COUNT(*) AS cnt FROM RAW_STG.STG_CLAIMS
        WHERE NULLIF(TRIM(CLAIM_ID),'') IS NOT NULL
        GROUP BY TRIM(CLAIM_ID) HAVING COUNT(*) > 1)), 0)
    UNION ALL

    -- CHECK 5: Allowed values for CLAIM_STATUS.
    -- The raw table has no claim type column, so this validates CLAIM_STATUS.
    -- Edit the IN list if the business adds new statuses.
    SELECT 'INVALID_CLAIM_TYPES', 'RAW_STG.STG_CLAIMS',
      (SELECT COUNT(*) FROM RAW_STG.STG_CLAIMS
        WHERE UPPER(TRIM(COALESCE(CLAIM_STATUS,''))) NOT IN ('PAID','PENDING','DENIED','APPROVED'))
    UNION ALL

    -- CHECK 6: Values will convert to the curated types.
    -- Raw columns are all VARCHAR. TRY_TO_* returns NULL instead of an error
    -- when conversion fails, so this counts rows that would fail to load into
    -- DATE and DECIMAL(12,2) columns in DW_CURATED.
    SELECT 'INVALID_DATE_OR_AMOUNT', 'RAW_STG.STG_CLAIMS',
      (SELECT COUNT(*) FROM RAW_STG.STG_CLAIMS
        WHERE TRY_TO_DATE(CLAIM_DATE) IS NULL OR TRY_TO_DECIMAL(CLAIM_AMOUNT, 12, 2) IS NULL)
  )
  SELECT :RUN_ID, CHECK_NAME, TARGET_OBJECT, N, IFF(N = 0, 'PASS', 'FAIL') FROM c;

  -- Return this run's RAW_STG results so CALL shows them immediately.
  LET res RESULTSET := (
    SELECT RUN_ID, CHECK_NAME, TARGET_OBJECT, FAILED_ROW_COUNT, STATUS
    FROM QA_AUDIT.VALIDATION_RESULTS
    WHERE RUN_ID = :RUN_ID AND TARGET_OBJECT LIKE 'RAW_STG.%'
    ORDER BY CHECK_NAME);
  RETURN TABLE(res);
END;
$$;
