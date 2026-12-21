"""Reviews: rating trend and the stores with the most negative reviews
(rating 1 or 2), from MONTHLY_STORE_REVIEWS."""

import pandas as pd
import streamlit as st
from common import MARTS, query

st.title("Customer reviews")

reviews = query(
    f"""
    SELECT month_start::DATE AS month_start, store_name, region,
           review_count::INT AS review_count,
           (average_rating * review_count)::FLOAT AS rating_sum,
           negative_review_count::INT AS negative_review_count
    FROM {MARTS}.monthly_store_reviews
    """
)
if reviews.empty:
    st.warning("No reviews are visible with your role.")
    st.stop()

# --- Filters ------------------------------------------------------------------
regions = sorted(reviews["REGION"].unique())
chosen_regions = st.sidebar.multiselect("Region", regions, default=regions)
months = sorted(reviews["MONTH_START"].unique())
first_month, last_month = st.sidebar.select_slider(
    "Period",
    options=months,
    value=(months[0], months[-1]),
    format_func=lambda month: month.strftime("%b %Y"),
)
selected = reviews[
    reviews["REGION"].isin(chosen_regions) & reviews["MONTH_START"].between(first_month, last_month)
].copy()
if selected.empty:
    st.info("No reviews for these filters.")
    st.stop()
selected["MONTH_START"] = pd.to_datetime(selected["MONTH_START"])

# --- KPIs ---------------------------------------------------------------------
count = selected["REVIEW_COUNT"].sum()
c1, c2, c3 = st.columns(3)
c1.metric("Reviews", f"{count:,}".replace(",", "\u202f"))
c2.metric("Average rating", f"{selected['RATING_SUM'].sum() / count:.2f} / 5")
c3.metric("Negative reviews (1–2)", f"{selected['NEGATIVE_REVIEW_COUNT'].sum() / count:.1%}")

# --- Monthly trend ------------------------------------------------------------------
st.subheader("Average rating and negative share by month")
monthly = selected.groupby("MONTH_START", as_index=False)[["REVIEW_COUNT", "RATING_SUM", "NEGATIVE_REVIEW_COUNT"]].sum()
monthly["AVERAGE_RATING"] = monthly["RATING_SUM"] / monthly["REVIEW_COUNT"]
monthly["NEGATIVE_SHARE"] = monthly["NEGATIVE_REVIEW_COUNT"] / monthly["REVIEW_COUNT"]
left, right = st.columns(2)
left.line_chart(monthly, x="MONTH_START", y="AVERAGE_RATING", x_label="", y_label="Average rating (1–5)")
right.line_chart(monthly, x="MONTH_START", y="NEGATIVE_SHARE", x_label="", y_label="Share of negative reviews")

# --- Stores ------------------------------------------------------------------------
st.subheader("Stores, most negative first")
stores = selected.groupby(["STORE_NAME", "REGION"], as_index=False)[
    ["REVIEW_COUNT", "RATING_SUM", "NEGATIVE_REVIEW_COUNT"]
].sum()
stores["AVERAGE_RATING"] = stores["RATING_SUM"] / stores["REVIEW_COUNT"]
stores["NEGATIVE_SHARE"] = stores["NEGATIVE_REVIEW_COUNT"] / stores["REVIEW_COUNT"]
st.dataframe(
    stores.sort_values("NEGATIVE_SHARE", ascending=False)[
        ["STORE_NAME", "REGION", "REVIEW_COUNT", "AVERAGE_RATING", "NEGATIVE_SHARE"]
    ],
    hide_index=True,
    column_config={
        "STORE_NAME": "Store",
        "REGION": "Region",
        "REVIEW_COUNT": st.column_config.NumberColumn("Reviews", format="%d"),
        "AVERAGE_RATING": st.column_config.NumberColumn("Average rating", format="%.2f"),
        "NEGATIVE_SHARE": st.column_config.ProgressColumn(
            "Negative reviews", format="percent", min_value=0, max_value=1
        ),
    },
)
