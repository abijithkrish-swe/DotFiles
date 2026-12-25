-- oo: type=logs y=value
SELECT count(*) AS value FROM "claude" WHERE event_name = 'api_request'
