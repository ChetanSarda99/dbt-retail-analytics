with src as (
    select * from {{ ref('payouts') }}
)
select
    upper(trim(payout_id))         as payout_id,
    upper(trim(clinic_id))         as clinic_id,
    cast(paid_out_at as date)      as payout_date,
    cast(amount as decimal(12,2))  as payout_amount
from src
