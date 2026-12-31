-- A failed card payment moves no money: it carries no fee and is never paid out.
select
    payment_id,
    fee_amount,
    payout_id
from {{ ref('stg_payments') }}
where payment_status = 'failed'
  and (fee_amount <> 0 or payout_id is not null)
