-- Refunds are only made against succeeded payments, each refund is positive, and
-- all refunds on one payment together never exceed what was paid. Partial
-- refunds, including two on the same payment, are allowed.
with refunds_per_payment as (
    select
        payment_id,
        count(*)            as refund_count,
        min(refund_amount)  as smallest_refund,
        sum(refund_amount)  as total_refunded
    from {{ ref('stg_refunds') }}
    group by payment_id
)

select
    p.payment_id,
    p.payment_status,
    p.gross_amount,
    r.refund_count,
    r.smallest_refund,
    r.total_refunded
from refunds_per_payment r
inner join {{ ref('stg_payments') }} p on p.payment_id = r.payment_id
where p.payment_status <> 'succeeded'
   or r.smallest_refund <= 0
   or r.total_refunded > p.gross_amount
