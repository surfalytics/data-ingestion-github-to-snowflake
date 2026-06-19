-- One row per Discord author. Grain: author_id.
-- Backs sample query #4 (top authors).

with messages as (

    select author_id, author
    from {{ ref('stg_discord_messages') }}
    where author_id is not null

)

select
    {{ dbt_utils.generate_surrogate_key(['author_id']) }} as author_key,
    author_id,
    max(author) as author
from messages
group by author_id
