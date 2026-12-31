{{ config(materialized='table') }}

-- Grain: one row per clinic per day with a successful payment or a refund.
-- Payments count on the day they were paid, refunds on the day they were made.
-- Same rule as fct_payout_reconciliation: payments and refunds are summed to one
-- row per clinic-day separately, then joined, so a payment with two refunds is
-- never counted twice. The full outer join keeps days that only have refunds.

with payments_per_day as (
    select
        clinic_id,
        cast(paid_at as date)  as revenue_date,
        count(*)               as payment_count,
        sum(gross_amount)      as gross_amount,
        sum(fee_amount)        as fee_amount,
        sum(case when payout_id is null then gross_amount - fee_amount else 0 end) as pending_payments
    from {{ ref('stg_payments') }}
    where payment_status = 'succeeded'
    group by 1, 2
),

refunds_per_day as (
    select
        p.clinic_id,
        cast(r.refunded_at as date)  as revenue_date,
        count(*)                     as refund_count,
        sum(r.refund_amount)         as refund_amount,
        sum(case when r.payout_id is null then r.refund_amount else 0 end) as pending_refunds
    from {{ ref('stg_refunds') }} r
    -- many refunds to one payment, so this join cannot repeat a refund
    inner join {{ ref('stg_payments') }} p on p.payment_id = r.payment_id
    group by 1, 2
),

daily as (
    select
        coalesce(pd.clinic_id, rd.clinic_id)        as clinic_id,
        coalesce(pd.revenue_date, rd.revenue_date)  as revenue_date,
        coalesce(pd.payment_count, 0)               as payment_count,
        coalesce(rd.refund_count, 0)                as refund_count,
        coalesce(pd.gross_amount, 0)                as gross_amount,
        coalesce(pd.fee_amount, 0)                  as fee_amount,
        coalesce(rd.refund_amount, 0)               as refund_amount,
        coalesce(pd.pending_payments, 0) - coalesce(rd.pending_refunds, 0) as pending_amount
    from payments_per_day pd
    full outer join refunds_per_day rd
        on  rd.clinic_id = pd.clinic_id
        and rd.revenue_date = pd.revenue_date
)

select
    d.revenue_date,
    d.clinic_id,
    c.clinic_name,
    c.specialty,
    d.payment_count,
    d.refund_count,
    d.gross_amount,
    d.fee_amount,
    d.refund_amount,
    d.gross_amount - d.fee_amount - d.refund_amount  as net_amount,
    d.pending_amount
from daily d
left join {{ ref('stg_clinics') }} c on c.clinic_id = d.clinic_id
