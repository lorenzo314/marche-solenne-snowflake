"""Marché Solenne sales dashboard (Streamlit in Snowflake, container runtime).

Entry point: opens the viewer's session, shows who is signed in, and runs the
selected page. Pages are in views/.
"""

import streamlit as st
from common import open_session, query

st.set_page_config(page_title="Marché Solenne", page_icon=":material/storefront:", layout="wide")

# First, on every run: the caller's-rights connection (see common.py).
open_session()

who = query("SELECT CURRENT_USER() AS user_name, CURRENT_ROLE() AS role_name")
st.sidebar.caption(f"Signed in as **{who.at[0, 'USER_NAME']}** · role {who.at[0, 'ROLE_NAME']}")

page = st.navigation(
    [
        st.Page("views/overview.py", title="Sales overview", icon=":material/monitoring:", default=True),
        st.Page("views/store.py", title="Store detail", icon=":material/store:"),
        st.Page("views/categories.py", title="Categories", icon=":material/category:"),
        st.Page("views/reviews.py", title="Reviews", icon=":material/reviews:"),
        st.Page("views/customers.py", title="Customers", icon=":material/groups:"),
    ]
)
page.run()
