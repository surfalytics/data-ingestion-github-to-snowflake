-- Reaction fact. Grain: one row per (message_id, emoji).
-- Backs sample query #5 (total reactions per emoji). Unnests the reactions array.
-- Iceberg, identity-partitioned by year-month.
{{ config(partitioned_by=['partition_month']) }}

with messages as (

    select
        message_id,
        channel_id,
        author_id,
        message_date,
        dt,
        reactions
    from {{ ref('stg_discord_messages') }}
    where cardinality(reactions) > 0

)

select
    m.message_id,
    r.emoji,
    {{ dbt_utils.generate_surrogate_key(['m.channel_id']) }} as channel_key,
    {{ dbt_utils.generate_surrogate_key(['m.author_id']) }}  as author_key,
    {{ dbt_utils.generate_surrogate_key(['m.message_date']) }} as date_key,
    m.channel_id,
    m.author_id,
    m.message_date,
    r.count as reaction_count,
    substr(m.dt, 1, 7) as partition_month
from messages m
cross join unnest(m.reactions) as t (r)
