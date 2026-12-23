"""Shared helpers of the dashboard: the viewer's Snowflake session and cached queries.

Every query goes through the restricted caller's-rights connection: it runs as
the person looking at the app, with their default role. The region row access
policy and the PII masking therefore apply to the viewer, exactly as in a
worksheet. The app's own (owner's) connection is never used for data; its role
has no access to the marts at all (setup/12_dashboard.sql).
"""

import pandas as pd
import streamlit as st

MARTS = "SOLENNE_ANALYTICS.MARTS"
# A caller's-rights session starts on the viewer's DEFAULT warehouse. The app
# moves it to the BI warehouse, so the dashboard's cost stays in one place.
WAREHOUSE = "SOLENNE_BI_WH"
# Every query of the dashboard carries this tag, so its cost per viewer shows
# in SOLENNE_ADMIN.MONITORING.QUERY_CREDITS (workload 'dashboard').
QUERY_TAG = "solenne_dashboard"


def caller_session():
    """The viewer's Snowpark session (one per browser session)."""
    return st.connection("snowflake-callers-rights").session()


def open_session() -> None:
    """Called at the top of streamlit_app.py on every run: the token behind the
    caller's-rights connection is short-lived and must be used from the start.
    Moves the session to the BI warehouse and tags its queries (the tag is set
    once per session: Snowpark keeps the value it last set)."""
    session = caller_session()
    session.use_warehouse(WAREHOUSE)
    if session.query_tag != QUERY_TAG:
        session.query_tag = QUERY_TAG


# scope="session": cached results are never shared between viewers, who may see
# different rows of the same query.
@st.cache_data(ttl=600, scope="session", show_spinner="Querying Snowflake...")
def query(sql: str, params: tuple = ()) -> pd.DataFrame:
    """Run a query as the viewer; keep the result 10 minutes for this viewer."""
    return caller_session().sql(sql, params=list(params) if params else None).to_pandas()


def euros(value: float) -> str:
    """1234567.8 -> '1 234 568 €' (French grouping)."""
    return f"{value:,.0f} €".replace(",", "\u202f")
