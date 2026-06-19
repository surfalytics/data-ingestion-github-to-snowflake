-- Daily channel activity aggregate. Grain: one row per (message_date, channel_id).
-- Backs sample queries #2 (per day), #3 (per channel), #4 (author distribution).
-- Iceberg, identity-partitioned by year-month.
{{ config(partitioned_by=['partition_month']) }}

with messages as (

    select * from {{ ref('stg_discord_messages') }}

)

select
    m.message_date,
    m.channel_id,
    {{ dbt_utils.generate_surrogate_key(['m.channel_id']) }}   as channel_key,
    {{ dbt_utils.generate_surrogate_key(['m.message_date']) }} as date_key,
    count(*)                                  as message_count,
    count(distinct m.author_id)               as distinct_authors,
    sum(m.reaction_count)                     as total_reactions,
    sum(if(m.has_attachment, 1, 0))           as messages_with_attachments,
    substr(m.dt, 1, 7)                        as partition_month
from messages m
group by
    m.message_date,
    m.channel_id,
    m.dt
