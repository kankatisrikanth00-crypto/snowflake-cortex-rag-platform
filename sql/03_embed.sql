/* =============================================================================
   03_embed.sql  —  Generate vector embeddings for chunks
   -----------------------------------------------------------------------------
   Populates CHUNKS.embedding with EMBED_TEXT_1024 using the model in CONFIG.
   Idempotent and incremental-friendly: only embeds rows where embedding IS NULL,
   so re-running after new chunks land (or after 06's re-index) embeds just those.

   Requires Cortex (SNOWFLAKE.CORTEX_USER / CORTEX_EMBED_USER) — not available on
   trial accounts. The CONFIG.embed_model must be a 1024-dim model to match the
   VECTOR(FLOAT, 1024) column and EMBED_TEXT_1024.
============================================================================= */

USE WAREHOUSE RAG_WH;
USE DATABASE  RAG_PLATFORM;
USE SCHEMA    KB;

UPDATE CHUNKS
SET embedding    = SNOWFLAKE.CORTEX.EMBED_TEXT_1024(
                       (SELECT embed_model FROM CONFIG), chunk_text),
    embedded_at  = CURRENT_TIMESTAMP()
WHERE embedding IS NULL;

SELECT 'Embedded.' AS status,
       COUNT(*)                                   AS total_chunks,
       COUNT(embedding)                           AS embedded,
       COUNT(*) - COUNT(embedding)                AS missing
FROM CHUNKS;
