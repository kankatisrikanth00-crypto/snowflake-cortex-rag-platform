/* =============================================================================
   04_retrieve.sql  —  Two retrieval paths: DIY vectors + managed Cortex Search
   -----------------------------------------------------------------------------
   PATH A (full control): SEARCH_CHUNKS proc embeds the query once, ranks stored
   chunk vectors with VECTOR_COSINE_SIMILARITY, applies an optional metadata
   filter, returns top-k. You own the embedding model, index, and scoring.

   PATH B (managed): a CORTEX SEARCH SERVICE handles embedding + hybrid (vector +
   keyword) indexing + incremental refresh behind one object; query it with
   SEARCH_PREVIEW. Less code, less control.

   Both need Cortex (unavailable on trial accounts).
============================================================================= */

USE WAREHOUSE RAG_WH;
USE DATABASE  RAG_PLATFORM;
USE SCHEMA    KB;

-- ---------------------------------------------------------------------------
-- PATH A — vector similarity retrieval with optional category filter.
-- Embeds the query ONCE (CTE), then ranks. Pass category => NULL for no filter.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE SEARCH_CHUNKS(query STRING, k NUMBER, category STRING)
RETURNS TABLE(chunk_id STRING, doc_id STRING, title STRING, category STRING,
              chunk_text STRING, score FLOAT)
LANGUAGE SQL
AS
$$
DECLARE
    res RESULTSET;
BEGIN
    res := (
        WITH q AS (
            SELECT SNOWFLAKE.CORTEX.EMBED_TEXT_1024(
                       (SELECT embed_model FROM CONFIG), :query) AS qv
        )
        SELECT c.chunk_id, c.doc_id, c.title, c.category, c.chunk_text,
               VECTOR_COSINE_SIMILARITY(c.embedding, q.qv) AS score
        FROM CHUNKS c, q
        WHERE c.embedding IS NOT NULL
          AND (:category IS NULL OR c.category = :category)
        ORDER BY score DESC
        LIMIT :k
    );
    RETURN TABLE(res);
END;
$$;

-- Try it:
CALL SEARCH_CHUNKS('How does Snowpipe reduce ingestion latency?', 5, NULL);
-- Filtered to one category:
CALL SEARCH_CHUNKS('How is sensitive data protected?', 5, 'governance');

-- ---------------------------------------------------------------------------
-- PATH B — managed Cortex Search service (builds its own embeddings/index).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE CORTEX SEARCH SERVICE CHUNK_SEARCH
  ON chunk_text
  ATTRIBUTES doc_id, title, category
  WAREHOUSE = RAG_WH
  TARGET_LAG = '1 hour'
  EMBEDDING_MODEL = 'snowflake-arctic-embed-l-v2.0'
AS (
  SELECT chunk_text, chunk_id, doc_id, title, category FROM CHUNKS
);

-- Query the service (SEARCH_PREVIEW is the SQL way to test; apps use the REST/
-- Python API). Returns JSON with a 'results' array.
SELECT PARSE_JSON(
  SNOWFLAKE.CORTEX.SEARCH_PREVIEW(
    'RAG_PLATFORM.KB.CHUNK_SEARCH',
    '{
       "query": "how do streams and tasks enable incremental pipelines",
       "columns": ["chunk_text", "title", "doc_id"],
       "limit": 5
     }'
  )
)['results'] AS results;

-- With a metadata filter:
SELECT PARSE_JSON(
  SNOWFLAKE.CORTEX.SEARCH_PREVIEW(
    'RAG_PLATFORM.KB.CHUNK_SEARCH',
    '{
       "query": "how is sensitive data protected",
       "columns": ["chunk_text", "title", "doc_id"],
       "filter": {"@eq": {"category": "governance"}},
       "limit": 5
     }'
  )
)['results'] AS results;
