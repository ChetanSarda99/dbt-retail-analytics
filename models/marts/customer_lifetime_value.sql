{{ config(materialized='table') }}

with f as (
    select * from {{ ref('fct_orders') }}
    where order_status = 'completed'
)
select
    customer_id,
    customer_segment,
    country_code,
    count(distinct order_id)                   as lifetime_orders,
    sum(quantity)                              as lifetime_units,
    round(sum(gross_revenue), 2)               as lifetime_revenue,
    round(sum(gross_margin), 2)                as lifetime_margin,
    round(sum(gross_revenue) / nullif(count(distinct order_id),0), 2) as avg_order_value,
    min(order_date)                            as first_order_date,
    max(order_date)                            as last_order_date
from f
group by 1,2,3
