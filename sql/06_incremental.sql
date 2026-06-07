/* =============================================================================
   06_incremental.sql  —  Keep the index fresh with Streams + Tasks (CDC)
   -----------------------------------------------------------------------------
   Real RAG isn't load-once. A STREAM on DOCUMENTS captures inserts/updates/
   deletes; REINDEX_CHANGED re-chunks and re-embeds ONLY the changed documents
   (and drops chunks for deleted ones); a TASK runs it whenever the stream has
   data. You reprocess deltas, not the whole corpus — the same Streams/Tasks
   pattern data engineers use for incremental marts.

   Requires Cortex for the embed step (trial accounts: the stream/task/chunk
   logic is valid, but the embed UPDATE needs a Cortex-enabled account).
============================================================================= */

USE WAREHOUSE RAG_WH;
USE DATABASE  RAG_PLATFORM;
USE SCHEMA    KB;

-- Change stream on the source documents.
CREATE STREAM IF NOT EXISTS DOC_STREAM ON TABLE DOCUMENTS;

CREATE OR REPLACE PROCEDURE REINDEX_CHANGED()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    n NUMBER DEFAULT 0;
BEGIN
    -- Consume the stream into a temp set of changed doc_ids (CTAS advances offset).
    CREATE OR REPLACE TEMPORARY TABLE _chg AS
        SELECT DISTINCT doc_id FROM DOC_STREAM;

    -- Drop existing chunks for every changed doc (covers update + delete).
    DELETE FROM CHUNKS WHERE doc_id IN (SELECT doc_id FROM _chg);

    -- Re-chunk the changed docs that STILL EXIST (deleted docs produce nothing).
    INSERT INTO CHUNKS
        (chunk_id, doc_id, chunk_index, chunk_text, title, source, category,
         char_len, token_est, embedding, embedded_at, doc_updated_at, chunked_at)
    SELECT
        d.doc_id || '_' || c.index, d.doc_id, c.index, c.value::STRING,
        d.title, d.source, d.category,
        LENGTH(c.value::STRING), CEIL(LENGTH(c.value::STRING)/4.0),
        NULL, NULL, d.updated_at, CURRENT_TIMESTAMP()
    FROM DOCUMENTS d
    JOIN _chg ON _chg.doc_id = d.doc_id,
         LATERAL FLATTEN(input => SNOWFLAKE.CORTEX.SPLIT_TEXT_RECURSIVE_CHARACTER(
             d.content, 'markdown',
             (SELECT chunk_size FROM CONFIG), (SELECT overlap FROM CONFIG))) c;

    -- Embed only the new (NULL-embedding) chunks.
    UPDATE CHUNKS
    SET embedding   = SNOWFLAKE.CORTEX.EMBED_TEXT_1024((SELECT embed_model FROM CONFIG), chunk_text),
        embedded_at = CURRENT_TIMESTAMP()
    WHERE embedding IS NULL;

    n := (SELECT COUNT(*) FROM _chg);
    RETURN 'Reindexed ' || n || ' changed document(s).';
END;
$$;

-- Run it automatically whenever the stream has changes.
CREATE OR REPLACE TASK REINDEX_TASK
  WAREHOUSE = RAG_WH
  SCHEDULE  = '60 MINUTE'
  WHEN SYSTEM$STREAM_HAS_DATA('DOC_STREAM')
AS
  CALL REINDEX_CHANGED();

ALTER TASK REINDEX_TASK RESUME;

-- ---------------------------------------------------------------------------
-- Demo: change one doc + add a new one, then re-index just those two.
-- ---------------------------------------------------------------------------
UPDATE DOCUMENTS
SET content = content || CHR(10) || CHR(10)
              || '## Error handling' || CHR(10)
              || 'Failed files are tracked in COPY_HISTORY and can be retried idempotently.',
    updated_at = CURRENT_TIMESTAMP()
WHERE doc_id = 'DOC_SNOWPIPE';

INSERT INTO DOCUMENTS (doc_id, title, source, category, content, updated_at)
VALUES ('DOC_TIMETRAVEL', 'Time Travel and Cloning', 'seed', 'platform',
$$# Time Travel and Cloning
Time Travel lets you query or restore data as of a past point within the retention period. Zero-copy cloning creates instant, storage-free copies of tables, schemas, or databases for testing.$$,
        CURRENT_TIMESTAMP());

CALL REINDEX_CHANGED();

SELECT 'After reindex' AS status, COUNT(*) AS chunks, COUNT(DISTINCT doc_id) AS docs
FROM CHUNKS;
