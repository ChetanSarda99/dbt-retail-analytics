{{ config(materialized='table') }}

select
    date_trunc('month', order_date)::date as revenue_month,
    order_channel,
    count(distinct order_id)              as orders,
    sum(quantity)                         as units_sold,
    round(sum(gross_revenue), 2)          as gross_revenue,
    round(sum(gross_margin), 2)           as gross_margin
from {{ ref('fct_orders') }}
where order_status = 'completed'
group by 1, 2
order by 1, 2
