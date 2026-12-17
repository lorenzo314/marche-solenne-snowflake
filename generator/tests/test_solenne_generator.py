"""Unit tests for the source-file generator (run with: pytest generator)."""

import csv
import datetime as dt
import gzip
import hashlib
import os

import pytest
import solenne_generator as g

D = dt.date


@pytest.fixture(scope="module")
def sim():
    return g.Simulator(g.World())


def read_csv_gz(path):
    with gzip.open(path, "rt", encoding="utf-8") as fh:
        return list(csv.reader(fh))


def file_digests(folder):
    digests = {}
    for root, _, files in os.walk(folder):
        for name in files:
            with open(os.path.join(root, name), "rb") as fh:
                digests[os.path.relpath(os.path.join(root, name), folder)] = hashlib.sha256(fh.read()).hexdigest()
    return digests


# --- planning -------------------------------------------------------------------


def test_plan_uses_monthly_files_for_complete_missing_months():
    periods = g.plan_periods(set(), end=D(2024, 3, 10))
    assert [(p.label, p.monthly) for p in periods[:2]] == [("2024-01", True), ("2024-02", True)]
    assert [p.label for p in periods[2:]] == [f"2024-03-{d:02d}" for d in range(1, 11)]


def test_plan_skips_covered_days_and_keeps_partial_months_daily():
    covered = g.covered_days(
        ["inbound/pos/tickets/2024/tickets_2024-01.csv.gz", "inbound/pos/tickets/2024/tickets_2024-02-01.csv.gz"]
    )
    periods = g.plan_periods(covered, end=D(2024, 2, 3))
    assert [(p.label, p.monthly) for p in periods] == [("2024-02-02", False), ("2024-02-03", False)]


def test_plan_is_empty_when_everything_is_covered():
    covered = g.covered_days(["tickets_2024-01.csv.gz"])
    assert g.plan_periods(covered, end=D(2024, 1, 31)) == []


def test_covered_days_reads_monthly_and_daily_names_only():
    covered = g.covered_days(
        ["a/tickets_2024-02.csv.gz", "a/tickets_2024-03-05.csv.gz", "a/ticket_lines_2024-04.csv.gz", "a/readme.txt"]
    )
    assert len(covered) == 29 + 1
    assert D(2024, 3, 5) in covered and D(2024, 4, 1) not in covered


# --- determinism ----------------------------------------------------------------


def test_same_period_gives_identical_files(tmp_path):
    period = [g.Period(D(2024, 1, 15), D(2024, 1, 15), monthly=False)]
    g.write_periods(period, str(tmp_path / "a"))
    g.write_periods(period, str(tmp_path / "b"))
    assert file_digests(tmp_path / "a") == file_digests(tmp_path / "b")


def test_daily_files_match_the_monthly_file(tmp_path):
    """A month loaded as one file or day by day gives exactly the same rows."""
    january = D(2024, 1, 1), D(2024, 1, 31)
    g.write_periods([g.Period(*january, monthly=True)], str(tmp_path / "monthly"))
    days = [g.Period(day, day, monthly=False) for day in g.Period(*january, monthly=True).days()]
    g.write_periods(days, str(tmp_path / "daily"))
    for folder, prefix, _ in g.SOURCES:
        if folder.startswith("master/") and prefix != "customers":
            continue  # snapshots: one copy per file, by design
        monthly = read_csv_gz(tmp_path / "monthly" / folder / "2024" / f"{prefix}_2024-01.csv.gz")
        daily = [monthly[0]]
        for day in days:
            daily += read_csv_gz(tmp_path / "daily" / folder / "2024" / f"{prefix}_{day.label}.csv.gz")[1:]
        assert daily == monthly, prefix


# --- business rules -------------------------------------------------------------


def test_ticket_ids_are_unique_and_totals_match_lines(sim):
    tickets = sim.tickets(D(2024, 12, 21)) + sim.tickets(D(2024, 12, 22))
    assert len({t.ticket_id for t in tickets}) == len(tickets)
    for t in tickets:
        assert t.total_cents == sum(line[4] for line in t.lines) > 0


def test_toulon_is_closed_in_june_2025(sim):
    assert not [t for t in sim.tickets(D(2025, 6, 10)) if t.store_id == g.TOULON_ID]
    assert [t for t in sim.tickets(D(2025, 6, 28)) if t.store_id == g.TOULON_ID]


def test_confluence_sells_only_after_opening(sim):
    assert not [t for t in sim.tickets(D(2025, 2, 28)) if t.store_id == g.CONFLUENCE_ID]
    assert [t for t in sim.tickets(D(2025, 3, 8)) if t.store_id == g.CONFLUENCE_ID]


def test_sunday_is_morning_only_and_quieter(sim):
    sunday, saturday = sim.tickets(D(2024, 6, 9)), sim.tickets(D(2024, 6, 8))
    assert max(t.minute for t in sunday) < 13 * 60
    assert len(sunday) < len(saturday)


def test_december_is_busier_than_march(sim):
    assert len(sim.tickets(D(2024, 12, 14))) > 1.5 * len(sim.tickets(D(2024, 3, 16)))


def test_private_label_is_cheaper():
    products = g.build_products()
    private = [p.price_cents for p in products if p.is_private_label]
    others = [p.price_cents for p in products if not p.is_private_label]
    assert len(products) == 575
    assert sum(private) / len(private) < 0.8 * sum(others) / len(others)


def test_reviews_are_written_after_the_visit(sim):
    day = D(2024, 12, 20)
    reviews = sim.reviews(day)
    assert reviews
    for _review_id, ticket, rating, text in reviews:
        assert day - dt.timedelta(days=7) <= ticket.day < day
        assert 1 <= rating <= 5 and text
