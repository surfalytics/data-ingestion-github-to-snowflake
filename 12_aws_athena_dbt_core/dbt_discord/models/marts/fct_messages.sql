-- Message fact. Grain: one row per message_id.
-- Backs sample queries #1 (total), #2 (per day), #6 (attachments), #7 (monthly), #8 (date range).
-- Iceberg, identity-partitioned by year-month (low-cardinality, ~28 partitions).
{{ config(partitioned_by=['partition_month']) }}

with messages as (

    select * from {{ ref('stg_discord_messages') }}

)

select
    m.message_id,
    {{ dbt_utils.generate_surrogate_key(['m.channel_id']) }} as channel_key,
    {{ dbt_utils.generate_surrogate_key(['m.author_id']) }}  as author_key,
    {{ dbt_utils.generate_surrogate_key(['m.message_date']) }} as date_key,
    m.channel_id,
    m.author_id,
    m.thread_id,
    m.message_date,
    m.message_ts,
    m.content_length,
    m.has_attachment,
    m.num_attachments,
    m.reaction_count,
    substr(m.dt, 1, 7) as partition_month        -- 'YYYY-MM' Iceberg partition key
from messages m
