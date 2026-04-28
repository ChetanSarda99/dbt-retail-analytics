-- The sum of lifetime_revenue in the CLV mart must match the sum of gross_revenue
-- in fct_orders for completed orders. Any drift means aggregation broke.
with clv as (
    select round(sum(lifetime_revenue), 2) as total from {{ ref('customer_lifetime_value') }}
),
fct as (
    select round(sum(gross_revenue), 2) as total
    from {{ ref('fct_orders') }}
    where order_status = 'completed'
)
select clv.total as clv_total, fct.total as fct_total
from clv, fct
where abs(clv.total - fct.total) > 0.01
