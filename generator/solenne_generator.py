"""Synthetic source files for Marché Solenne, a fictional French grocery chain.

This module plays the role of the chain's source systems (tills, CRM,
product catalogue, review platform). For each day it produces the files those
systems would send to the data platform: CSV, UTF-8, gzip-compressed, with a
header line whose column names match the SOLENNE_RAW tables.

Design
------
* Deterministic. Every random draw comes from a generator seeded with the
  entity it describes (a store, a customer-year, a ticket, a day). The files
  for a given day are therefore identical whether they are produced alone
  (daily run) or inside a whole month (history load), today or next year.
* Stateless. Nothing is stored between runs: the stage listing tells which
  days already have files, and only the missing days are produced
  ("catch-up"). Running twice produces nothing the second time.
* Standard library only, so the same file runs as a Snowflake Python
  procedure without third-party packages, and locally for tests.

The business story (from the original course data set) is kept:
44 stores, 575 products in 23 sub-categories, one private label 30 % cheaper,
~46 000 loyalty customers, a December peak, Saturday the busiest day, Sunday
mornings only, toys in Nov-Dec and garden in Mar-Jun, 25 % churn, Lyon
Confluence opening on 1 March 2025 and taking 30 % of the visits of two nearby
stores, Toulon closed from 2 to 22 June 2025, more negative reviews in Toulon
and Amiens, 2 % of customers without home coordinates.

Values are those of a French source system (categories, channels, review
text); translation to English labels happens downstream, in dbt.

Entry points
------------
* ``run(session, end_date=None)``: handler of the Snowflake procedure
  SOLENNE_ADMIN.OPS.GENERATE_SOURCE_FILES.
* ``python solenne_generator.py --start 2024-01-01 --end 2024-01-31 --out DIR``:
  writes the files locally, for inspection.
"""

from __future__ import annotations

import argparse
import calendar
import csv
import datetime as dt
import gzip
import io
import json
import math
import os
import random
import re
import tempfile
from collections.abc import Iterable, Iterator, Sequence
from dataclasses import dataclass
from itertools import accumulate

# =============================================================================
# Constants of the simulated world
# =============================================================================

SEED = "marche-solenne-v1"
START_DATE = dt.date(2024, 1, 1)  # first day of sales history

STAGE = "@solenne_raw.landing.inbound"

# (id, name, city, region, format, latitude, longitude)
STORES: tuple[tuple[int, str, str, str, str, float, float], ...] = (
    (1, "Paris Vaugirard", "Paris", "Île-de-France", "Proxi", 48.8412, 2.2994),
    (2, "Paris République", "Paris", "Île-de-France", "Proxi", 48.8676, 2.3631),
    (3, "Boulogne-Billancourt", "Boulogne-Billancourt", "Île-de-France", "Super", 48.8397, 2.2399),
    (4, "Créteil", "Créteil", "Île-de-France", "Hyper", 48.7904, 2.4556),
    (5, "Marseille La Joliette", "Marseille", "Provence-Alpes-Côte d'Azur", "Super", 43.3036, 5.3667),
    (6, "Aubagne", "Aubagne", "Provence-Alpes-Côte d'Azur", "Hyper", 43.2927, 5.5708),
    (7, "Lyon Part-Dieu", "Lyon", "Auvergne-Rhône-Alpes", "Super", 45.7606, 4.8590),
    (8, "Villeurbanne", "Villeurbanne", "Auvergne-Rhône-Alpes", "Hyper", 45.7719, 4.8902),
    (9, "Toulouse", "Toulouse", "Occitanie", "Hyper", 43.6047, 1.4442),
    (10, "Nice", "Nice", "Provence-Alpes-Côte d'Azur", "Super", 43.7102, 7.2620),
    (11, "Nantes", "Nantes", "Pays de la Loire", "Hyper", 47.2184, -1.5536),
    (12, "Montpellier", "Montpellier", "Occitanie", "Hyper", 43.6108, 3.8767),
    (13, "Strasbourg", "Strasbourg", "Grand Est", "Hyper", 48.5734, 7.7521),
    (14, "Bordeaux", "Bordeaux", "Nouvelle-Aquitaine", "Hyper", 44.8378, -0.5792),
    (15, "Lille", "Lille", "Hauts-de-France", "Super", 50.6292, 3.0573),
    (16, "Roubaix", "Roubaix", "Hauts-de-France", "Hyper", 50.6942, 3.1746),
    (17, "Rennes", "Rennes", "Bretagne", "Hyper", 48.1173, -1.6778),
    (18, "Reims", "Reims", "Grand Est", "Super", 49.2583, 4.0317),
    (19, "Toulon", "Toulon", "Provence-Alpes-Côte d'Azur", "Super", 43.1242, 5.9280),
    (20, "Saint-Étienne", "Saint-Étienne", "Auvergne-Rhône-Alpes", "Super", 45.4397, 4.3872),
    (21, "Le Havre", "Le Havre", "Normandie", "Super", 49.4944, 0.1079),
    (22, "Grenoble", "Grenoble", "Auvergne-Rhône-Alpes", "Hyper", 45.1885, 5.7245),
    (23, "Dijon", "Dijon", "Bourgogne-Franche-Comté", "Super", 47.3220, 5.0415),
    (24, "Angers", "Angers", "Pays de la Loire", "Super", 47.4784, -0.5632),
    (25, "Nîmes", "Nîmes", "Occitanie", "Super", 43.8367, 4.3601),
    (26, "Clermont-Ferrand", "Clermont-Ferrand", "Auvergne-Rhône-Alpes", "Hyper", 45.7772, 3.0870),
    (27, "Le Mans", "Le Mans", "Pays de la Loire", "Super", 48.0061, 0.1996),
    (28, "Aix-en-Provence", "Aix-en-Provence", "Provence-Alpes-Côte d'Azur", "Super", 43.5297, 5.4474),
    (29, "Brest", "Brest", "Bretagne", "Super", 48.3904, -4.4861),
    (30, "Tours", "Tours", "Centre-Val de Loire", "Super", 47.3941, 0.6848),
    (31, "Amiens", "Amiens", "Hauts-de-France", "Super", 49.8941, 2.2958),
    (32, "Limoges", "Limoges", "Nouvelle-Aquitaine", "Super", 45.8336, 1.2611),
    (33, "Annecy", "Annecy", "Auvergne-Rhône-Alpes", "Super", 45.8992, 6.1294),
    (34, "Perpignan", "Perpignan", "Occitanie", "Super", 42.6887, 2.8948),
    (35, "Metz", "Metz", "Grand Est", "Super", 49.1193, 6.1757),
    (36, "Besançon", "Besançon", "Bourgogne-Franche-Comté", "Super", 47.2378, 6.0241),
    (37, "Orléans", "Orléans", "Centre-Val de Loire", "Super", 47.9030, 1.9093),
    (38, "Rouen", "Rouen", "Normandie", "Hyper", 49.4432, 1.0999),
    (39, "Caen", "Caen", "Normandie", "Super", 49.1829, -0.3707),
    (40, "Nancy", "Nancy", "Grand Est", "Super", 48.6921, 6.1844),
    (41, "Poitiers", "Poitiers", "Nouvelle-Aquitaine", "Proxi", 46.5802, 0.3404),
    (42, "Pau", "Pau", "Nouvelle-Aquitaine", "Proxi", 43.2951, -0.3708),
    (43, "La Rochelle", "La Rochelle", "Nouvelle-Aquitaine", "Proxi", 46.1603, -1.1511),
    (44, "Lyon Confluence", "Lyon", "Auvergne-Rhône-Alpes", "Proxi", 45.7405, 4.8186),
)

CONFLUENCE_ID = 44
CONFLUENCE_OPENING = dt.date(2025, 3, 1)
CONFLUENCE_DONOR_STORES = (7, 8)  # Lyon Part-Dieu, Villeurbanne
CONFLUENCE_TRANSFER_RATE = 0.30

TOULON_ID = 19
TOULON_CLOSED = (dt.date(2025, 6, 2), dt.date(2025, 6, 22))  # works, inclusive

NEGATIVE_REVIEW_STORES = (19, 31)  # Toulon, Amiens

# Loyalty customers attached to each store, by format, before a ±30 % variation.
CUSTOMERS_PER_FORMAT = {"Hyper": 1600, "Super": 900, "Proxi": 450}
SURFACE_RANGE_M2 = {"Hyper": (7000, 14000), "Super": (1500, 4000), "Proxi": (300, 900)}

# Customers sign up at a steady rate; this share of a store's customers had
# signed up before START_DATE (2018-2023), the rest join over ~1035 days.
BASE_CUSTOMER_SHARE = 0.68
SIGNUP_HORIZON_DAYS = 1035
CHURN_RATE = 0.25
NO_COORDINATES_RATE = 0.02

# Till visits without a loyalty card, per day, before seasonality.
ANONYMOUS_VISITS_PER_DAY = 386.5

# Seasonality: a candidate visit is kept with probability month x weekday.
MONTH_FACTOR = {12: 1.0, 11: 0.75, 7: 0.70, 8: 0.65}  # other months: 0.55
WEEKDAY_FACTOR = {4: 0.8, 5: 1.0, 6: 0.3}  # Fri, Sat, Sun (Mon=0); others: 0.6

REVIEW_RATE = 0.0045  # share of loyalty tickets followed by a review

# (category, sub-category, min price, max price, popularity weight) - French,
# as in the source catalogue.
SUBCATEGORIES: tuple[tuple[str, str, float, float, float], ...] = (
    ("Alimentaire", "Épicerie salée", 1.0, 8.0, 10.0),
    ("Alimentaire", "Épicerie sucrée", 1.0, 9.0, 10.0),
    ("Alimentaire", "Boissons", 0.8, 15.0, 10.0),
    ("Alimentaire", "Produits frais", 1.0, 12.0, 12.0),
    ("Alimentaire", "Surgelés", 2.0, 15.0, 6.0),
    ("Alimentaire", "Fruits et légumes", 0.8, 6.0, 10.0),
    ("Hygiène-Beauté", "Hygiène", 1.5, 10.0, 4.0),
    ("Hygiène-Beauté", "Beauté", 4.0, 35.0, 2.0),
    ("Entretien", "Entretien de la maison", 2.0, 15.0, 3.0),
    ("Maison", "Cuisine", 5.0, 80.0, 1.0),
    ("Maison", "Décoration", 5.0, 60.0, 0.6),
    ("Maison", "Linge de maison", 8.0, 70.0, 0.6),
    ("Bricolage-Jardin", "Bricolage", 4.0, 120.0, 0.6),
    ("Bricolage-Jardin", "Jardin", 3.0, 90.0, 0.6),
    ("Textile", "Femme", 8.0, 70.0, 0.8),
    ("Textile", "Homme", 8.0, 70.0, 0.6),
    ("Textile", "Enfant", 5.0, 40.0, 0.6),
    ("Multimédia", "Petit électroménager", 20.0, 250.0, 0.3),
    ("Multimédia", "Téléphonie et accessoires", 10.0, 400.0, 0.3),
    ("Multimédia", "Image et son", 30.0, 900.0, 0.1),
    ("Loisirs", "Jouets", 5.0, 80.0, 0.5),
    ("Loisirs", "Livres et papeterie", 2.0, 30.0, 0.6),
    ("Loisirs", "Sport", 8.0, 150.0, 0.4),
)
REFERENCES_PER_SUBCATEGORY = 25
# Invented brand names. The first one is the chain's private label.
PRIVATE_LABEL = "Premier Prix"
BRANDS = (PRIVATE_LABEL, "Belle Prairie", "Douce Demeure", "Atelier Gourmand", "Clair Matin", "Le Bon Choix")
PRIVATE_LABEL_PRICE_FACTOR = 0.7

# Seasonal sub-categories: (sub-category, months in season, share of
# off-season lines dropped).
SEASONAL_SUBCATEGORIES = {
    "Jouets": ((11, 12), 0.8),
    "Jardin": ((3, 4, 5, 6), 0.7),
}

REVIEW_TEXTS = {
    "positive": (
        (
            "Très bon accueil en caisse",
            "Magasin propre et bien rangé",
            "Personnel souriant et disponible",
            "Large choix de produits frais",
            "Passage en caisse rapide",
        ),
        ", ",
        ("je reviendrai sans hésiter.", "rien à redire.", "et les prix sont corrects.", "et le parking est pratique."),
    ),
    "neutral": (
        (
            "Magasin correct dans l'ensemble",
            "Rien d'exceptionnel",
            "Choix correct",
            "Accueil correct",
            "Courses rapides",
        ),
        ", mais ",
        (
            "quelques ruptures sur le frais.",
            "le parking est souvent plein le samedi.",
            "les prix ont augmenté.",
            "trop peu de caisses ouvertes.",
        ),
    ),
    "negative": (
        (
            "Attente interminable en caisse",
            "Rayons à moitié vides",
            "Personnel peu aimable",
            "Produits frais de qualité décevante",
            "Prix en hausse constante",
        ),
        ", ",
        (
            "je suis vraiment déçu.",
            "il faut faire quelque chose.",
            "je vais aller voir la concurrence.",
            "dommage car le magasin est bien situé.",
        ),
    ),
}

# Output files: (source folder in the stage, file name prefix, header).
# Tickets come last: a period is complete once its tickets file exists.
SOURCES: tuple[tuple[str, str, tuple[str, ...]], ...] = (
    (
        "master/stores",
        "stores",
        (
            "STORE_ID",
            "STORE_NAME",
            "CITY",
            "REGION",
            "STORE_FORMAT",
            "SURFACE_M2",
            "OPENING_DATE",
            "LATITUDE",
            "LONGITUDE",
        ),
    ),
    (
        "master/products",
        "products",
        ("PRODUCT_ID", "PRODUCT_NAME", "CATEGORY", "SUBCATEGORY", "BRAND", "IS_PRIVATE_LABEL", "UNIT_PRICE"),
    ),
    (
        "master/customers",
        "customers",
        (
            "CUSTOMER_ID",
            "SALUTATION",
            "BIRTH_DATE",
            "SIGNUP_DATE",
            "SIGNUP_CHANNEL",
            "EMAIL_OPT_IN",
            "SMS_OPT_IN",
            "HOME_LATITUDE",
            "HOME_LONGITUDE",
        ),
    ),
    (
        "feedback/reviews",
        "reviews",
        ("REVIEW_ID", "TICKET_ID", "CUSTOMER_ID", "STORE_ID", "REVIEW_DATE", "RATING", "REVIEW_TEXT"),
    ),
    (
        "pos/ticket_lines",
        "ticket_lines",
        ("TICKET_ID", "LINE_NUMBER", "PRODUCT_ID", "QUANTITY", "UNIT_PRICE", "DISCOUNT_RATE", "LINE_AMOUNT"),
    ),
    (
        "pos/tickets",
        "tickets",
        ("TICKET_ID", "TICKET_DATE", "TICKET_TS", "STORE_ID", "CUSTOMER_ID", "CHANNEL", "ITEM_COUNT", "TOTAL_AMOUNT"),
    ),
)
ANCHOR_FOLDER = "pos/tickets"


# =============================================================================
# Random helpers
# =============================================================================


def rng(*key: object) -> random.Random:
    """A generator seeded by SEED and the entity it describes.

    String seeds are hashed with SHA-512 by the random module, so the same key
    gives the same draws on every platform and Python version.
    """
    return random.Random(":".join([SEED, *map(str, key)]))


def poisson(r: random.Random, lam: float) -> int:
    """Poisson draw (Knuth for small means, normal approximation above 500)."""
    if lam <= 0:
        return 0
    if lam > 500:
        return max(0, round(r.gauss(lam, math.sqrt(lam))))
    limit, k, p = math.exp(-lam), 0, 1.0
    while True:
        p *= r.random()
        if p <= limit:
            return k
        k += 1


def day_index(day: dt.date) -> int:
    """Days since START_DATE (0 on the first day of history)."""
    return (day - START_DATE).days


def seasonality(day: dt.date) -> float:
    return MONTH_FACTOR.get(day.month, 0.55) * WEEKDAY_FACTOR.get(day.weekday(), 0.6)


def cents(amount: float) -> int:
    return int(round(amount * 100))


def money(value_cents: int) -> str:
    return f"{value_cents // 100}.{value_cents % 100:02d}"


# =============================================================================
# The world: stores, products, customers
# =============================================================================


@dataclass(frozen=True)
class Store:
    store_id: int
    name: str
    city: str
    region: str
    store_format: str
    latitude: float
    longitude: float
    surface_m2: int
    opening_date: dt.date
    customer_weight: float

    def is_open(self, day: dt.date) -> bool:
        if day < self.opening_date:
            return False
        if self.store_id == TOULON_ID and TOULON_CLOSED[0] <= day <= TOULON_CLOSED[1]:
            return False
        return True


@dataclass(frozen=True)
class Product:
    product_id: int
    name: str
    category: str
    subcategory: str
    brand: str
    price_cents: int
    weight: float

    @property
    def is_private_label(self) -> bool:
        return self.brand == PRIVATE_LABEL


@dataclass(frozen=True)
class Customer:
    customer_id: int
    home_store: int
    signup_date: dt.date
    salutation: str
    birth_date: dt.date
    signup_channel: str
    email_opt_in: bool
    sms_opt_in: bool
    home_latitude: float | None
    home_longitude: float | None
    visits_per_year: float  # candidate visits, before seasonality
    churn_date: dt.date | None  # first day without visits; None = loyal

    def is_active(self, day: dt.date) -> bool:
        return self.signup_date <= day and (self.churn_date is None or day < self.churn_date)


def build_stores() -> dict[int, Store]:
    stores = {}
    for store_id, name, city, region, fmt, lat, lon in STORES:
        r = rng("store", store_id)
        low, high = SURFACE_RANGE_M2[fmt]
        surface = r.randint(low, high)
        opening = dt.date(1990, 1, 1) + dt.timedelta(days=r.randint(0, 10000))
        if store_id == CONFLUENCE_ID:
            opening = CONFLUENCE_OPENING
        weight = CUSTOMERS_PER_FORMAT[fmt] * (0.7 + 0.6 * r.random())
        stores[store_id] = Store(store_id, name, city, region, fmt, lat, lon, surface, opening, weight)
    return stores


def build_products() -> list[Product]:
    r = rng("products")
    drafts = []
    for category, subcategory, price_min, price_max, weight in SUBCATEGORIES:
        for ref in range(1, REFERENCES_PER_SUBCATEGORY + 1):
            brand = r.choice(BRANDS)
            base_price = price_min + r.random() * (price_max - price_min)
            if brand == PRIVATE_LABEL:
                base_price *= PRIVATE_LABEL_PRICE_FACTOR
            popularity = weight * math.exp(r.gauss(0, 0.8))
            drafts.append((category, subcategory, ref, brand, max(1, cents(base_price)), popularity))
    ids = list(range(1, len(drafts) + 1))
    r.shuffle(ids)  # product ids carry no meaning
    products = [
        Product(pid, f"{sub} {brand} réf. {ref:02d}", cat, sub, brand, price, pop)
        for pid, (cat, sub, ref, brand, price, pop) in zip(ids, drafts, strict=False)
    ]
    return sorted(products, key=lambda p: p.product_id)


class World:
    """Stores, products and the customers who signed up up to a given day."""

    def __init__(self) -> None:
        self.stores = build_stores()
        self.products = build_products()
        self._product_cum_weights = list(accumulate(p.weight for p in self.products))
        self.customers: list[Customer] = []
        self._customers_until: dt.date | None = None
        self._add_base_customers()

    # --- customers ------------------------------------------------------
    def _new_customer(
        self, customer_id: int, r: random.Random, signup: dt.date, candidates: Sequence[Store]
    ) -> Customer:
        weights = [s.customer_weight for s in candidates]
        store = r.choices(candidates, weights=weights)[0]
        no_coordinates = r.random() < NO_COORDINATES_RATE
        lat = None if no_coordinates else round(store.latitude + r.gauss(0, 0.06), 5)
        lon = None if no_coordinates else round(store.longitude + r.gauss(0, 0.09), 5)
        u_channel = r.random()
        channel = "Magasin" if u_channel < 0.55 else "Application" if u_channel < 0.85 else "Site web"
        visits = min(400.0, math.exp(r.gauss(2.5, 0.8)))
        churn_date = None
        if r.random() < CHURN_RATE:
            active_from = max(signup, START_DATE)
            churn_date = active_from + dt.timedelta(days=int(r.random() * SIGNUP_HORIZON_DAYS))
        return Customer(
            customer_id=customer_id,
            home_store=store.store_id,
            signup_date=signup,
            salutation="Mme" if r.random() < 0.54 else "M.",
            birth_date=dt.date(1945, 1, 1) + dt.timedelta(days=r.randint(0, 21900)),
            signup_channel=channel,
            email_opt_in=r.random() < 0.62,
            sms_opt_in=r.random() < 0.35,
            home_latitude=lat,
            home_longitude=lon,
            visits_per_year=visits,
            churn_date=churn_date,
        )

    def _add_base_customers(self) -> None:
        """Customers who signed up between 2018 and the start of history."""
        r = rng("customers", "base")
        total_weight = sum(s.customer_weight for s in self.stores.values())
        count = round(BASE_CUSTOMER_SHARE * total_weight)
        first, last = dt.date(2018, 1, 1), START_DATE - dt.timedelta(days=1)
        span = (last - first).days
        for customer_id in range(1, count + 1):
            signup = first + dt.timedelta(days=r.randint(0, span))
            open_stores = [s for s in self.stores.values() if s.opening_date <= signup]
            self.customers.append(self._new_customer(customer_id, r, signup, open_stores))
        self._customers_until = last

    def ensure_customers_until(self, day: dt.date) -> None:
        """Add the daily sign-ups from START_DATE up to `day` (inclusive)."""
        assert self._customers_until is not None
        total_weight = sum(s.customer_weight for s in self.stores.values())
        per_day = (1 - BASE_CUSTOMER_SHARE) * total_weight / SIGNUP_HORIZON_DAYS
        current = self._customers_until + dt.timedelta(days=1)
        while current <= day:
            r = rng("customers", current.isoformat())
            open_stores = [s for s in self.stores.values() if s.is_open(current)]
            for _ in range(poisson(r, per_day)):
                customer_id = len(self.customers) + 1
                self.customers.append(self._new_customer(customer_id, r, current, open_stores))
            self._customers_until = current
            current += dt.timedelta(days=1)

    def pick_products(self, r: random.Random, k: int) -> list[Product]:
        return r.choices(self.products, cum_weights=self._product_cum_weights, k=k)


# =============================================================================
# Sales simulation
# =============================================================================


@dataclass
class Ticket:
    sort_key: tuple[int, int, str]  # (minute, store, source key) -> ticket order in the day
    day: dt.date
    minute: int
    store_id: int
    customer_id: int | None
    channel: str
    lines: list[tuple[int, int, int, int, int]]  # product_id, quantity, unit cents, discount %, amount cents
    review: tuple[dt.date, int, str] | None  # review date, rating, text
    ticket_id: int = 0

    @property
    def item_count(self) -> int:
        return sum(line[1] for line in self.lines)

    @property
    def total_cents(self) -> int:
        return sum(line[4] for line in self.lines)


class Simulator:
    """Produces the tickets of any day, always the same for the same day."""

    def __init__(self, world: World) -> None:
        self.world = world
        self._candidates_by_year: dict[int, dict[dt.date, list[tuple[int, int, float]]]] = {}
        self._tickets_by_day: dict[dt.date, list[Ticket]] = {}

    # --- candidate visits of loyalty customers ------------------------------
    def _loyalty_candidates(self, year: int) -> dict[dt.date, list[tuple[int, int, float]]]:
        """Candidate visits of every customer in `year`, indexed by day.

        Each customer-year has its own generator, so the candidates of one
        customer do not depend on which other customers exist.
        """
        if year not in self._candidates_by_year:
            first = dt.date(year, 1, 1)
            days_in_year = 366 if calendar.isleap(year) else 365
            self.world.ensure_customers_until(dt.date(year, 12, 31))
            by_day: dict[dt.date, list[tuple[int, int, float]]] = {}
            for c in self.world.customers:
                if c.signup_date.year > year or (c.churn_date is not None and c.churn_date.year < year):
                    continue
                r = rng("visits", c.customer_id, year)
                for k in range(poisson(r, c.visits_per_year * days_in_year / 365)):
                    day = first + dt.timedelta(days=r.randrange(days_in_year))
                    by_day.setdefault(day, []).append((c.customer_id, k, r.random()))
            self._candidates_by_year = {
                year: by_day,
                **{y: v for y, v in self._candidates_by_year.items() if abs(y - year) <= 1},
            }
        return self._candidates_by_year[year]

    # --- one ticket ---------------------------------------------------------
    def _make_ticket(
        self, r: random.Random, day: dt.date, store_id: int, customer_id: int | None, source_key: str
    ) -> Ticket | None:
        minute = r.randint(480, 1259)  # 8:00 - 20:59
        if day.weekday() == 6:
            minute = 480 + (minute - 480) % 300  # Sunday: 8:00 - 12:59
        channel = "Drive" if r.random() < 0.08 else "Caisse"
        n_lines = min(25, max(1, round(math.exp(r.gauss(1.0, 0.65)))))
        lines = []
        for product in self.world.pick_products(r, n_lines):
            u_quantity, u_discount, u_season = r.random(), r.random(), r.random()
            season = SEASONAL_SUBCATEGORIES.get(product.subcategory)
            if season and day.month not in season[0] and u_season < season[1]:
                continue  # off-season line not bought
            quantity = 1 if u_quantity < 0.75 else 2 if u_quantity < 0.92 else 3 if u_quantity < 0.98 else 6
            discount = 0 if u_discount < 0.85 else 10 if u_discount < 0.95 else 20 if u_discount < 0.99 else 30
            amount = (quantity * product.price_cents * (100 - discount) + 50) // 100
            lines.append((product.product_id, quantity, product.price_cents, discount, amount))
        if not lines:
            return None
        review = None
        if customer_id is not None and r.random() < REVIEW_RATE:
            u_rating = r.random()
            if store_id in NEGATIVE_REVIEW_STORES:
                u_rating *= 0.6
            rating = (
                1
                if u_rating < 0.10
                else 2
                if u_rating < 0.20
                else 3
                if u_rating < 0.35
                else 4
                if u_rating < 0.65
                else 5
            )
            tone = "positive" if rating >= 4 else "neutral" if rating == 3 else "negative"
            openings, joint, endings = REVIEW_TEXTS[tone]
            text = r.choice(openings) + joint + r.choice(endings)
            review = (day + dt.timedelta(days=r.randint(1, 7)), rating, text)
        return Ticket((minute, store_id, source_key), day, minute, store_id, customer_id, channel, lines, review)

    # --- one day --------------------------------------------------------------
    def tickets(self, day: dt.date) -> list[Ticket]:
        """All tickets of `day`, numbered in time order."""
        if day in self._tickets_by_day:
            return self._tickets_by_day[day]
        stores = self.world.stores
        keep_probability = seasonality(day)
        tickets: list[Ticket] = []

        # Loyalty customers.
        customers = self.world.customers
        for customer_id, k, u_keep in self._loyalty_candidates(day.year).get(day, []):
            customer = customers[customer_id - 1]
            if not customer.is_active(day) or u_keep >= keep_probability:
                continue
            r = rng("ticket", customer_id, day.year, k)
            store_id = customer.home_store if r.random() < 0.9 else r.randint(1, len(stores))
            if (
                store_id in CONFLUENCE_DONOR_STORES
                and day >= CONFLUENCE_OPENING
                and r.random() < CONFLUENCE_TRANSFER_RATE
            ):
                store_id = CONFLUENCE_ID
            if not stores[store_id].is_open(day):
                continue
            ticket = self._make_ticket(r, day, store_id, customer_id, f"c{customer_id}-{k}")
            if ticket:
                tickets.append(ticket)

        # Visits without a loyalty card.
        r_day = rng("anonymous", day.isoformat())
        for k in range(poisson(r_day, ANONYMOUS_VISITS_PER_DAY)):
            r = rng("anonymous", day.isoformat(), k)
            if r.random() >= keep_probability:
                continue
            store_id = r.randint(1, len(stores))
            if not stores[store_id].is_open(day):
                continue
            ticket = self._make_ticket(r, day, store_id, None, f"a{k:05d}")
            if ticket:
                tickets.append(ticket)

        tickets.sort(key=lambda t: t.sort_key)
        base = (day_index(day) + 1) * 10_000
        for seq, ticket in enumerate(tickets, start=1):
            ticket.ticket_id = base + seq
        self._tickets_by_day[day] = tickets
        # Keep memory bounded during a long history run: reviews need 7 days back.
        for old in [d for d in self._tickets_by_day if d < day - dt.timedelta(days=8)]:
            del self._tickets_by_day[old]
        return tickets

    def reviews(self, day: dt.date) -> list[tuple[int, Ticket, int, str]]:
        """Reviews written on `day` (about tickets of the 7 previous days)."""
        found = []
        for back in range(1, 8):
            ticket_day = day - dt.timedelta(days=back)
            if ticket_day < START_DATE:
                continue
            for t in self.tickets(ticket_day):
                if t.review and t.review[0] == day:
                    found.append(t)
        found.sort(key=lambda t: t.ticket_id)
        base = (day_index(day) + 1) * 1_000
        return [(base + seq, t, t.review[1], t.review[2]) for seq, t in enumerate(found, start=1)]


# =============================================================================
# Periods and files
# =============================================================================


@dataclass(frozen=True)
class Period:
    first: dt.date
    last: dt.date
    monthly: bool

    @property
    def label(self) -> str:
        return self.first.strftime("%Y-%m") if self.monthly else self.first.isoformat()

    def days(self) -> Iterator[dt.date]:
        day = self.first
        while day <= self.last:
            yield day
            day += dt.timedelta(days=1)


def plan_periods(covered: set[dt.date], end: dt.date, start: dt.date = START_DATE) -> list[Period]:
    """Periods to generate so that every day from `start` to `end` has files.

    A calendar month with no file at all and entirely in the past becomes one
    monthly file per source (fast history load); any other missing day gets
    daily files. Days already covered are never produced again, so the same
    data cannot arrive twice under two different file names.
    """
    periods: list[Period] = []
    month_start = start.replace(day=1)
    while month_start <= end:
        month_end = month_start.replace(day=calendar.monthrange(month_start.year, month_start.month)[1])
        first, last = max(month_start, start), min(month_end, end)
        days = [first + dt.timedelta(days=i) for i in range((last - first).days + 1)]
        missing = [d for d in days if d not in covered]
        if missing and len(missing) == len(days) and first == month_start and last == month_end:
            periods.append(Period(first, last, monthly=True))
        else:
            periods.extend(Period(d, d, monthly=False) for d in missing)
        month_start = month_end + dt.timedelta(days=1)
    return periods


FILE_NAME = re.compile(r"tickets_(\d{4})-(\d{2})(?:-(\d{2}))?\.csv\.gz$")


def covered_days(stage_file_names: Iterable[str]) -> set[dt.date]:
    """Days that already have a tickets file, from a stage listing."""
    covered: set[dt.date] = set()
    for name in stage_file_names:
        match = FILE_NAME.search(name)
        if not match:
            continue
        year, month, day = int(match.group(1)), int(match.group(2)), match.group(3)
        if day:
            covered.add(dt.date(year, month, int(day)))
        else:
            for d in range(1, calendar.monthrange(year, month)[1] + 1):
                covered.add(dt.date(year, month, d))
    return covered


def _fmt(value: object) -> object:
    if value is None:
        return ""
    if isinstance(value, bool):
        return "TRUE" if value else "FALSE"
    if isinstance(value, dt.date):
        return value.isoformat()
    return value


def period_rows(world: World, sim: Simulator, period: Period) -> dict[str, list[Sequence[object]]]:
    """Rows of every source file for one period, keyed by file prefix."""
    rows: dict[str, list[Sequence[object]]] = {prefix: [] for _, prefix, _ in SOURCES}

    for s in world.stores.values():
        rows["stores"].append(
            (
                s.store_id,
                s.name,
                s.city,
                s.region,
                s.store_format,
                s.surface_m2,
                s.opening_date,
                s.latitude,
                s.longitude,
            )
        )
    for p in world.products:
        rows["products"].append(
            (p.product_id, p.name, p.category, p.subcategory, p.brand, p.is_private_label, money(p.price_cents))
        )

    world.ensure_customers_until(period.last)
    for c in world.customers:
        new_in_period = period.first <= c.signup_date <= period.last
        initial_load = period.first == START_DATE and c.signup_date < START_DATE
        if new_in_period or initial_load:
            rows["customers"].append(
                (
                    c.customer_id,
                    c.salutation,
                    c.birth_date,
                    c.signup_date,
                    c.signup_channel,
                    c.email_opt_in,
                    c.sms_opt_in,
                    c.home_latitude,
                    c.home_longitude,
                )
            )

    for day in period.days():
        for t in sim.tickets(day):
            hour, minute = divmod(t.minute, 60)
            rows["tickets"].append(
                (
                    t.ticket_id,
                    day,
                    f"{day.isoformat()} {hour:02d}:{minute:02d}:00",
                    t.store_id,
                    t.customer_id,
                    t.channel,
                    t.item_count,
                    money(t.total_cents),
                )
            )
            for number, (product_id, quantity, unit, discount, amount) in enumerate(t.lines, start=1):
                rows["ticket_lines"].append(
                    (t.ticket_id, number, product_id, quantity, money(unit), f"{discount / 100:.2f}", money(amount))
                )
        for review_id, t, rating, text in sim.reviews(day):
            rows["reviews"].append((review_id, t.ticket_id, t.customer_id, t.store_id, day, rating, text))
    return rows


def stage_path(folder: str, prefix: str, period: Period) -> str:
    """Path of a file in the stage, relative to the stage root."""
    return f"{folder}/{period.first.year}/{prefix}_{period.label}.csv.gz"


def write_csv_gz(path: str, header: Sequence[str], rows: Iterable[Sequence[object]]) -> None:
    """UTF-8 CSV, gzip with a fixed timestamp: same rows, same bytes."""
    buffer = io.StringIO()
    writer = csv.writer(buffer, lineterminator="\n", quoting=csv.QUOTE_MINIMAL)
    writer.writerow(header)
    for row in rows:
        writer.writerow([_fmt(v) for v in row])
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as raw, gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz:
        gz.write(buffer.getvalue().encode("utf-8"))


def write_periods(periods: Sequence[Period], out_dir: str) -> dict[str, int]:
    """Write the files of `periods` under out_dir/<stage path>; return row counts."""
    world = World()
    sim = Simulator(world)
    counts: dict[str, int] = {prefix: 0 for _, prefix, _ in SOURCES}
    for period in periods:
        rows = period_rows(world, sim, period)
        for folder, prefix, header in SOURCES:
            write_csv_gz(os.path.join(out_dir, stage_path(folder, prefix, period)), header, rows[prefix])
            counts[prefix] += len(rows[prefix])
    return counts


# =============================================================================
# Snowflake procedure handler
# =============================================================================


def run(session, end_date: dt.date | None = None) -> dict:  # pragma: no cover - needs Snowflake
    """Generate the missing source files up to `end_date` (default: yesterday, Paris time)."""
    if end_date is None:
        end_date = session.sql(
            "SELECT (CONVERT_TIMEZONE('Europe/Paris', CURRENT_TIMESTAMP())::DATE - 1) AS d"
        ).collect()[0]["D"]
    listing = session.sql(f"LIST {STAGE}/{ANCHOR_FOLDER}/").collect()
    periods = plan_periods(covered_days(row["name"] for row in listing), end_date)
    if not periods:
        return {"end_date": end_date.isoformat(), "periods": 0, "message": "Nothing to generate."}

    with tempfile.TemporaryDirectory() as out_dir:
        counts = write_periods(periods, out_dir)
        # One PUT per stage folder (source/year). Tickets last: a period only
        # counts as generated once its tickets file is in the stage.
        for folder, _, _ in SOURCES:
            source_dir = os.path.join(out_dir, folder)
            for year in sorted(os.listdir(source_dir)):
                session.file.put(
                    os.path.join(source_dir, year, "*.csv.gz"),
                    f"{STAGE}/{folder}/{year}/",
                    auto_compress=False,
                    overwrite=False,
                )
    return {
        "end_date": end_date.isoformat(),
        "periods": len(periods),
        "first": periods[0].label,
        "last": periods[-1].label,
        "rows": counts,
    }


# =============================================================================
# Local use
# =============================================================================


def main(argv: Sequence[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--start", type=dt.date.fromisoformat, default=START_DATE)
    parser.add_argument("--end", type=dt.date.fromisoformat, required=True)
    parser.add_argument("--out", required=True, help="output folder (mirrors the stage layout)")
    args = parser.parse_args(argv)
    periods = plan_periods(set(), args.end, start=args.start)
    print(json.dumps(write_periods(periods, args.out), indent=2))


if __name__ == "__main__":
    main()
