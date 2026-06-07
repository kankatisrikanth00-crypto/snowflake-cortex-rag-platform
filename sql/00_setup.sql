/* =============================================================================
   00_setup.sql  —  Production RAG platform on Snowflake Cortex
   -----------------------------------------------------------------------------
   Warehouse, database, schema, and a CONFIG row every later script reads (chunk
   size, overlap, top-k, embedding model, generation model). Using a CONFIG table
   instead of session variables means each script is runnable on its own.

   PRIVILEGES
   ----------
   - Generation (COMPLETE) needs the database role SNOWFLAKE.CORTEX_USER.
   - Embeddings (EMBED_TEXT_1024) need SNOWFLAKE.CORTEX_USER or
     SNOWFLAKE.CORTEX_EMBED_USER. Both granted to PUBLIC below (no-op if present).
   - Cortex Search service (optional, 04) needs CREATE CORTEX SEARCH SERVICE.

   REGION / TRIAL
   --------------
   Cortex AI functions (EMBED_TEXT_*, COMPLETE, Cortex Search) are region-gated
   and are NOT available on Snowflake free-trial accounts. On a trial, scripts
   00–02 run (setup, corpus, chunking helper) but 03 (embed), 04–05 (retrieve/
   generate), and 07 (eval) require a Cortex-enabled, non-trial account.
   Model availability: https://docs.snowflake.com/en/user-guide/snowflake-cortex/aisql-regional-availability
============================================================================= */

USE ROLE ACCOUNTADMIN;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE PUBLIC;

CREATE WAREHOUSE IF NOT EXISTS RAG_WH
  WAREHOUSE_SIZE = 'XSMALL'
  AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE
  COMMENT = 'Compute for the Cortex RAG platform';

CREATE DATABASE IF NOT EXISTS RAG_PLATFORM
  COMMENT = 'Production-shaped RAG on Snowflake Cortex: ingest, chunk, embed, retrieve, generate, evaluate';
CREATE SCHEMA IF NOT EXISTS RAG_PLATFORM.KB
  COMMENT = 'Knowledge base: documents, chunks, embeddings, retrieval/generation, eval';

USE WAREHOUSE RAG_WH;
USE DATABASE  RAG_PLATFORM;
USE SCHEMA    KB;

-- One config row drives the whole pipeline. Tweak once, here.
CREATE TABLE IF NOT EXISTS CONFIG (
    chunk_size   NUMBER,     -- characters per chunk
    overlap      NUMBER,     -- character overlap between chunks
    top_k        NUMBER,     -- retrieved chunks per query
    embed_model  STRING,     -- must match EMBED_TEXT_1024 (1024-dim models)
    gen_model    STRING      -- generation model for COMPLETE
);
DELETE FROM CONFIG;
-- chunk_size is small here because the seed docs are short (~600–800 chars) and
-- we want to demonstrate multi-chunk splitting + overlap. Raise it (e.g. 1500)
-- for real corpora.
INSERT INTO CONFIG (chunk_size, overlap, top_k, embed_model, gen_model)
VALUES (500, 80, 5, 'snowflake-arctic-embed-l-v2.0', 'claude-3-5-sonnet');

SELECT 'Setup complete.' AS status, * FROM CONFIG;
