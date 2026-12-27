\set ON_ERROR_STOP on
CREATE ROLE senketsu_owner LOGIN;
CREATE ROLE senketsu_app LOGIN;
ALTER ROLE senketsu_app SET statement_timeout = '15s';
ALTER ROLE senketsu_app SET lock_timeout = '5s';
ALTER ROLE senketsu_app SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE senketsu_app SET search_path = pg_catalog, public;
GRANT senketsu_owner TO CURRENT_USER WITH INHERIT FALSE, SET TRUE;
CREATE DATABASE orders OWNER senketsu_owner;
\connect orders
SET ROLE senketsu_owner;
REVOKE ALL ON DATABASE orders FROM PUBLIC;
GRANT CONNECT ON DATABASE orders TO senketsu_app;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO senketsu_app;
RESET ROLE;
REVOKE senketsu_owner FROM CURRENT_USER;
