/* =============================================================================
   07_evaluate.sql  —  Evaluate the RAG system (what toy demos never do)
   -----------------------------------------------------------------------------
   Two evaluations against a gold Q&A set:

   1. RETRIEVAL quality (no LLM): for each question, rank all chunks by similarity
      and find where the EXPECTED document first appears. Compute hit@k and MRR.

   2. ANSWER quality (LLM-as-judge): generate an answer from the top-k context,
      then have a model score groundedness (is it supported by the context?) and
      relevance (does it answer the question?) on 1–5 via structured output.

   All set-based. Requires Cortex (EMBED + COMPLETE/AI_COMPLETE) — trial accounts
   can't run this; it needs a Cortex-enabled account.
============================================================================= */

USE WAREHOUSE RAG_WH;
USE DATABASE  RAG_PLATFORM;
USE SCHEMA    KB;

-- Gold set: question -> the document that should answer it.
CREATE TABLE IF NOT EXISTS GOLD_QA (
    qid STRING, question STRING, expected_doc_id STRING
);
DELETE FROM GOLD_QA;
INSERT INTO GOLD_QA (qid, question, expected_doc_id) VALUES
 ('Q1','How do hubs, links, and satellites differ in Data Vault?','DOC_DV'),
 ('Q2','How does Snowpipe Streaming reduce ingestion latency?','DOC_SNOWPIPE'),
 ('Q3','What does a dynamic data masking policy do?','DOC_MASKING'),
 ('Q4','Which Cortex function returns vector embeddings?','DOC_CORTEX'),
 ('Q5','What are the bronze, silver, and gold layers?','DOC_MEDALLION'),
 ('Q6','How do streams capture changes for CDC?','DOC_STREAMS'),
 ('Q7','How does tag-based masking scale governance?','DOC_MASKING'),
 ('Q8','How can tasks be chained to orchestrate transformations?','DOC_STREAMS');

-- =========================== 1. RETRIEVAL METRICS ==========================
CREATE OR REPLACE TABLE EVAL_RETRIEVAL AS
WITH q AS (
    SELECT qid, question, expected_doc_id,
           SNOWFLAKE.CORTEX.EMBED_TEXT_1024((SELECT embed_model FROM CONFIG), question) AS qv
    FROM GOLD_QA
),
ranked AS (
    SELECT q.qid, q.expected_doc_id, c.doc_id,
           ROW_NUMBER() OVER (PARTITION BY q.qid
                              ORDER BY VECTOR_COSINE_SIMILARITY(c.embedding, q.qv) DESC) AS rnk
    FROM q, CHUNKS c
    WHERE c.embedding IS NOT NULL
),
first_hit AS (    -- best rank at which a chunk of the expected doc appears
    SELECT qid, MIN(rnk) AS first_expected_rank
    FROM ranked
    WHERE doc_id = expected_doc_id
    GROUP BY qid
)
SELECT
    g.qid, g.question, g.expected_doc_id,
    f.first_expected_rank,
    IFF(f.first_expected_rank <= (SELECT top_k FROM CONFIG), TRUE, FALSE) AS hit_at_k,
    IFF(f.first_expected_rank IS NULL, 0, 1.0 / f.first_expected_rank)    AS reciprocal_rank
FROM GOLD_QA g
LEFT JOIN first_hit f ON f.qid = g.qid;

CREATE OR REPLACE VIEW VW_RETRIEVAL_METRICS AS
SELECT
    (SELECT top_k FROM CONFIG)                       AS k,
    COUNT(*)                                         AS questions,
    ROUND(AVG(IFF(hit_at_k,1,0)), 3)                 AS hit_rate_at_k,
    ROUND(AVG(reciprocal_rank), 3)                   AS mrr
FROM EVAL_RETRIEVAL;

-- =========================== 2. ANSWER METRICS =============================
CREATE OR REPLACE TABLE EVAL_ANSWERS AS
WITH q AS (
    SELECT qid, question,
           SNOWFLAKE.CORTEX.EMBED_TEXT_1024((SELECT embed_model FROM CONFIG), question) AS qv
    FROM GOLD_QA
),
ranked AS (
    SELECT q.qid, q.question, c.title, c.chunk_text,
           ROW_NUMBER() OVER (PARTITION BY q.qid
                              ORDER BY VECTOR_COSINE_SIMILARITY(c.embedding, q.qv) DESC) AS rnk
    FROM q, CHUNKS c
    WHERE c.embedding IS NOT NULL
),
ctx AS (
    SELECT qid, ANY_VALUE(question) AS question,
           LISTAGG('[' || rnk || '] (' || title || ') ' || chunk_text, CHR(10)||CHR(10))
                WITHIN GROUP (ORDER BY rnk) AS context
    FROM ranked
    WHERE rnk <= (SELECT top_k FROM CONFIG)
    GROUP BY qid
),
ans AS (
    SELECT qid, question, context,
           SNOWFLAKE.CORTEX.COMPLETE((SELECT gen_model FROM CONFIG),
               'Answer the QUESTION using ONLY the CONTEXT, citing [n]. If absent, say '
               || 'you don''t know.' || CHR(10) || 'CONTEXT:' || CHR(10) || context
               || CHR(10) || 'QUESTION: ' || question || CHR(10) || 'ANSWER:') AS answer
    FROM ctx
),
judged AS (
    SELECT a.qid, a.question, a.answer,
           TRY_PARSE_JSON(AI_COMPLETE(
               model  => (SELECT gen_model FROM CONFIG),
               prompt => ARRAY_CONSTRUCT(OBJECT_CONSTRUCT('role','user','content',
                   'Score the ANSWER for GROUNDEDNESS (supported by CONTEXT, 1-5) and '
                   || 'RELEVANCE (answers the QUESTION, 1-5).' || CHR(10)
                   || 'QUESTION: ' || a.question || CHR(10)
                   || 'CONTEXT: '  || a.context  || CHR(10)
                   || 'ANSWER: '   || a.answer)),
               response_format => {
                   'type':'json',
                   'schema': {'type':'object','properties': {
                       'groundedness':{'type':'number'},
                       'relevance':{'type':'number'},
                       'reason':{'type':'string'}},
                       'required':['groundedness','relevance','reason']}}
           )::STRING) AS verdict
    FROM ans a
)
SELECT qid, question, answer,
       verdict:groundedness::NUMBER AS groundedness,
       verdict:relevance::NUMBER    AS relevance,
       verdict:reason::STRING       AS reason
FROM judged;

CREATE OR REPLACE VIEW VW_ANSWER_METRICS AS
SELECT
    COUNT(*)                                         AS questions,
    ROUND(AVG(groundedness), 2)                      AS avg_groundedness,
    ROUND(AVG(relevance), 2)                         AS avg_relevance,
    ROUND(AVG(IFF(groundedness >= 4, 1, 0)), 3)      AS pct_well_grounded
FROM EVAL_ANSWERS;

-- Scorecards
SELECT * FROM VW_RETRIEVAL_METRICS;
SELECT * FROM VW_ANSWER_METRICS;
SELECT qid, hit_at_k, first_expected_rank, ROUND(reciprocal_rank,3) rr FROM EVAL_RETRIEVAL ORDER BY qid;
SELECT qid, groundedness, relevance, LEFT(answer,80) AS answer_preview FROM EVAL_ANSWERS ORDER BY qid;
