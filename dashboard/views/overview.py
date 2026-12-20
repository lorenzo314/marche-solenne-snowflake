"""Sales overview: KPIs, monthly trend and store ranking, filtered by region,
store format and period. Only the regions the viewer may see are loaded:
the row access policy filters DAILY_STORE_SALES before any filter here."""

import streamlit as st
from common import MARTS, euros, query

st.title("Sales overview")

# One aggregated query (month x store, about 1 600 rows); the filters below
# work on this result in memory, without querying Snowflake again.
sales = query(
    f"""
    SELECT DATE_TRUNC('month', date_day)::DATE AS month_start,
           region, store_name, city, store_format,
           SUM(ticket_count)::INT AS ticket_count,
           SUM(loyalty_ticket_count)::INT AS loyalty_ticket_count,
           SUM(sales_amount)::FLOAT AS sales_amount
    FROM {MARTS}.daily_store_sales
    GROUP BY ALL
    """
)

if sales.empty:
    st.warning("No sales are visible with your role. Ask the platform team to map your user to a region.")
    st.stop()

regions = sorted(sales["REGION"].unique())
st.caption(
    f"{len(regions)} region{'s' if len(regions) > 1 else ''} visible to you: " + ", ".join(regions)
    if len(regions) <= 3
    else f"All {len(regions)} regions visible to you."
)

# --- Filters ------------------------------------------------------------------
st.sidebar.header("Filters")
chosen_regions = st.sidebar.multiselect("Region", regions, default=regions)
formats = sorted(sales["STORE_FORMAT"].unique())
chosen_formats = st.sidebar.multiselect("Store format", formats, default=formats)
months = sorted(sales["MONTH_START"].unique())
first_month, last_month = st.sidebar.select_slider(
    "Period",
    options=months,
    value=(months[0], months[-1]),
    format_func=lambda month: month.strftime("%b %Y"),
)

selected = sales[
    sales["REGION"].isin(chosen_regions)
    & sales["STORE_FORMAT"].isin(chosen_formats)
    & sales["MONTH_START"].between(first_month, last_month)
]
if selected.empty:
    st.info("No sales for these filters.")
    st.stop()

# --- KPIs ---------------------------------------------------------------------
tickets = selected["TICKET_COUNT"].sum()
amount = selected["SALES_AMOUNT"].sum()
c1, c2, c3, c4 = st.columns(4)
c1.metric("Sales incl. VAT", euros(amount))
c2.metric("Tickets", f"{tickets:,}".replace(",", "\u202f"))
c3.metric("Average basket", euros(amount / tickets) if tickets else "–")
c4.metric("Loyalty tickets", f"{selected['LOYALTY_TICKET_COUNT'].sum() / tickets:.0%}" if tickets else "–")

# --- Monthly trend and regions --------------------------------------------------
left, right = st.columns([2, 1])
with left:
    st.subheader("Monthly sales")
    by_month = selected.groupby("MONTH_START", as_index=False)["SALES_AMOUNT"].sum()
    st.line_chart(by_month, x="MONTH_START", y="SALES_AMOUNT", x_label="Month", y_label="Sales (EUR)")
with right:
    st.subheader("By region")
    by_region = selected.groupby("REGION", as_index=False)["SALES_AMOUNT"].sum()
    st.bar_chart(by_region, x="REGION", y="SALES_AMOUNT", horizontal=True, x_label="Sales (EUR)", y_label="")

# --- Stores -----------------------------------------------------------------------
st.subheader("Stores")
stores = (
    selected.groupby(["STORE_NAME", "CITY", "REGION", "STORE_FORMAT"], as_index=False)[["TICKET_COUNT", "SALES_AMOUNT"]]
    .sum()
    .sort_values("SALES_AMOUNT", ascending=False)
)
stores["AVERAGE_BASKET"] = stores["SALES_AMOUNT"] / stores["TICKET_COUNT"].where(stores["TICKET_COUNT"] > 0)
st.dataframe(
    stores,
    hide_index=True,
    column_config={
        "STORE_NAME": "Store",
        "CITY": "City",
        "REGION": "Region",
        "STORE_FORMAT": "Format",
        "TICKET_COUNT": st.column_config.NumberColumn("Tickets", format="%d"),
        "SALES_AMOUNT": st.column_config.NumberColumn("Sales (EUR)", format="%.0f"),
        "AVERAGE_BASKET": st.column_config.NumberColumn("Average basket (EUR)", format="%.2f"),
    },
)
