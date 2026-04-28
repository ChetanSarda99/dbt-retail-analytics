with src as (
    select * from {{ ref('products') }}
)
select
    cast(product_id as integer)   as product_id,
    trim(product_name)            as product_name,
    trim(category)                as category,
    cast(unit_price as double)    as unit_price,
    cast(cost as double)          as unit_cost,
    cast(unit_price as double) - cast(cost as double) as unit_margin,
    case when lower(cast(is_active as varchar)) = 'true' then true else false end as is_active
from src
