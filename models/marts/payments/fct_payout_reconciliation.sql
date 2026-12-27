{{ config(materialized='table') }}

-- Grain: one row per payout. Expected = its payments' (amount - fee) minus its
-- refunds; actual = what was paid out; difference = actual - expected.
--
-- Why each child table is summed before the join: a payment can have more than
-- one refund. Join payments straight to refunds on payment_id and a payment with
-- two refunds comes back as two rows, so its amount and fee are summed twice,
-- expected comes out one payment too high, and a correct payout is flagged as
-- short. Joining payouts to both payments and refunds on payout_id is worse: the
-- rows multiply (payments x refunds), so each payment repeats once per refund
-- and each refund once per payment. Summing payments and refunds to one row per
-- payout first makes every join below one-to-one, so each amount counts once.

with payouts as (
    select * from {{ ref('stg_payouts') }}
),

payments_per_payout as (
    select
        payout_id,
        count(*)            as payment_count,
        sum(gross_amount)   as gross_amount,
        sum(fee_amount)     as fee_amount
    from {{ ref('stg_payments') }}
    where payment_status = 'succeeded'
      and payout_id is not null
    group by payout_id
),

refunds_per_payout as (
    select
        payout_id,
        count(*)            as refund_count,
        sum(refund_amount)  as refund_amount
    from {{ ref('stg_refunds') }}
    where payout_id is not null
    group by payout_id
),

joined as (
    select
        po.payout_id,
        po.clinic_id,
        po.payout_date,
        coalesce(pm.payment_count, 0)   as payment_count,
        coalesce(rf.refund_count, 0)    as refund_count,
        coalesce(pm.gross_amount, 0)    as gross_amount,
        coalesce(pm.fee_amount, 0)      as fee_amount,
        coalesce(rf.refund_amount, 0)   as refund_amount,
        po.payout_amount                as actual_amount
    from payouts po
    left join payments_per_payout pm on pm.payout_id = po.payout_id
    left join refunds_per_payout  rf on rf.payout_id = po.payout_id
),

expected as (
    select
        *,
        gross_amount - fee_amount - refund_amount as expected_amount
    from joined
)

select
    payout_id,
    clinic_id,
    payout_date,
    payment_count,
    refund_count,
    gross_amount,
    fee_amount,
    refund_amount,
    expected_amount,
    actual_amount,
    actual_amount - expected_amount   as difference,
    actual_amount = expected_amount   as is_reconciled   -- exact: every amount is a decimal
from expected
