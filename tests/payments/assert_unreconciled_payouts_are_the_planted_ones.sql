-- The three problems planted by scripts/generate_payments_seeds.py, written as
-- the payouts they break and the difference each should show (actual - expected).
-- The refund recorded against the wrong payout breaks two payouts, so four rows.
--
-- Any row returned fails the test: a planted problem the model missed, a planted
-- problem flagged with the wrong amount, or a clean payout the model flagged.
with planted (payout_id, expected_difference, problem) as (
    values
        ('PO036', cast(-196.14 as decimal(12,2)), 'PM0124 is recorded in this payout but left out of its amount'),
        ('PO060', cast(-159.08 as decimal(12,2)), 'RF013 was deducted here but is recorded against PO072'),
        ('PO072', cast( 159.08 as decimal(12,2)), 'RF013 is recorded here but was deducted from PO060'),
        ('PO079', cast(   2.00 as decimal(12,2)), 'payout amount is 2.00 too high')
),

flagged as (
    select payout_id, difference
    from {{ ref('fct_payout_reconciliation') }}
    where not is_reconciled
)

select
    coalesce(f.payout_id, p.payout_id)  as payout_id,
    p.expected_difference,
    f.difference                        as model_difference,
    p.problem
from flagged f
full outer join planted p on p.payout_id = f.payout_id
where p.payout_id is null                     -- flagged, but nothing was planted there
   or f.payout_id is null                     -- planted, but the model missed it
   or f.difference <> p.expected_difference   -- flagged with the wrong amount
