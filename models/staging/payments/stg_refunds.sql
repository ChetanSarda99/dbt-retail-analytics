with src as (
    select * from {{ ref('refunds') }}
)
select
    upper(trim(refund_id))         as refund_id,
    upper(trim(payment_id))        as payment_id,
    cast(refunded_at as timestamp) as refunded_at,
    cast(amount as decimal(12,2))  as refund_amount,
    upper(trim(payout_id))         as payout_id   -- the payout this refund was deducted from
from src
