-- One row per Discord channel. Grain: channel_id.
-- Backs sample query #3 (messages per channel).

with messages as (

    select channel_id, channel_name
    from {{ ref('stg_discord_messages') }}
    where channel_id is not null

)

select
    {{ dbt_utils.generate_surrogate_key(['channel_id']) }} as channel_key,
    channel_id,
    max(channel_name) as channel_name      -- collapse any name variation to one label
from messages
group by channel_id
