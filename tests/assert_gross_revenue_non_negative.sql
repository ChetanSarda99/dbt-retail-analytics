-- Completed orders should never produce negative gross revenue.
select
    order_id,
    gross_revenue
from {{ ref('fct_orders') }}
where order_status = 'completed'
  and gross_revenue < 0
