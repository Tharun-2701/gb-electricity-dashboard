-- Run by setup_db.ps1 as the postgres superuser. Safe to run again.
\getenv loader_pw ENERGY_LOADER_PW
SELECT 'CREATE ROLE energy_loader LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'energy_loader') \gexec
ALTER ROLE energy_loader PASSWORD :'loader_pw';
SELECT 'CREATE DATABASE energy OWNER energy_loader'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'energy') \gexec
