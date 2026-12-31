# dbt Retail Analytics

A small, self-contained dbt + DuckDB project that models a synthetic retail dataset into a clean analytical layer. Clone it, run two commands, and watch a full seeds → staging → marts DAG build and test itself on your laptop.

## Why I built this

I kept seeing dbt on every modern data-team job description - "dbt experience required", "dbt preferred", "dbt Cloud bonus". I had read the docs, I understood the concepts, but I didn't have a public artifact I could point to. "I've read about dbt" is not the same as "here is a dbt project I wrote, tested, and documented."

So I built this. The goal wasn't to impress anyone with scale - there are 100 customers, 100 products, 150 orders in the seeds. The goal was to stand up a dbt project that demonstrates the real craft: sources and refs, materialization decisions, a clean staging/marts split, generic tests that actually catch bugs, singular tests that defend business invariants, and a DAG that rebuilds cleanly from a blank database.

I also wanted the whole thing to run **locally with zero cloud setup**. Snowflake / BigQuery / Databricks are the grown-up warehouses, but you can't hand a reviewer a link that spins up infrastructure. DuckDB + dbt-duckdb is the stupid-simple local stack: `pip install`, one file (`dev.duckdb`), done. I'm using it as my default dbt scratchpad now.

## Why dbt - the short version

dbt's actual innovation isn't "SQL transformations as code". It's making your analytical SQL behave like a software project: version-controlled, tested, materialized deliberately, documented automatically, built via a dependency graph. The SQL you already know, plus a build system that enforces discipline.

Before dbt, the pattern was: analyst writes a big SQL view, pastes it into a BI tool, six months later nobody knows how `revenue_clean` actually gets computed. After dbt: every transformation is a file in git, every file has tests, every downstream model declares its dependencies, and `dbt docs` gives you a searchable lineage graph for free.

## Architecture

Three seed CSVs land raw, get lightly cleaned in the staging layer (views), then get joined and aggregated into four marts (tables). Tests run against the marts. That's the whole show.

```mermaid
flowchart LR
    subgraph Seeds
      A1[customers.csv]
      A2[products.csv]
      A3[orders.csv]
    end
    subgraph Staging["Staging (views)"]
      B1[stg_customers]
      B2[stg_products]
      B3[stg_orders]
    end
    subgraph Marts["Marts (tables)"]
      C1[fct_orders]
      C2[customer_lifetime_value]
      C3[monthly_revenue]
      C4[top_products]
    end
    A1 --> B1 --> C1
    A2 --> B2 --> C1
    A3 --> B3 --> C1
    C1 --> C2
    C1 --> C3
    C1 --> C4
```

**DuckDB as the warehouse.** DuckDB is an embedded OLAP engine - think SQLite for analytics. One file, no server, columnar storage, runs this whole DAG in under a second. I picked it because it's free, fast, and zero-setup. For a project that someone should be able to clone and run in 30 seconds, nothing else comes close.

## Staging layer - what it does, what it doesn't

The staging layer's job is small and boring: rename, cast, trim, lowercase. **No joins, no business logic, no aggregations.** One view per source table. If the source table changes, I fix it here and every downstream model benefits.

`stg_customers` is representative:

```sql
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
```

Nothing clever here - and that's the point. Staging is materialized as a view because it's cheap to compute and I'd rather see the cleaned result on every query than cache a stale one. `stg_orders` is a similar cast-and-clean pass; `stg_products` additionally computes `unit_margin = unit_price - unit_cost` and normalizes a messy `is_active` string column into a real boolean. That's the one place I bent the "no logic in staging" rule, because unit margin is a pure function of the row and belongs here.

## Marts - the business layer

Four marts, each with an explicit grain and an explicit consumer.

**`fct_orders`** - grain is **one row per order line**. Joins customer and product dimensions onto `stg_orders`, then computes `gross_revenue`, `cost_of_goods`, and `gross_margin`. Materialized as a table because every downstream mart hits it and I'd rather pay the write cost once than recompute the join on every mart build.

**`customer_lifetime_value`** - historical sum of revenue and margin per customer, plus order counts, average order value, and first/last order date. I chose **historical sum**, not a predicted LTV, because this is a deterministic project and a Bayesian LTV model (BG/NBD + Gamma-Gamma, etc.) belongs in a different project. The filter `where order_status = 'completed'` is the load-bearing decision - pending and cancelled orders shouldn't count toward LTV.

**`monthly_revenue`** - `date_trunc('month', order_date)` grouped by channel. Feeds a time-series chart. Simple, but `date_trunc` is worth noting: it keeps the grain at one row per (month, channel) regardless of how many orders land on a given day, which is exactly what a time-series visual wants.

**`top_products`** - products ranked by gross revenue with a `rank()` window function. I used `rank()` (not `dense_rank` or `row_number`) because ties should share a rank, and there's no reason to arbitrarily break ties on a revenue leaderboard.

## Retail tests - why there are 29 of them

**27 generic tests** in `models/schema.yml`: `not_null` and `unique` on all primary keys, `relationships` on every foreign key (so `fct_orders.customer_id` must exist in `stg_customers.customer_id`), `accepted_values` on enumerated columns like `order_status`.

That's a lot of tests for a toy project. I put them there on purpose. Tests are the thing teams skip when they're in a hurry, and then six months later production breaks because a source column started emitting nulls. Putting 27 generic tests in a 150-row project is the habit-building exercise - they cost nothing to run and they're a hard guard against the entire class of "the source changed and nobody noticed" bugs.

**2 singular tests** in `tests/`:

`assert_gross_revenue_non_negative.sql` - completed orders should never have negative revenue. If this ever fires, somebody sign-flipped the price/quantity math:

```sql
-- Completed orders should never produce negative gross revenue.
select
    order_id,
    gross_revenue
from {{ ref('fct_orders') }}
where order_status = 'completed'
  and gross_revenue < 0
```

`assert_clv_matches_fct_orders.sql` - the sum of `lifetime_revenue` across all customers in the CLV mart must equal the sum of `gross_revenue` across completed orders in `fct_orders`. This is a reconciliation test. If aggregation breaks (GROUP BY drops a column, filter changes, someone accidentally aggregates twice), the two totals drift and the test catches it. In real life this kind of test is worth a hundred generic tests - it's the guard against silent correctness bugs.

## Payments reconciliation module

I added this module to answer one question about card payments: does every payout match the payments and refunds behind it? It has synthetic data for 12 clinics over six weeks, written by `scripts/generate_payments_seeds.py` with a fixed seed. Every amount is a two-place decimal, never a float.

```
patient pays a clinic by card      -> payments (amount, fee)
some payments are refunded         -> refunds (some have two)
every second business day          -> payouts (amount - fee - refunds, per clinic)
not paid out yet                   -> pending (normal, not an error)
```

`fct_payout_reconciliation` has one row per payout: expected, actual and difference. `fct_daily_clinic_revenue` has gross, fees, refunds, net and pending per clinic per day with a successful payment or a refund. Both sum payments and refunds before joining, or a payment with two refunds gets counted twice.

I planted three problems: payout PO079 is 2.00 too high; refund RF013 is recorded against PO072 but was taken from PO060; payment PM0124 is recorded in PO036 but left out of its amount. The refund breaks two payouts. One test says the unreconciled payouts must be exactly those four, with those differences, so it fails if the model misses one or flags a clean payout. Another checks that gross minus fees minus refunds equals expected payouts plus pending, to the cent; actual payouts miss by exactly the flagged differences. Two unit tests check that a payment with two refunds is counted once.

Run it with `dbt seed && dbt build`. Limits: synthetic data, one currency, no chargebacks or partial captures.

## dbt concepts demonstrated

| Concept | Where | What I learned |
|---|---|---|
| `seeds` (CSV → tables) | `seeds/customers.csv`, `products.csv`, `orders.csv` | Great for small reference data; never for production transactional data |
| `ref()` and the DAG | Every downstream model | dbt's real power is the dependency graph - `dbt run` knows what to build and in what order |
| Staging layer (views) | `models/staging/stg_*.sql` | Cheap to rebuild, always current; right default for thin transformations |
| Marts layer (tables) | `models/marts/*.sql` | Materialize as tables when downstream BI hits them repeatedly |
| Generic tests | `models/schema.yml` | `not_null` + `unique` + `relationships` on keys is the minimum viable contract |
| Singular tests | `tests/*.sql` | This is where business invariants live - non-negative revenue, cross-mart reconciliation |
| Materialization config | `dbt_project.yml` | Start with view, promote to table when slow. Reversible in one line. |
| Docs | `dbt docs generate && dbt docs serve` | The auto-generated lineage graph sells dbt to non-engineers better than any slide deck |

## Run it

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install dbt-duckdb
export DBT_PROFILES_DIR=$(pwd)
dbt deps        # no-op (no packages yet, kept for habit)
dbt seed        # load CSVs into DuckDB
dbt build       # run + test all models in dependency order
dbt docs generate && dbt docs serve   # browse the lineage
```

Requires Python 3.10+ (I built this on 3.12). Everything lands in `dev.duckdb` at the repo root. Inspect it:

```bash
duckdb dev.duckdb "select * from main.customer_lifetime_value limit 10"
```

`dbt build` runs seeds → models → tests in dependency order. On a successful run you'll see 7 seeds loaded, 7 staging views built, 6 marts built, 64 generic tests, 6 singular tests and 2 unit tests pass (`PASS=92`). The payments module accounts for 4 seeds, 4 views, 2 marts and 43 of the tests.

## Project layout

```
dbt_project.yml          Project config + materialization defaults
profiles.yml             DuckDB connection (points at ./dev.duckdb)
seeds/                   Synthetic CSVs (payments/ holds the payments module)
models/staging/          stg_customers, stg_products, stg_orders (views); payments/ has 4 more
models/marts/            fct_orders + 3 analytical marts (tables); payments/ has 2 more
models/schema.yml        Column tests + descriptions
models/schema_payments.yml  Payments tests, metric definitions, unit tests
tests/                   2 singular SQL tests; payments/ has 4 more
scripts/                 generate_payments_seeds.py (rebuilds the payments seeds)
```

## What I learned

- **dbt's power is less about SQL and more about the dependency graph.** It's a build system for data. Once you internalize that, every design question ("should this be a macro? a model? a test?") has an obvious answer driven by the DAG.
- **Tests are the thing teams skip and then regret.** I put 29 retail tests in a toy project on purpose. The habit is worth more than the coverage.
- **DuckDB + dbt is a stupid-simple local dev setup for learning.** No cloud, no JVM, no container, no auth, no cost. It's my new default dbt scratchpad.
- **Materialization decisions are cheap to reverse.** Start with `view`, promote to `table` when it's slow. Don't over-engineer the materialization strategy before you have a performance problem.
- **The staging / marts split isn't religion, it's engineering.** Staging normalizes the source; marts encode business intent. Keep them separate and refactors stay local - a source column rename touches one staging file, not forty dashboards.

## What's next

- Add `exposures` to declare which BI dashboards and downstream tools depend on the gold tables.
- Swap DuckDB for Snowflake or BigQuery in a second profile target - prove portability.
- Set up dbt Cloud scheduling so the DAG rebuilds on a schedule (or move it to GitHub Actions for a free version).
- Add source freshness checks so stale source data fails the build before bad analytics leak out.

## Author

Chetan Sarda - [github.com/ChetanSarda99](https://github.com/ChetanSarda99)
