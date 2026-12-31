-- Every cent of net revenue (gross - fees - refunds) is either in a payout or
-- still pending, to the cent. The left side comes straight from staging; the
-- right side comes from the two marts, so a dropped row or a join fan-out in
-- either mart breaks the equality.
--
-- "Paid out" here is what the payouts should contain (sum of expected_amount).
-- The actual payout amounts differ from it by exactly the differences that
-- fct_payout_reconciliation flags, and the planted-problems test pins those.
with staged as (
    select
        (select sum(gross_amount - fee_amount) from {{ ref('stg_payments') }} where payment_status = 'succeeded')
      - (select sum(refund_amount) from {{ ref('stg_refunds') }})  as net_revenue
),

payouts as (
    select sum(expected_amount) as paid_out
    from {{ ref('fct_payout_reconciliation') }}
),

daily as (
    select
        sum(net_amount)      as net_revenue,
        sum(pending_amount)  as pending
    from {{ ref('fct_daily_clinic_revenue') }}
)

select
    s.net_revenue               as staged_net_revenue,
    d.net_revenue               as daily_net_revenue,
    p.paid_out,
    d.pending,
    p.paid_out + d.pending      as paid_out_plus_pending
from staged s
cross join payouts p
cross join daily d
where d.net_revenue is null
   or s.net_revenue <> p.paid_out + d.pending
   or s.net_revenue <> d.net_revenue
