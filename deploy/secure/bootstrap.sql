CREATE ROLE senketsu_owner LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
CREATE ROLE senketsu_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
CREATE DATABASE orders OWNER senketsu_owner;
REVOKE ALL ON DATABASE orders FROM PUBLIC;
GRANT CONNECT ON DATABASE orders TO senketsu_app;
ALTER ROLE senketsu_app SET statement_timeout = '15s';
ALTER ROLE senketsu_app SET lock_timeout = '5s';
ALTER ROLE senketsu_app SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE senketsu_app SET search_path = pg_catalog, public;
\connect orders
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO senketsu_app;
