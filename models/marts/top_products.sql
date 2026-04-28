{{ config(materialized='table') }}

select
    product_id,
    category,
    count(distinct order_id)            as orders,
    sum(quantity)                       as units_sold,
    round(sum(gross_revenue), 2)        as gross_revenue,
    round(sum(gross_margin), 2)         as gross_margin,
    rank() over (order by sum(gross_revenue) desc) as revenue_rank
from {{ ref('fct_orders') }}
where order_status = 'completed'
group by 1, 2
