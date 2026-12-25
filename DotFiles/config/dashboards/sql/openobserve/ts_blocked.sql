-- oo: type=logs x=time_ist,reason
-- The rule that stopped a run (from the event's text). The command itself is
-- in "Failed runs" (status: blocked). No run has been blocked yet, so the
-- event's own fields (command, project) don't exist as columns until one is.
SELECT
  to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d %H:%M:%S') AS time_ist,
  regexp_replace(body, '^Blocked: ', '') AS reason
FROM "toolshelf"
WHERE event_name = 'toolshelf.blocked'
ORDER BY _timestamp DESC
LIMIT 50
