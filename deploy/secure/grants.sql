BEGIN;
GRANT SELECT, INSERT ON orders, reports TO senketsu_app;
GRANT SELECT ON senketsu_subscriptions TO senketsu_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON senketsu_deliveries TO senketsu_app;
GRANT USAGE ON SEQUENCE senketsu_broker_seq TO senketsu_app;
GRANT SELECT, UPDATE (due_ns, attempt, lease_token, available_at, failures, last_failed_ns)
    ON senketsu_cron TO senketsu_app;
GRANT USAGE ON SEQUENCE senketsu_cron_seq TO senketsu_app;
COMMIT;
