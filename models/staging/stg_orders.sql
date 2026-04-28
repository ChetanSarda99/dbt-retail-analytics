with src as (
    select * from {{ ref('orders') }}
)
select
    cast(order_id as integer)     as order_id,
    cast(customer_id as integer)  as customer_id,
    cast(product_id as integer)   as product_id,
    cast(order_date as date)      as order_date,
    cast(quantity as integer)     as quantity,
    lower(trim(status))           as order_status,
    lower(trim(channel))          as order_channel
from src
