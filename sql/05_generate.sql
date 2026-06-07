/* =============================================================================
   05_generate.sql  —  Grounded generation with citations (the "G" in RAG)
   -----------------------------------------------------------------------------
   ASK_RAG retrieves top-k chunks, builds a numbered context, and asks COMPLETE to
   answer using ONLY that context with inline [n] citations — and to refuse when
   the answer isn't present (anti-hallucination). Every call is logged to
   RAG_QUERIES for observability (feed this into project #3 if you like).

   Returns an OBJECT: { question, answer, sources:[{n,chunk_id,title,score}] }.
   Requires Cortex (COMPLETE + EMBED_TEXT_1024) — not available on trial accounts.
============================================================================= */

USE WAREHOUSE RAG_WH;
USE DATABASE  RAG_PLATFORM;
USE SCHEMA    KB;

CREATE TABLE IF NOT EXISTS RAG_QUERIES (
    asked_at    TIMESTAMP_NTZ,
    question    STRING,
    category    STRING,
    top_k       NUMBER,
    answer      STRING,
    sources     VARIANT
);

CREATE OR REPLACE PROCEDURE ASK_RAG(question STRING, k NUMBER, category STRING)
RETURNS VARIANT
LANGUAGE SQL
AS
$$
DECLARE
    context_str STRING;
    sources     VARIANT;
    answer      STRING;
BEGIN
    -- Retrieve top-k once into a temp table so we can build BOTH the prompt
    -- context and the structured source list from the same ranked set.
    CREATE OR REPLACE TEMPORARY TABLE _rag_hits AS
        WITH q AS (
            SELECT SNOWFLAKE.CORTEX.EMBED_TEXT_1024(
                       (SELECT embed_model FROM CONFIG), :question) AS qv
        )
        SELECT ROW_NUMBER() OVER (ORDER BY VECTOR_COSINE_SIMILARITY(c.embedding, q.qv) DESC) AS n,
               c.chunk_id, c.title, c.chunk_text,
               VECTOR_COSINE_SIMILARITY(c.embedding, q.qv) AS score
        FROM CHUNKS c, q
        WHERE c.embedding IS NOT NULL
          AND (:category IS NULL OR c.category = :category)
        QUALIFY n <= :k;

    context_str := (SELECT LISTAGG('[' || n || '] (' || title || ') ' || chunk_text,
                                   CHR(10) || CHR(10)) WITHIN GROUP (ORDER BY n)
                    FROM _rag_hits);

    sources := (SELECT ARRAY_AGG(OBJECT_CONSTRUCT(
                          'n', n, 'chunk_id', chunk_id, 'title', title,
                          'score', ROUND(score, 4))) WITHIN GROUP (ORDER BY n)
                FROM _rag_hits);

    answer := (SELECT SNOWFLAKE.CORTEX.COMPLETE(
                  (SELECT gen_model FROM CONFIG),
                  'You are a precise assistant. Answer the QUESTION using ONLY the '
                  || 'CONTEXT below. Cite supporting sources inline as [n]. If the '
                  || 'answer is not contained in the context, reply exactly: '
                  || '"I don''t know based on the provided documents."'
                  || CHR(10) || CHR(10) || 'CONTEXT:' || CHR(10) || :context_str
                  || CHR(10) || CHR(10) || 'QUESTION: ' || :question
                  || CHR(10) || 'ANSWER:'));

    INSERT INTO RAG_QUERIES (asked_at, question, category, top_k, answer, sources)
        SELECT CURRENT_TIMESTAMP(), :question, :category, :k, :answer, :sources;

    RETURN (SELECT OBJECT_CONSTRUCT('question', :question, 'answer', :answer,
                                    'sources', :sources));
END;
$$;

-- Ask something answerable from the corpus:
CALL ASK_RAG('How does Snowpipe Streaming lower ingestion latency?', 5, NULL);

-- Ask something NOT in the corpus (should refuse, not hallucinate):
CALL ASK_RAG('What is the airspeed velocity of an unladen swallow?', 5, NULL);

-- Review the audit log:
SELECT asked_at, question, top_k, LEFT(answer, 120) AS answer_preview
FROM RAG_QUERIES ORDER BY asked_at DESC;
