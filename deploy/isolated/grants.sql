BEGIN;
GRANT SELECT, INSERT ON orders, reports TO senketsu_api;
GRANT SELECT ON senketsu_subscriptions TO senketsu_api, senketsu_worker;
GRANT USAGE ON SEQUENCE senketsu_broker_seq TO senketsu_api, senketsu_worker;
GRANT INSERT ON senketsu_deliveries TO senketsu_api;
GRANT SELECT, DELETE, UPDATE (attempt, lease_token, lease_slot, lease_until, available_at, renew_until, dead_at, reason)
    ON senketsu_deliveries TO senketsu_worker;
GRANT SELECT, UPDATE (due_ns, attempt, lease_token, available_at, failures, last_failed_ns)
    ON senketsu_cron TO senketsu_api;
GRANT USAGE ON SEQUENCE senketsu_cron_seq TO senketsu_api;
COMMIT;
