# Cortex RAG Platform (Snowflake)

A **production-shaped Retrieval-Augmented Generation pipeline** built entirely on
Snowflake Cortex — not a toy chatbot. It ingests documents, chunks them with
overlap, embeds them into a native `VECTOR` store, retrieves with metadata
filtering, generates grounded answers **with citations**, keeps the index fresh
with **Streams + Tasks**, and — the part most demos skip — **evaluates itself**
(retrieval hit@k / MRR and LLM-as-judge answer quality).

> Context: I run a Snowflake Cortex RAG chatbot in production at work. This is the
> public, engineered version of that — the pipeline, the incremental refresh, and
> the evaluation harness behind a real RAG system, not a 20-line `COMPLETE` wrapper.

## Toy chatbot vs. this platform

| Concern | Typical demo | This platform |
|---|---|---|
| Chunking | none / fixed split | markdown-aware, configurable size + **overlap** |
| Vector store | in-memory / external | native Snowflake `VECTOR(FLOAT,1024)` |
| Retrieval | top-k only | top-k **+ metadata filtering**; DIY vectors **and** managed Cortex Search |
| Grounding | "answer this" | context-only prompt, **inline [n] citations**, refuses when unknown |
| Freshness | reload everything | **Streams + Tasks** re-embed only changed docs |
| Observability | none | every call logged to `RAG_QUERIES` |
| **Evaluation** | **none** | **retrieval hit@k / MRR + LLM-as-judge groundedness & relevance** |

## Architecture

```mermaid
flowchart LR
    DOCS[DOCUMENTS] -->|SPLIT_TEXT_RECURSIVE_CHARACTER| CH[CHUNKS + metadata]
    CH -->|EMBED_TEXT_1024| VEC[(VECTOR store)]
    Q[User question] -->|EMBED_TEXT_1024| R{Retrieve}
    VEC --> R
    R -->|VECTOR_COSINE_SIMILARITY + filter| TOPK[Top-k chunks]
    TOPK -->|grounded prompt| GEN[COMPLETE] --> ANS[Answer + citations]
    ANS --> LOG[RAG_QUERIES]
    DOCS -. Stream+Task .-> CH
    GOLD[GOLD_QA] --> EVAL[hit@k · MRR · LLM-judge]
    VEC --> EVAL
    CH -. managed .-> CSS[Cortex Search Service]
```

## Repository layout

```
snowflake-cortex-rag-platform/
├── sql/
│   ├── 00_setup.sql        warehouse/db/schema + CONFIG (chunk size, top-k, models)
│   ├── 01_load_documents.sql  DOCUMENTS + seed corpus (data-engineering notes)
│   ├── 02_chunk.sql        markdown-aware overlapping chunking -> CHUNKS
│   ├── 03_embed.sql        EMBED_TEXT_1024 -> VECTOR column (idempotent)
│   ├── 04_retrieve.sql     SEARCH_CHUNKS proc (cosine + filter) + Cortex Search service
│   ├── 05_generate.sql     ASK_RAG: retrieve -> grounded prompt -> COMPLETE -> answer+citations
│   ├── 06_incremental.sql  Stream + Task: re-chunk/re-embed only changed docs
│   ├── 07_evaluate.sql     retrieval hit@k/MRR + LLM-as-judge answer quality
│   └── 99_teardown.sql
├── streamlit/rag_app.py    chat UI (citations + retrieved chunks) + evaluation tab
└── docs/screenshots/
```

## Prerequisites

- A **Cortex-enabled, non-trial** Snowflake account. Cortex AI functions
  (`EMBED_TEXT_1024`, `COMPLETE`, `SPLIT_TEXT_RECURSIVE_CHARACTER`, Cortex Search)
  are region-gated and **not available on free-trial accounts** — on a trial,
  `00`–`02` run but `03`–`07` need Cortex.
- `SNOWFLAKE.CORTEX_USER` (granted to PUBLIC in `00`). Cortex Search also needs
  `CREATE CORTEX SEARCH SERVICE`.

## Run it

```
00_setup → 01_load_documents → 02_chunk → 03_embed → 04_retrieve
   → 05_generate → 06_incremental (optional) → 07_evaluate
```

Each script ends with a `SELECT` showing results. Highlights:
- **`05`** — `ASK_RAG('How does Snowpipe Streaming lower latency?', 5, NULL)` returns
  a grounded, cited answer; the out-of-corpus question returns "I don't know".
- **`07`** — `VW_RETRIEVAL_METRICS` (hit@k, MRR) and `VW_ANSWER_METRICS`
  (avg groundedness/relevance, % well-grounded).

Then build the Streamlit app (Snowsight → Projects → Streamlit) on
`RAG_PLATFORM` / `KB` / `RAG_WH` with [`streamlit/rag_app.py`](streamlit/rag_app.py).

## Design notes

- **CONFIG-driven**: chunk size, overlap, top-k, embedding model, and generation
  model live in one `CONFIG` row — no session variables, so every script is
  standalone.
- **Two retrieval paths**: `SEARCH_CHUNKS` (you own embeddings, scoring, filters)
  and a managed `CORTEX SEARCH SERVICE` (hybrid search + auto-refresh). Pick per
  use case.
- **Embedding model ↔ dimension**: `EMBED_TEXT_1024` + `VECTOR(FLOAT,1024)` +
  a 1024-dim model (`snowflake-arctic-embed-l-v2.0`) must agree.
- **Incremental, not full reload**: the Stream/Task only re-embeds changed docs —
  embeddings are the expensive part.
- **Evaluation is first-class**: retrieval quality is measured without an LLM
  (hit@k/MRR vs a gold set); answer quality uses an LLM judge with structured
  output. This is what lets you tune chunk size / top-k / model with evidence.
- **Pairs with the LLM-observability project**: log `RAG_QUERIES` (or `ASK_RAG`
  token usage) into that project's `LLM_EVENTS` for cost/latency/anomaly tracking.
