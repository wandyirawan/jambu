-- Jambu — Auto-create Rumman databases
-- Executed by PostgreSQL docker-entrypoint-initdb.d on first run.
-- Each CREATE DATABASE is guarded so re-runs are safe.

SELECT 'CREATE DATABASE salak'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'salak')\gexec

SELECT 'CREATE DATABASE orange'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'orange')\gexec

SELECT 'CREATE DATABASE lime'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'lime')\gexec

SELECT 'CREATE DATABASE granate'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'granate')\gexec
