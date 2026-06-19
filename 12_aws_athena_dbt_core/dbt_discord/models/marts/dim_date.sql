-- Calendar dimension covering the data range. Grain: date_day.
-- Backs sample query #7 (monthly volume) and any time-based slicing.

with spine as (

    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('2023-10-01' as date)",
        end_date="current_date + interval '1' day"
    ) }}

)

select
    cast(date_day as date)                      as date_day,
    {{ dbt_utils.generate_surrogate_key(['date_day']) }} as date_key,
    year(date_day)                              as year,
    month(date_day)                             as month,
    day(date_day)                               as day_of_month,
    day_of_week(date_day)                       as day_of_week,        -- 1=Monday .. 7=Sunday
    date_format(date_day, '%Y-%m')              as year_month,
    date_trunc('month', date_day)               as month_start
from spine
