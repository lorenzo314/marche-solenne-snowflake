"""Customers: loyalty customers grouped into RFM segments, from CUSTOMER_RFM.
The segments are computed in Snowflake and only counts and averages leave it:
the app never loads one row per customer. CUSTOMER_RFM holds no personal
data (age band instead of birth date)."""

import streamlit as st
from common import MARTS, euros, query

st.title("Loyalty customers")

# Segments from the 1-5 scores (5 = best) and the lapsed flag (no purchase in
# the last 90 days). Evaluated in this order; each customer gets one segment.
SEGMENTS = {
    "Lapsed": "No purchase in the last 90 days.",
    "Champions": "Bought recently and often (recency and frequency scores 4–5).",
    "Loyal": "Regular customers (recency and frequency scores 3 or more).",
    "Promising": "Bought recently, not often yet (recency score 4–5).",
    "At risk": "Used to buy often, not recently (frequency score 3 or more).",
    "Occasional": "Everyone else.",
}

segments = query(
    f"""
    SELECT region, age_band,
           CASE
               WHEN is_lapsed THEN 'Lapsed'
               WHEN recency_score >= 4 AND frequency_score >= 4 THEN 'Champions'
               WHEN recency_score >= 3 AND frequency_score >= 3 THEN 'Loyal'
               WHEN recency_score >= 4 THEN 'Promising'
               WHEN frequency_score >= 3 THEN 'At risk'
               ELSE 'Occasional'
           END AS segment,
           COUNT(*)::INT AS customer_count,
           SUM(ticket_count_365d)::INT AS ticket_count_365d,
           SUM(sales_amount_365d)::FLOAT AS sales_amount_365d,
           MAX(as_of_date)::DATE AS as_of_date
    FROM {MARTS}.customer_rfm
    GROUP BY ALL
    """
)
if segments.empty:
    st.warning("No customers are visible with your role.")
    st.stop()

st.caption(
    f"As of {segments['AS_OF_DATE'].max():%d %B %Y}. Customers are counted in the region "
    "of their main store (the store they visit most)."
)

regions = sorted(segments["REGION"].unique())
chosen_regions = st.sidebar.multiselect("Region", regions, default=regions)
selected = segments[segments["REGION"].isin(chosen_regions)]
if selected.empty:
    st.info("No customers for these filters.")
    st.stop()

# --- KPIs ---------------------------------------------------------------------
customers = selected["CUSTOMER_COUNT"].sum()
lapsed = selected.loc[selected["SEGMENT"] == "Lapsed", "CUSTOMER_COUNT"].sum()
c1, c2, c3 = st.columns(3)
c1.metric("Customers with a purchase", f"{customers:,}".replace(",", "\u202f"))
c2.metric("Lapsed (no purchase in 90 days)", f"{lapsed / customers:.1%}")
c3.metric("Sales per customer, last 365 days", euros(selected["SALES_AMOUNT_365D"].sum() / customers))

# --- Segments ------------------------------------------------------------------------
st.subheader("Segments")
by_segment = (
    selected.groupby("SEGMENT")[["CUSTOMER_COUNT", "TICKET_COUNT_365D", "SALES_AMOUNT_365D"]]
    .sum()
    .reindex(list(SEGMENTS))
    .dropna()
    .reset_index()
)
by_segment["SHARE"] = by_segment["CUSTOMER_COUNT"] / customers
by_segment["TICKETS_PER_CUSTOMER"] = by_segment["TICKET_COUNT_365D"] / by_segment["CUSTOMER_COUNT"]
by_segment["SALES_PER_CUSTOMER"] = by_segment["SALES_AMOUNT_365D"] / by_segment["CUSTOMER_COUNT"]
by_segment["DEFINITION"] = by_segment["SEGMENT"].map(SEGMENTS)
st.dataframe(
    by_segment[["SEGMENT", "CUSTOMER_COUNT", "SHARE", "TICKETS_PER_CUSTOMER", "SALES_PER_CUSTOMER", "DEFINITION"]],
    hide_index=True,
    column_config={
        "SEGMENT": "Segment",
        "CUSTOMER_COUNT": st.column_config.NumberColumn("Customers", format="%d"),
        "SHARE": st.column_config.ProgressColumn("Share", format="percent", min_value=0, max_value=1),
        "TICKETS_PER_CUSTOMER": st.column_config.NumberColumn("Tickets per customer (365 d)", format="%.1f"),
        "SALES_PER_CUSTOMER": st.column_config.NumberColumn("Sales per customer (365 d, EUR)", format="%.0f"),
        "DEFINITION": "Definition",
    },
)

# --- Age bands --------------------------------------------------------------------------
st.subheader("Segments by age band")
by_age = selected.groupby(["AGE_BAND", "SEGMENT"], as_index=False)["CUSTOMER_COUNT"].sum()
st.bar_chart(by_age, x="AGE_BAND", y="CUSTOMER_COUNT", color="SEGMENT", x_label="Age band", y_label="Customers")
