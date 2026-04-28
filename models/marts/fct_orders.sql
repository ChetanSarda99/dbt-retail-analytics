{{ config(materialized='table') }}

with o as (select * from {{ ref('stg_orders') }}),
     p as (select * from {{ ref('stg_products') }}),
     c as (select * from {{ ref('stg_customers') }})

select
    o.order_id,
    o.order_date,
    o.customer_id,
    c.customer_segment,
    c.country_code,
    o.product_id,
    p.category,
    o.quantity,
    p.unit_price,
    p.unit_cost,
    o.quantity * p.unit_price  as gross_revenue,
    o.quantity * p.unit_cost   as cost_of_goods,
    o.quantity * (p.unit_price - p.unit_cost) as gross_margin,
    o.order_status,
    o.order_channel
from o
left join p on p.product_id = o.product_id
left join c on c.customer_id = o.customer_id
