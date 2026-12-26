# Great Britain electricity dashboard

Loads a year of public electricity data from two APIs into PostgreSQL, shapes it
with SQL views, and shows it in a Power BI report.

![Power BI report: headline figures, generation by source, carbon intensity by month, and wholesale price by hour and by wind share](dashboard.png)

```
Elexon + Carbon Intensity APIs  ->  load_energy.py  ->  PostgreSQL  ->  SQL views  ->  energy.pbix
```

## Findings (25 Dec 2025 to 24 Dec 2026)

- Wholesale prices were lower when wind was stronger: £150/MWh on average when wind
  supplied under 10% of generation, £82/MWh when it supplied 50% or more.
- Prices peaked at about £150/MWh around 6pm and were lowest around midday.
- November had the highest average carbon intensity (172 gCO2/kWh) and price (£200/MWh).

These are patterns in one year of data, not proof of cause.

## Files

| File | Purpose |
|---|---|
| `setup_db.ps1` | One-time setup: creates the `energy` database and a login for the loader |
| `load_energy.py` | Downloads the data and loads it; safe to run again |
| `sql/01_schema.sql` | Tables |
| `sql/02_views.sql` | Reporting views, including `v_load_check` for data gaps |
| `energy.pbix` | Power BI report |
| `dashboard.png` | Screenshot of the report |

## Run it

Needs Windows, PostgreSQL 17 on port 5432, Python 3.11+ and Power BI Desktop.

```powershell
pip install requests
powershell -ExecutionPolicy Bypass -File .\setup_db.ps1
python load_energy.py
```

Then open `energy.pbix`, click **Refresh**, and sign in with a PostgreSQL user that can
read the `energy` database. For later updates, run `python load_energy.py --days 7`.

The setup script saves the loader's random password in `.energy_pgpass` in your user
folder, not in this repository.

## Data notes

- Generation in GWh comes from Elexon and leaves out most solar. The wind, solar and
  hydro share comes from the Carbon Intensity API, which includes solar.
- Interconnectors show imports only; the source reports exports as zero.
- Elexon changes its time resolution with the length of the request, so the loader always
  asks for 7 days at a time to get half-hourly data.
- The Carbon Intensity API cuts generation-mix responses off at the end of a calendar
  year, so the loader sends a second request when a week crosses 1 January.
- In nine half hours the Elexon feed reported implausibly low totals. They are kept as
  published and flagged in `v_load_check`.

## Sources

- [Elexon Insights Solution](https://bmrs.elexon.co.uk/)
- [Carbon Intensity API](https://carbonintensity.org.uk/), National Energy System Operator
