"""Categories: monthly sales by category, seasonality of each sub-category,
and the share of the private label (Premier Prix) in sales and in units."""

import altair as alt
import pandas as pd
import streamlit as st
from common import MARTS, euros, query

st.title("Categories")

# Month x region x sub-category x private label: a few thousand rows.
sales = query(
    f"""
    SELECT month_start::DATE AS month_start, region, category, subcategory, is_private_label,
           SUM(quantity)::INT AS quantity,
           SUM(sales_amount)::FLOAT AS sales_amount
    FROM {MARTS}.monthly_category_sales
    GROUP BY ALL
    """
)
if sales.empty:
    st.warning("No sales are visible with your role.")
    st.stop()

# --- Filters ------------------------------------------------------------------
regions = sorted(sales["REGION"].unique())
chosen_regions = st.sidebar.multiselect("Region", regions, default=regions)
months = sorted(sales["MONTH_START"].unique())
first_month, last_month = st.sidebar.select_slider(
    "Period",
    options=months,
    value=(months[0], months[-1]),
    format_func=lambda month: month.strftime("%b %Y"),
)
selected = sales[sales["REGION"].isin(chosen_regions) & sales["MONTH_START"].between(first_month, last_month)].copy()
if selected.empty:
    st.info("No sales for these filters.")
    st.stop()
selected["MONTH_START"] = pd.to_datetime(selected["MONTH_START"])

# --- Monthly sales by category ---------------------------------------------------
st.subheader("Monthly sales by category")
by_category = selected.groupby(["MONTH_START", "CATEGORY"], as_index=False)["SALES_AMOUNT"].sum()
st.area_chart(by_category, x="MONTH_START", y="SALES_AMOUNT", color="CATEGORY", x_label="", y_label="Sales (EUR)")

# --- Seasonality ----------------------------------------------------------------------
st.subheader("Seasonality by sub-category")
st.caption(
    "Sales of each calendar month, as an index: 100 = the sub-category's average month "
    "over the period. Toys peak in November–December, garden from March to June."
)
by_month = (
    selected.assign(MONTH=selected["MONTH_START"].dt.month)
    .groupby(["CATEGORY", "SUBCATEGORY", "MONTH"], as_index=False)["SALES_AMOUNT"]
    .sum()
)
by_month["INDEX"] = (
    100 * by_month["SALES_AMOUNT"] / by_month.groupby("SUBCATEGORY")["SALES_AMOUNT"].transform("mean")
).round()
month_names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
by_month["MONTH_NAME"] = by_month["MONTH"].map(lambda m: month_names[m - 1])
heatmap = (
    alt.Chart(by_month)
    .mark_rect()
    .encode(
        x=alt.X("MONTH_NAME:O", sort=month_names, title=None),
        y=alt.Y("SUBCATEGORY:N", sort=alt.EncodingSortField("CATEGORY"), title=None),
        color=alt.Color(
            "INDEX:Q",
            title="Index",
            scale=alt.Scale(scheme="blueorange", domainMid=100),
        ),
        tooltip=["CATEGORY", "SUBCATEGORY", "MONTH_NAME", "INDEX"],
    )
)
st.altair_chart(heatmap, width="stretch")

# --- Private label ------------------------------------------------------------------------
st.subheader("Private label (Premier Prix)")
private = selected[selected["IS_PRIVATE_LABEL"]]
c1, c2 = st.columns(2)
c1.metric("Share of sales", f"{private['SALES_AMOUNT'].sum() / selected['SALES_AMOUNT'].sum():.1%}")
c2.metric("Share of units", f"{private['QUANTITY'].sum() / selected['QUANTITY'].sum():.1%}")
st.caption(
    "The share of units is higher than the share of sales: private-label products are cheaper "
    f"({euros(private['SALES_AMOUNT'].sum())} of sales in the period)."
)
columns = ["SALES_AMOUNT", "QUANTITY"]
totals = selected.groupby("CATEGORY")[columns].sum()
private_totals = private.groupby("CATEGORY")[columns].sum().reindex(totals.index, fill_value=0)
shares = (private_totals / totals).rename(columns={"SALES_AMOUNT": "SALES_SHARE", "QUANTITY": "UNIT_SHARE"})
st.dataframe(
    shares.reset_index().sort_values("SALES_SHARE", ascending=False),
    hide_index=True,
    column_config={
        "CATEGORY": "Category",
        "SALES_SHARE": st.column_config.ProgressColumn("Share of sales", format="percent", min_value=0, max_value=1),
        "UNIT_SHARE": st.column_config.ProgressColumn("Share of units", format="percent", min_value=0, max_value=1),
    },
)
