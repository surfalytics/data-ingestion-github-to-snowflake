-- Cleaned, typed, one-row-per-message view over the Week 11 raw table.
-- Parses the ISO-8601 timestamp, derives attachment/reaction helpers, and keeps the
-- reactions array so fct_message_reactions can unnest it downstream.

with source as (

    select * from {{ source('discord', 'discord_messages') }}

)

select
    message_id,
    channel_id,
    channel_name,
    thread_id,
    thread_name,
    author_id,
    author,
    content,
    reactions,                                                  -- array<struct<emoji,count>>, unnested downstream
    attachments,                                                -- array<string>
    -- from_iso8601_timestamp returns "timestamp with time zone", which Athena/Glue
    -- can't store as a column type (view or Iceberg); cast to a plain timestamp.
    cast(from_iso8601_timestamp("timestamp") as timestamp) as message_ts,
    cast(dt as date)                               as message_date,
    dt,                                                         -- keep raw partition string for partitioning facts
    length(content)                                as content_length,
    cardinality(attachments)                       as num_attachments,
    cardinality(attachments) > 0                   as has_attachment,
    coalesce(
        reduce(reactions, 0, (s, r) -> s + r.count, s -> s),
        0
    )                                              as reaction_count   -- total reactions on the message

from source
where message_id is not null
