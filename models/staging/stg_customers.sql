with src as (
    select * from {{ ref('customers') }}
)
select
    cast(customer_id as integer)        as customer_id,
    trim(first_name)                    as first_name,
    trim(last_name)                     as last_name,
    lower(trim(email))                  as email,
    upper(trim(country))                as country_code,
    cast(signup_date as date)           as signup_date,
    lower(trim(segment))                as customer_segment
from src
