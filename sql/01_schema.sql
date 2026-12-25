-- Raw tables. All timestamps are the UTC start of a half-hour period.
CREATE SCHEMA IF NOT EXISTS energy;

CREATE TABLE IF NOT EXISTS energy.generation (
    period_start timestamptz NOT NULL,
    fuel_code    text        NOT NULL,
    mw           numeric     NOT NULL,   -- average MW over the half hour
    PRIMARY KEY (period_start, fuel_code)
);

CREATE TABLE IF NOT EXISTS energy.generation_mix (
    period_start timestamptz NOT NULL,
    fuel         text        NOT NULL,
    pct          numeric     NOT NULL,
    PRIMARY KEY (period_start, fuel)
);

CREATE TABLE IF NOT EXISTS energy.carbon_intensity (
    period_start  timestamptz PRIMARY KEY,
    forecast_gco2 numeric,
    actual_gco2   numeric,               -- gCO2 per kWh; can be missing
    rating        text
);

CREATE TABLE IF NOT EXISTS energy.market_price (
    period_start  timestamptz PRIMARY KEY,
    price_gbp_mwh numeric NOT NULL,
    volume_mwh    numeric NOT NULL
);

-- Names for the Elexon fuel codes.
CREATE TABLE IF NOT EXISTS energy.fuel (
    fuel_code text PRIMARY KEY,
    fuel_name text NOT NULL,
    category  text NOT NULL
);

INSERT INTO energy.fuel VALUES
    ('WIND',    'Wind',                          'Wind'),
    ('CCGT',    'Gas (combined cycle)',          'Gas'),
    ('OCGT',    'Gas (open cycle)',              'Gas'),
    ('NUCLEAR', 'Nuclear',                       'Nuclear'),
    ('BIOMASS', 'Biomass',                       'Biomass'),
    ('NPSHYD',  'Hydro',                         'Hydro & storage'),
    ('PS',      'Pumped storage',                'Hydro & storage'),
    ('COAL',    'Coal',                          'Other'),
    ('OIL',     'Oil',                           'Other'),
    ('OTHER',   'Other',                         'Other'),
    ('INTFR',   'IFA (France)',                  'Imports'),
    ('INTIFA2', 'IFA2 (France)',                 'Imports'),
    ('INTELEC', 'ElecLink (France)',             'Imports'),
    ('INTNED',  'BritNed (Netherlands)',         'Imports'),
    ('INTNEM',  'Nemo Link (Belgium)',           'Imports'),
    ('INTNSL',  'North Sea Link (Norway)',       'Imports'),
    ('INTVKL',  'Viking Link (Denmark)',         'Imports'),
    ('INTIRL',  'Moyle (Northern Ireland)',      'Imports'),
    ('INTEW',   'East-West (Ireland)',           'Imports'),
    ('INTGRNL', 'Greenlink (Ireland)',           'Imports')
ON CONFLICT (fuel_code) DO UPDATE
    SET fuel_name = EXCLUDED.fuel_name, category = EXCLUDED.category;
