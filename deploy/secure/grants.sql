BEGIN;
GRANT SELECT, INSERT ON orders, reports TO senketsu_app;
GRANT SELECT ON senketsu_subscriptions TO senketsu_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON senketsu_deliveries TO senketsu_app;
GRANT USAGE ON SEQUENCE senketsu_broker_seq TO senketsu_app;
COMMIT;
