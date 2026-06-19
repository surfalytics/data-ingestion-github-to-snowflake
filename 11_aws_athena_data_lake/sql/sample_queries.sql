-- Sample Athena queries over surfalytics_discord.discord_messages.
-- Run one at a time in the Athena console, or pass a single statement to
-- run_query.sh (which executes exactly one query per call).

-- 1. Total messages (sum across all daily partitions).
SELECT count(*) AS total_messages
FROM surfalytics_discord.discord_messages;

-- 2. Messages per day — proves partition projection resolves every dt.
SELECT dt, count(*) AS messages
FROM surfalytics_discord.discord_messages
GROUP BY dt
ORDER BY dt;

-- 3. Most active channels.
SELECT channel_name, count(*) AS messages
FROM surfalytics_discord.discord_messages
GROUP BY channel_name
ORDER BY messages DESC;

-- 4. Top authors by message count.
SELECT author, count(*) AS messages
FROM surfalytics_discord.discord_messages
GROUP BY author
ORDER BY messages DESC
LIMIT 20;

-- 5. Total reaction count per emoji — proves the nested array<struct> parses.
SELECT r.emoji, sum(r.count) AS total_reactions
FROM surfalytics_discord.discord_messages
CROSS JOIN UNNEST(reactions) AS t (r)
GROUP BY r.emoji
ORDER BY total_reactions DESC;

-- 6. Messages that carry at least one attachment.
SELECT dt, author, channel_name, cardinality(attachments) AS num_attachments
FROM surfalytics_discord.discord_messages
WHERE cardinality(attachments) > 0
ORDER BY num_attachments DESC
LIMIT 50;

-- 7. Monthly message volume — parses the ISO-8601 timestamp string.
SELECT date_trunc('month', from_iso8601_timestamp("timestamp")) AS month,
       count(*) AS messages
FROM surfalytics_discord.discord_messages
GROUP BY date_trunc('month', from_iso8601_timestamp("timestamp"))
ORDER BY month;

-- 8. Partition-pruned scan — only reads the November 2023 prefixes.
SELECT count(*) AS november_messages
FROM surfalytics_discord.discord_messages
WHERE dt BETWEEN '2023-11-01' AND '2023-11-30';
