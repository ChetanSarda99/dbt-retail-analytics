with src as (
    select * from {{ ref('payments') }}
)
select
    upper(trim(payment_id))       as payment_id,
    upper(trim(clinic_id))        as clinic_id,
    cast(paid_at as timestamp)    as paid_at,
    cast(amount as decimal(12,2)) as gross_amount,
    cast(fee as decimal(12,2))    as fee_amount,
    lower(trim(status))           as payment_status,
    upper(trim(payout_id))        as payout_id    -- null until the payment is paid out
from src
