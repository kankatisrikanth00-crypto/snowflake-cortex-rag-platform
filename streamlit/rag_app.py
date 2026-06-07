# =============================================================================
# rag_app.py  —  Streamlit-in-Snowflake RAG chat with citations + eval
# -----------------------------------------------------------------------------
# Run sql/00–05 (06/07 optional). Then Snowsight: Projects > Streamlit >
# + Streamlit App, on RAG_PLATFORM / KB / RAG_WH, and paste this in.
#
# Tabs: Ask (grounded answer + sources + retrieved chunks) · Evaluation (metrics)
# =============================================================================
import streamlit as st
from snowflake.snowpark.context import get_active_session

st.set_page_config(page_title="Cortex RAG", layout="wide")
session = get_active_session()

st.title("🔎 Cortex RAG Platform")
st.caption("Retrieval-augmented answers over a Snowflake-native vector store — with citations and evaluation.")

@st.cache_data(ttl=120)
def df(sql):
    return session.sql(sql).to_pandas()

tab_ask, tab_eval = st.tabs(["💬 Ask", "📏 Evaluation"])

# --------------------------------------------------------------------- Ask ---
with tab_ask:
    cats = ["(all)"] + df(
        "SELECT DISTINCT category FROM RAG_PLATFORM.KB.CHUNKS ORDER BY 1"
    )["CATEGORY"].dropna().tolist()
    c1, c2 = st.columns([3, 1])
    question = c1.text_input("Ask a question about the knowledge base:",
                             "How does Snowpipe Streaming reduce ingestion latency?")
    category = c2.selectbox("Filter category", cats)
    k = st.slider("Top-k chunks", 1, 10, 5)

    if st.button("Ask", type="primary") and question:
        cat_sql = "NULL" if category == "(all)" else f"'{category}'"
        q = question.replace("'", "''")
        # ASK_RAG returns an OBJECT {answer, sources}
        res = session.sql(
            f"CALL RAG_PLATFORM.KB.ASK_RAG('{q}', {k}, {cat_sql})"
        ).collect()[0][0]
        import json
        obj = json.loads(res) if isinstance(res, str) else res

        st.markdown("### Answer")
        st.write(obj.get("answer", ""))

        st.markdown("### Sources")
        for s in obj.get("sources", []):
            with st.expander(f"[{s['n']}] {s['title']}  ·  score {s['score']}"):
                chunk = df(
                    f"SELECT chunk_text FROM RAG_PLATFORM.KB.CHUNKS "
                    f"WHERE chunk_id = '{s['chunk_id']}'"
                )
                if not chunk.empty:
                    st.write(chunk.iloc[0]["CHUNK_TEXT"])

    st.divider()
    st.caption("Recent questions")
    st.dataframe(
        df("""SELECT asked_at, question, top_k, LEFT(answer,100) AS answer
               FROM RAG_PLATFORM.KB.RAG_QUERIES ORDER BY asked_at DESC LIMIT 10"""),
        use_container_width=True, hide_index=True)

# -------------------------------------------------------------- Evaluation ---
with tab_eval:
    st.subheader("Retrieval quality")
    rm = df("SELECT * FROM RAG_PLATFORM.KB.VW_RETRIEVAL_METRICS")
    if not rm.empty:
        r = rm.iloc[0]
        a, b, c = st.columns(3)
        a.metric(f"Hit@{int(r['K'])}", f"{r['HIT_RATE_AT_K']:.0%}")
        b.metric("MRR", f"{r['MRR']:.3f}")
        c.metric("Questions", int(r["QUESTIONS"]))
    st.dataframe(df("""SELECT qid, hit_at_k, first_expected_rank,
                              ROUND(reciprocal_rank,3) AS rr
                       FROM RAG_PLATFORM.KB.EVAL_RETRIEVAL ORDER BY qid"""),
                 use_container_width=True, hide_index=True)

    st.subheader("Answer quality (LLM-as-judge)")
    am = df("SELECT * FROM RAG_PLATFORM.KB.VW_ANSWER_METRICS")
    if not am.empty:
        a = am.iloc[0]
        x, y, z = st.columns(3)
        x.metric("Avg groundedness", f"{a['AVG_GROUNDEDNESS']:.2f}/5")
        y.metric("Avg relevance", f"{a['AVG_RELEVANCE']:.2f}/5")
        z.metric("% well-grounded", f"{a['PCT_WELL_GROUNDED']:.0%}")
    st.dataframe(df("""SELECT qid, groundedness, relevance, reason
                       FROM RAG_PLATFORM.KB.EVAL_ANSWERS ORDER BY qid"""),
                 use_container_width=True, hide_index=True)
