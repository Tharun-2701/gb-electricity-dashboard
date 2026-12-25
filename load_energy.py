"""Load Great Britain electricity data from public APIs into PostgreSQL.

    python load_energy.py             # last 365 full days
    python load_energy.py --days 7    # quick refresh

Re-running is safe: existing half hours are updated, not duplicated.
"""
import argparse
import csv
import io
import os
import subprocess
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import requests

HERE = Path(__file__).resolve().parent
PSQL = os.environ.get("PSQL", r"C:\Program Files\PostgreSQL\17\bin\psql.exe")
ELEXON = "https://data.elexon.co.uk/bmrs/api/v1"
CARBON = "https://api.carbonintensity.org.uk"
HALF_HOUR = timedelta(minutes=30)
# Elexon changes resolution with the length of the request (1 day gives 5-minute
# data, 30 days gives hourly). Seven days gives half-hourly data.
WINDOW = timedelta(days=7)

TABLES = {
    "generation": (["period_start", "fuel_code", "mw"], 2),
    "generation_mix": (["period_start", "fuel", "pct"], 2),
    "carbon_intensity": (["period_start", "forecast_gco2", "actual_gco2", "rating"], 1),
    "market_price": (["period_start", "price_gbp_mwh", "volume_mwh"], 1),
}


def get(session, url, **params):
    for attempt in range(5):
        try:
            r = session.get(url, params=params, timeout=60)
            if r.status_code != 429 and r.status_code < 500:
                r.raise_for_status()
                return r.json()
            problem = f"HTTP {r.status_code}"
        except (requests.ConnectionError, requests.Timeout) as e:
            problem = type(e).__name__
        if attempt < 4:
            time.sleep(2 ** attempt)
    sys.exit(f"Gave up on {url}: {problem}")


def when(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


def fetch(session, start, end):
    """Return rows for each table with start <= period_start < end."""
    a, b = (t.strftime("%Y-%m-%dT%H:%MZ") for t in (start, end))
    rows = {name: [] for name in TABLES}

    summary = get(session, f"{ELEXON}/generation/outturn/summary",
                  startTime=a, endTime=b, format="json")
    times = sorted(when(r["startTime"]) for r in summary)
    if any(t.minute % 30 for t in times) or not any(
            y - x == HALF_HOUR for x, y in zip(times, times[1:])):
        sys.exit(f"Elexon did not return half-hourly data for {a} to {b}")
    for r in summary:
        for x in r["data"]:
            rows["generation"].append((when(r["startTime"]), x["fuelType"], x["generation"]))

    mix = get(session, f"{CARBON}/generation/{a}/{b}")["data"]
    new_year = datetime(end.year, 1, 1, tzinfo=timezone.utc)
    if start < new_year < end:  # this endpoint stops at the end of the calendar year
        mix += get(session, f"{CARBON}/generation/{new_year:%Y-%m-%dT%H:%MZ}/{b}")["data"]
    for r in mix:
        for x in r["generationmix"]:
            rows["generation_mix"].append((when(r["from"]), x["fuel"], x["perc"]))

    for r in get(session, f"{CARBON}/intensity/{a}/{b}")["data"]:
        i = r["intensity"]
        rows["carbon_intensity"].append((when(r["from"]), i["forecast"], i["actual"], i["index"]))

    prices = get(session, f"{ELEXON}/balancing/pricing/market-index",
                 **{"from": a, "to": b, "format": "json"})["data"]
    for r in prices:
        if r["dataProvider"] == "APXMIDP":  # the other provider reports zeros
            rows["market_price"].append((when(r["startTime"]), r["price"], r["volume"]))

    # The APIs also return a period just outside the window; drop it.
    return {name: [r for r in rs if start <= r[0] < end] for name, rs in rows.items()}


def psql(script):
    env = {**os.environ, "PGPASSFILE": str(Path.home() / ".energy_pgpass"), "PGCLIENTENCODING": "UTF8"}
    result = subprocess.run(
        [PSQL, "-X", "-q", "-w", "-h", "localhost", "-U", "energy_loader", "-d", "energy",
         "-v", "ON_ERROR_STOP=1"],
        input=script, text=True, encoding="utf-8", env=env)
    if result.returncode:
        sys.exit("psql failed; nothing from this run was saved.")


def upsert_script(table, rows):
    columns, key_count = TABLES[table]
    unique = {r[:key_count]: r for r in rows}
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    for r in unique.values():
        writer.writerow([r[0].isoformat(), *r[1:]])
    cols, keys = ", ".join(columns), ", ".join(columns[:key_count])
    updates = ", ".join(f"{c} = EXCLUDED.{c}" for c in columns[key_count:])
    return (f"CREATE TEMP TABLE new_{table} (LIKE energy.{table}) ON COMMIT DROP;\n"
            f"COPY new_{table} ({cols}) FROM STDIN WITH (FORMAT csv);\n{out.getvalue()}\\.\n"
            f"INSERT INTO energy.{table} ({cols}) SELECT {cols} FROM new_{table}\n"
            f"ON CONFLICT ({keys}) DO UPDATE SET {updates};\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--days", type=int, default=365, help="full days to load (default 365)")
    days = parser.parse_args().days
    if days < 1:
        parser.error("--days must be at least 1")

    end = datetime.now(timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)
    first = end - timedelta(days=days)
    rows = {name: [] for name in TABLES}
    # Always request full 7-day windows, then trim, so the resolution stays half-hourly.
    with requests.Session() as session:
        stop = end
        while stop > first:
            print(f"Fetching {stop - WINDOW:%Y-%m-%d} to {stop:%Y-%m-%d}", flush=True)
            for name, rs in fetch(session, stop - WINDOW, stop).items():
                rows[name] += [r for r in rs if r[0] >= first]
            stop -= WINDOW

    empty = [name for name, rs in rows.items() if not rs]
    if empty:
        sys.exit(f"No rows returned for: {', '.join(empty)}")

    schema = (HERE / "sql/01_schema.sql").read_text(encoding="utf-8")
    views = (HERE / "sql/02_views.sql").read_text(encoding="utf-8")
    loads = "".join(upsert_script(name, rs) for name, rs in rows.items())
    psql(f"SET client_min_messages = warning;\nBEGIN;\n{schema}\n{loads}\n{views}\nCOMMIT;\n")
    for name, rs in rows.items():
        print(f"{name}: {len(rs):,} rows")


if __name__ == "__main__":
    main()
