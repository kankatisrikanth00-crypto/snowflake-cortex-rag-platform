/* =============================================================================
   02_chunk.sql  —  Split documents into overlapping, metadata-rich chunks
   -----------------------------------------------------------------------------
   Uses SNOWFLAKE.CORTEX.SPLIT_TEXT_RECURSIVE_CHARACTER (markdown-aware) with the
   chunk_size / overlap from CONFIG, then flattens the array into one row per
   chunk, carrying the parent document's metadata down so retrieval can filter on
   it. Overlap preserves context across chunk boundaries — a detail toy demos skip.

   SPLIT_TEXT_RECURSIVE_CHARACTER is a Cortex helper; like the other Cortex
   functions it is unavailable on trial accounts.
============================================================================= */

USE WAREHOUSE RAG_WH;
USE DATABASE  RAG_PLATFORM;
USE SCHEMA    KB;

CREATE TABLE IF NOT EXISTS CHUNKS (
    chunk_id     STRING,
    doc_id       STRING,
    chunk_index  NUMBER,
    chunk_text   STRING,
    title        STRING,
    source       STRING,
    category     STRING,
    char_len     NUMBER,
    token_est    NUMBER,                  -- ~chars/4, rough budget guide
    embedding    VECTOR(FLOAT, 1024),     -- filled by 03 (1024-dim model)
    embedded_at  TIMESTAMP_NTZ,           -- filled by 03
    doc_updated_at TIMESTAMP_NTZ,
    chunked_at   TIMESTAMP_NTZ
);

-- Re-runnable: rebuild chunks for the seed corpus.
DELETE FROM CHUNKS
WHERE doc_id IN (SELECT doc_id FROM DOCUMENTS WHERE source = 'seed');

INSERT INTO CHUNKS
    (chunk_id, doc_id, chunk_index, chunk_text, title, source, category,
     char_len, token_est, embedding, doc_updated_at, chunked_at)
SELECT
    d.doc_id || '_' || c.index            AS chunk_id,
    d.doc_id,
    c.index                               AS chunk_index,
    c.value::STRING                       AS chunk_text,
    d.title, d.source, d.category,
    LENGTH(c.value::STRING)               AS char_len,
    CEIL(LENGTH(c.value::STRING) / 4.0)   AS token_est,
    NULL                                  AS embedding,
    d.updated_at                          AS doc_updated_at,
    CURRENT_TIMESTAMP()                   AS chunked_at
FROM DOCUMENTS d,
     LATERAL FLATTEN(input => SNOWFLAKE.CORTEX.SPLIT_TEXT_RECURSIVE_CHARACTER(
         d.content,
         'markdown',
         (SELECT chunk_size FROM CONFIG),
         (SELECT overlap    FROM CONFIG)
     )) c
WHERE d.source = 'seed';

SELECT 'Chunked.' AS status,
       COUNT(*) AS chunks,
       COUNT(DISTINCT doc_id) AS docs,
       ROUND(AVG(char_len)) AS avg_chunk_chars
FROM CHUNKS;

SELECT chunk_id, title, char_len, LEFT(chunk_text, 80) AS preview
FROM CHUNKS ORDER BY doc_id, chunk_index LIMIT 20;
