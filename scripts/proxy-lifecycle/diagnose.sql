BEGIN READ ONLY;
SET LOCAL statement_timeout = '10s';
SET LOCAL TIME ZONE 'UTC';
SELECT clock_timestamp(), current_setting('transaction_isolation') AS isolation;
SELECT deadlocks, stats_reset FROM pg_stat_database WHERE datname=current_database();
SELECT date_trunc('second', r.created_at) AS utc_second,
       count(*) AS reservations,
       count(*) FILTER (WHERE r.activated) AS activated,
       count(*) FILTER (WHERE s.id IS NULL) AS missing_session,
       count(*) FILTER (WHERE NOT r.activated AND s.id IS NOT NULL) AS unused_with_session,
       count(*) FILTER (WHERE r.settled_at IS NULL) AS unsettled,
       sum(r.upload_bytes+r.download_bytes) AS bytes,
       min(s.last_report_at-s.connected_at) AS min_report_delta
FROM proxy_usage_reservations r
LEFT JOIN network_sessions s ON s.agent_id=r.node_id AND s.agent_session_id=r.tunnel_id::text
WHERE r.node_id='proxy-ca-01'
  AND r.created_at >= '2026-12-12 05:46:10+00'
  AND r.created_at < '2026-12-12 05:46:20+00'
GROUP BY 1 ORDER BY 1;
ROLLBACK;
