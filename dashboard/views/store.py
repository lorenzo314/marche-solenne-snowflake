"""Store detail: one store's daily sales, closed days and weekday profile.
Days without sales are rows with zero tickets in DAILY_STORE_SALES, so a
closure (Toulon, June 2025) shows as a gap in the chart and in the KPIs."""

import pandas as pd
import streamlit as st
from common import MARTS, euros, query

st.title("Store detail")

stores = query(
    f"""
    SELECT DISTINCT store_id, store_name, city, region, store_format
    FROM {MARTS}.daily_store_sales
    ORDER BY store_name
    """
)
if stores.empty:
    st.warning("No store is visible with your role.")
    st.stop()

labels = {row.STORE_ID: f"{row.STORE_NAME} ({row.STORE_FORMAT}, {row.REGION})" for row in stores.itertuples()}
store_id = st.sidebar.selectbox("Store", list(labels), format_func=labels.get)

# Parameterised query (?): the store id is bound, never pasted into the SQL.
daily = query(
    f"""
    SELECT date_day, ticket_count::INT AS ticket_count, sales_amount::FLOAT AS sales_amount
    FROM {MARTS}.daily_store_sales
    WHERE store_id = ?
    ORDER BY date_day
    """,
    (int(store_id),),
)
daily["DATE_DAY"] = pd.to_datetime(daily["DATE_DAY"])

first_day, last_day = daily["DATE_DAY"].min().date(), daily["DATE_DAY"].max().date()
start, end = st.sidebar.slider("Period", min_value=first_day, max_value=last_day, value=(first_day, last_day))
period = daily[daily["DATE_DAY"].dt.date.between(start, end)]

# --- KPIs ---------------------------------------------------------------------
open_days = period[period["TICKET_COUNT"] > 0]
tickets = period["TICKET_COUNT"].sum()
amount = period["SALES_AMOUNT"].sum()
c1, c2, c3, c4 = st.columns(4)
c1.metric("Sales incl. VAT", euros(amount))
c2.metric("Average basket", euros(amount / tickets) if tickets else "–")
c3.metric("Sales per open day", euros(open_days["SALES_AMOUNT"].mean()) if len(open_days) else "–")
c4.metric(
    "Days without sales",
    f"{len(period) - len(open_days)}",
    help="Days in the period with no ticket: Sundays when the store is closed, closures for works.",
)

# --- Sales over time ----------------------------------------------------------------
st.subheader("Sales over time")
grain = st.segmented_control("Grain", ["Day", "Week", "Month"], default="Week", label_visibility="collapsed")
rule = {"Day": "D", "Week": "W-MON", "Month": "MS"}[grain or "Week"]
series = period.resample(rule, on="DATE_DAY", label="left", closed="left")["SALES_AMOUNT"].sum().reset_index()
st.line_chart(series, x="DATE_DAY", y="SALES_AMOUNT", x_label="", y_label="Sales (EUR)")

# --- Weekday profile -------------------------------------------------------------------
st.subheader("Average sales by weekday")
st.caption("Open days only. Sunday: morning opening in most stores.")
weekday = (
    open_days.assign(WEEKDAY=open_days["DATE_DAY"].dt.dayofweek + 1, DAY=open_days["DATE_DAY"].dt.day_name().str[:3])
    .groupby(["WEEKDAY", "DAY"], as_index=False)["SALES_AMOUNT"]
    .mean()
)
weekday["DAY"] = weekday["WEEKDAY"].astype(str) + " " + weekday["DAY"]  # "1 Mon": sorts Monday first
st.bar_chart(weekday, x="DAY", y="SALES_AMOUNT", x_label="", y_label="Sales per day (EUR)")
