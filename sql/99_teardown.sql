/* =============================================================================
   99_teardown.sql  —  Remove everything this lab created
============================================================================= */
USE ROLE ACCOUNTADMIN;
USE DATABASE RAG_PLATFORM;
USE SCHEMA   KB;

ALTER TASK IF EXISTS REINDEX_TASK SUSPEND;
DROP CORTEX SEARCH SERVICE IF EXISTS CHUNK_SEARCH;

DROP DATABASE  IF EXISTS RAG_PLATFORM;   -- drops tables, views, procs, stream, task, service
DROP WAREHOUSE IF EXISTS RAG_WH;

SELECT 'Teardown complete. RAG_PLATFORM and RAG_WH removed.' AS status;
