/* =============================================================================
   01_load_documents.sql  —  Source documents (the knowledge base)
   -----------------------------------------------------------------------------
   A small but real corpus of data-engineering reference notes (markdown), each
   with metadata (title, source, category, updated_at). In production this table
   is fed by a stage / Snowpipe / connector; here we seed it inline so the lab is
   self-contained. The markdown headings matter — script 02 chunks on them.
============================================================================= */

USE WAREHOUSE RAG_WH;
USE DATABASE  RAG_PLATFORM;
USE SCHEMA    KB;

CREATE TABLE IF NOT EXISTS DOCUMENTS (
    doc_id      STRING,
    title       STRING,
    source      STRING,
    category    STRING,
    content     STRING,
    updated_at  TIMESTAMP_NTZ
);

-- Re-runnable seed.
DELETE FROM DOCUMENTS WHERE source = 'seed';

INSERT INTO DOCUMENTS (doc_id, title, source, category, content, updated_at)
SELECT column1, column2, 'seed', column3, column4, CURRENT_TIMESTAMP()
FROM VALUES
('DOC_DV', 'Data Vault 2.0', 'modeling',
$$# Data Vault 2.0

Data Vault 2.0 is an agile, scalable data modeling methodology designed for enterprise data warehouses. It separates the model into three core constructs: hubs, links, and satellites.

## Hubs
A hub stores the unique list of business keys for a concept (for example, customer or order). Each hub row holds a hash key derived from the business key, a load timestamp, and a record source. Hubs never store descriptive attributes.

## Links
A link models a relationship or transaction between two or more hubs. Like hubs, links use hash keys and are insert-only, which makes them resilient to changing relationships over time.

## Satellites
Satellites hold the descriptive, time-variant attributes for a hub or link. They track history using load timestamps and a hash diff that detects when attributes change. Splitting attributes across multiple satellites by rate of change or source system is a common optimization.

## Why teams use it
Data Vault separates the immutable business keys from volatile attributes, so the model absorbs source changes without rework. It is highly parallel-loadable and auditable, which suits regulated industries.$$),

('DOC_SNOWPIPE', 'Snowpipe and Continuous Ingestion', 'ingestion',
$$# Snowpipe and Continuous Ingestion

Snowpipe is Snowflake's serverless, continuous data ingestion service. It loads files from a stage into a target table within minutes of the files arriving, without a running warehouse.

## Auto-ingest
With cloud storage event notifications (for example an S3 event to an SQS queue), Snowpipe is triggered automatically as new files land. This removes the need to schedule COPY jobs.

## Snowpipe Streaming
Snowpipe Streaming writes rows directly into Snowflake using a client SDK, bypassing staged files for lower latency. It is well suited to event pipelines that previously landed many small files.

## Cost
Snowpipe billing is serverless and based on compute used per file plus a per-file overhead, so batching many tiny files is more expensive than fewer larger files.$$),

('DOC_MASKING', 'Dynamic Data Masking and Governance', 'governance',
$$# Dynamic Data Masking and Governance

Snowflake enforces column-level security with masking policies and row-level security with row access policies. Together with RBAC they form the core of data governance.

## Masking policies
A masking policy is a schema-level object that rewrites a column's value at query time based on the querying role. Sensitive columns such as email or SSN can return a redacted value to most roles and the real value to privileged roles.

## Row access policies
A row access policy filters which rows a role can see, enabling multi-tenant or regional data isolation in a shared table.

## Tag-based masking
Object tags can drive masking so that any column tagged PII automatically inherits the appropriate masking policy, scaling governance across thousands of columns.$$),

('DOC_CORTEX', 'Snowflake Cortex AI', 'ai',
$$# Snowflake Cortex AI

Snowflake Cortex provides managed AI functions that run inside Snowflake, so data never leaves the account. It covers large language model tasks and machine learning functions.

## LLM functions
COMPLETE generates text from a prompt using a chosen model. EMBED_TEXT_1024 returns a 1024-dimension vector embedding for semantic search. CLASSIFY and AI_CLASSIFY label text into categories.

## Cortex Search
Cortex Search is a managed retrieval service that handles embedding, indexing, and hybrid (vector plus keyword) search behind a single object, with incremental refresh driven by TARGET_LAG.

## Vector search building blocks
For custom pipelines, the VECTOR data type stores embeddings and VECTOR_COSINE_SIMILARITY ranks them, letting you build retrieval-augmented generation directly in SQL.$$),

('DOC_MEDALLION', 'Medallion Architecture', 'modeling',
$$# Medallion Architecture

The medallion architecture organizes a lakehouse into bronze, silver, and gold layers, each raising data quality and business readiness.

## Bronze
Bronze holds raw, append-only ingested data, preserving source fidelity for reprocessing and audit.

## Silver
Silver applies cleaning, conforming, deduplication, and joins to produce validated, query-ready entities.

## Gold
Gold contains business-level aggregates and dimensional models that serve BI dashboards and ML features. Keeping transformations layered makes lineage and debugging tractable.$$),

('DOC_STREAMS', 'Streams and Tasks for CDC', 'ingestion',
$$# Streams and Tasks for CDC

Snowflake Streams and Tasks provide native change data capture and scheduling for building incremental pipelines.

## Streams
A stream records the changes (inserts, updates, deletes) made to a table since the last time it was consumed, exposing them as a queryable change set with metadata columns.

## Tasks
A task runs SQL or a stored procedure on a schedule or when a stream has data. Tasks can be chained into directed acyclic graphs to orchestrate multi-step transformations.

## Incremental pattern
A common pattern is a stream on a source table feeding a task that merges only the changed rows downstream, so you reprocess deltas instead of full tables. This is ideal for keeping embeddings or aggregates fresh.$$)
;

SELECT doc_id, title, category, LENGTH(content) AS chars FROM DOCUMENTS WHERE source='seed' ORDER BY doc_id;
