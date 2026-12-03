-- ETA for matching and enhancing, from current rates and the enhancement yield so far.
-- Rates come from the last :window minutes of tracking.sql snapshots (default 30): psql -v window=60 -f eta.sql

-- To run: 
-- docker compose --env-file .config/.env.secret exec -T postgres psql -U pguser -d references -v window=30 < scripts/eta.sql
\if :{?window}
\else
    \set window 30
\endif
\x on
WITH m AS (
    SELECT key,
           (array_agg(value ORDER BY timestamp))[1]                   AS v0,
           (array_agg(value ORDER BY timestamp DESC))[1]              AS v1,
           extract(epoch FROM max(timestamp) - min(timestamp)) / 60   AS mins,
           extract(epoch FROM now()::timestamp - max(timestamp)) / 60 AS age
    FROM monitoring
    WHERE type = 'orig'
      AND timestamp > now() - make_interval(mins => :window)
      AND key IN ('records_evaluated', 'matches_enhancement_submitted')
    GROUP BY key
),
rate AS (
    SELECT max((v1 - v0) / nullif(mins, 0)) FILTER (WHERE key = 'records_evaluated')             AS match_per_min,
           max((v1 - v0) / nullif(mins, 0)) FILTER (WHERE key = 'matches_enhancement_submitted') AS submitted_per_min,
           max(age)                                                                               AS snapshot_age
    FROM m
),
rec AS (
    SELECT count(*) FILTER (WHERE evaluated IS NOT TRUE AND has_eligible_abstract IS NOT FALSE
                              AND encountered_parsing_error IS NOT TRUE)                         AS left_to_check,
           count(*) FILTER (WHERE evaluated)                                                    AS evaluated,
           count(*) FILTER (WHERE evaluated IS NOT TRUE
                              AND (has_eligible_abstract IS FALSE OR encountered_parsing_error)) AS skipped
    FROM records
),
enh AS (
    SELECT count(*) FILTER (WHERE abstract_enhancement_required) AS required,
           count(*) FILTER (WHERE enhancement_requested)         AS requested,
           count(*) FILTER (WHERE enhancement_submitted)         AS submitted
    FROM m2m_record_ods
),
p AS (
    -- Some records still to check will be skipped for a short abstract, so scale by the share actually evaluated so far
    SELECT rec.*, enh.*, rate.*,
           rec.left_to_check * rec.evaluated::float8 / nullif(rec.evaluated + rec.skipped, 0) AS to_evaluate,
           enh.requested::float8 / nullif(rec.evaluated, 0)                                   AS yield,
           EXISTS (SELECT 1 FROM search_ingest WHERE is_queueing AND NOT is_queued)            AS transfer_running
    FROM rec, enh, rate
),
eta AS (
    SELECT p.*,
           requested - submitted + to_evaluate * yield                                          AS enhancements_left,
           to_evaluate / nullif(match_per_min, 0)                                               AS match_min,
           greatest(to_evaluate / nullif(match_per_min, 0),
                    (requested - submitted + to_evaluate * yield) / nullif(submitted_per_min, 0)) AS all_min
    FROM p
)
SELECT left_to_check                                                                 AS records_left,
       round(match_per_min::numeric)                                                 AS records_per_min,
       round(100 * yield::numeric, 1)                                                AS enhancement_yield_pct,
       round(enhancements_left::numeric)                                             AS enhancements_left,
       round(submitted_per_min::numeric)                                             AS enhancements_per_min,
       to_char(now() + match_min * interval '1 minute', 'YYYY-MM-DD HH24:MI TZ')     AS matching_done_at,
       to_char(now() + all_min * interval '1 minute', 'YYYY-MM-DD HH24:MI TZ')       AS all_done_at,
       concat_ws('; ',
                 CASE WHEN transfer_running THEN 'transfer still running, ETA is optimistic' END,
                 CASE WHEN snapshot_age > 2 THEN 'no tracking snapshot for ' || round(snapshot_age::numeric) || ' min' END,
                 CASE WHEN required > requested THEN (required - requested) || ' enhancement requests failed, not in ETA' END
       )                                                                             AS warnings
FROM eta;
