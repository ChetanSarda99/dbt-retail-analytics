"""Generate the synthetic seeds for the payments reconciliation module.

Writes four CSVs to seeds/payments/: clinics, payments, refunds, payouts.

Money is handled as integer cents and written with two decimals, so no amount
ever passes through a float. The random seed is fixed, so every run writes the
same files byte for byte.

The data is generated clean first (every payout equals its payments minus fees
minus refunds), checked, and then three known problems are planted. They are
printed at the end. The test
tests/payments/assert_unreconciled_payouts_are_the_planted_ones.sql and the
README list the same payouts, so change them too if you change the seed.

Usage: python3 scripts/generate_payments_seeds.py   (standard library only)
"""

import csv
import random
from datetime import date, datetime, timedelta
from pathlib import Path

RANDOM_SEED = 20250303
OUT_DIR = Path(__file__).resolve().parent.parent / "seeds" / "payments"

START = date(2025, 3, 3)  # a Monday; the window is 6 weeks of Mon-Fri, no holidays
WEEKS = 6
N_CLINICS = 12
N_PAYMENTS = 600
FAILED_SHARE = 0.04
FEE_PERCENT_BPS = 270  # fee = 2.70% of the amount (rounded half up to the cent) ...
FEE_FIXED_CENTS = 25  # ... plus 0.25
N_DOUBLE_REFUNDED = 6  # payments that get two partial refunds
N_SINGLE_REFUNDED = 28  # payments that get one refund (full or partial)
SPECIALTIES = ["physiotherapy", "chiropractic", "massage", "counselling"]

# Clinics that carry planted problems 1 and 3; problem 2 picks a third clinic.
CLINIC_PAYOUT_TOO_HIGH = "CL03"
CLINIC_MISSING_PAYMENT = "CL09"


def money(cents):
    sign = "-" if cents < 0 else ""
    cents = abs(cents)
    return f"{sign}{cents // 100}.{cents % 100:02d}"


def fee_for(amount_cents):
    return (amount_cents * FEE_PERCENT_BPS + 5000) // 10000 + FEE_FIXED_CENTS


def at(day, minute_of_day):
    return datetime(day.year, day.month, day.day) + timedelta(minutes=minute_of_day)


def main():
    rng = random.Random(RANDOM_SEED)
    days = [START + timedelta(d) for d in range(WEEKS * 7) if (START + timedelta(d)).weekday() < 5]

    # Clinics. Each pays out every second business day; odd and even clinics alternate.
    clinics = []
    for k in range(N_CLINICS):
        cid = f"CL{k + 1:02d}"
        clinics.append({
            "clinic_id": cid,
            "clinic_name": f"Clinic {k + 1:02d}",
            "specialty": SPECIALTIES[k % len(SPECIALTIES)],
            "weight": rng.uniform(0.5, 1.5),
            "payout_day_idx": list(range(1 + k % 2, len(days), 2)),
        })
    by_clinic = {c["clinic_id"]: c for c in clinics}

    # Payments.
    payments = []
    for _ in range(N_PAYMENTS):
        clinic = rng.choices(clinics, weights=[c["weight"] for c in clinics])[0]
        day_idx = rng.randrange(len(days))
        amount = rng.randint(4000, 26000)
        failed = rng.random() < FAILED_SHARE
        payments.append({
            "clinic_id": clinic["clinic_id"],
            "day_idx": day_idx,
            "paid_at": at(days[day_idx], rng.randrange(8 * 60, 18 * 60)),
            "amount": amount,
            "fee": 0 if failed else fee_for(amount),
            "status": "failed" if failed else "succeeded",
            "payout_id": None,
        })
    payments.sort(key=lambda p: (p["paid_at"], p["clinic_id"]))
    for i, p in enumerate(payments, start=1):
        p["payment_id"] = f"PM{i:04d}"

    # Refunds. Every refund is dated before its clinic's last payout, so every
    # refund lands in a payout. Payments that are still pending get no refunds.
    def last_payout_idx(clinic_id):
        return by_clinic[clinic_id]["payout_day_idx"][-1]

    eligible = [
        p for p in payments
        if p["status"] == "succeeded" and p["day_idx"] <= last_payout_idx(p["clinic_id"]) - 3
    ]
    chosen = rng.sample(eligible, N_DOUBLE_REFUNDED + N_SINGLE_REFUNDED)
    refunds = []

    def add_refund(payment, after_idx, after_time, amount):
        idx = min(after_idx + rng.randint(0, 5), last_payout_idx(payment["clinic_id"]) - 1)
        if idx == after_idx:
            when = after_time + timedelta(minutes=rng.randint(10, 120))
        else:
            when = at(days[idx], rng.randrange(8 * 60, 18 * 60))
        refunds.append({
            "payment_id": payment["payment_id"],
            "clinic_id": payment["clinic_id"],
            "day_idx": idx,
            "refunded_at": when,
            "amount": amount,
            "payout_id": None,
            "is_one_of_two": False,
        })
        return refunds[-1]

    for p in chosen[:N_DOUBLE_REFUNDED]:
        first = p["amount"] * rng.randint(20, 40) // 100
        second = p["amount"] * rng.randint(10, 30) // 100
        r1 = add_refund(p, p["day_idx"], p["paid_at"], first)
        r2 = add_refund(p, r1["day_idx"], r1["refunded_at"], second)
        r1["is_one_of_two"] = r2["is_one_of_two"] = True
    for p in chosen[N_DOUBLE_REFUNDED:]:
        full = rng.random() < 0.5
        amount = p["amount"] if full else p["amount"] * rng.randint(20, 80) // 100
        add_refund(p, p["day_idx"], p["paid_at"], amount)

    refunds.sort(key=lambda r: (r["refunded_at"], r["payment_id"]))
    for i, r in enumerate(refunds, start=1):
        r["refund_id"] = f"RF{i:03d}"

    # Payouts. A payout on day D settles everything from before D that is not
    # settled yet. If that nets to zero or less, nothing is paid and it carries over.
    payouts = []
    for c in clinics:
        cid = c["clinic_id"]
        for idx in c["payout_day_idx"]:
            batch_p = [p for p in payments if p["clinic_id"] == cid and p["status"] == "succeeded"
                       and p["payout_id"] is None and p["day_idx"] < idx]
            batch_r = [r for r in refunds if r["clinic_id"] == cid
                       and r["payout_id"] is None and r["day_idx"] < idx]
            net = sum(p["amount"] - p["fee"] for p in batch_p) - sum(r["amount"] for r in batch_r)
            if net <= 0:
                continue
            payout = {"clinic_id": cid, "day_idx": idx, "amount": net, "payments": batch_p, "refunds": batch_r}
            payouts.append(payout)
            for item in batch_p + batch_r:
                item["payout_id"] = payout
    payouts.sort(key=lambda po: (po["day_idx"], po["clinic_id"]))
    for i, po in enumerate(payouts, start=1):
        po["payout_id"] = f"PO{i:03d}"

    assert all(r["payout_id"] is not None for r in refunds), "a refund was left unsettled"
    for po in payouts:  # clean data must reconcile before anything is planted
        expected = sum(p["amount"] - p["fee"] for p in po["payments"]) - sum(r["amount"] for r in po["refunds"])
        assert po["amount"] == expected > 0

    clinic_payouts = {cid: [po for po in payouts if po["clinic_id"] == cid] for cid in by_clinic}
    planted = []

    # Problem 1: one payout is 2.00 too high.
    po = rng.choice([x for x in clinic_payouts[CLINIC_PAYOUT_TOO_HIGH][:-1] if not x["refunds"]])
    po["amount"] += 200
    planted.append((po["payout_id"], 200, "payout amount is 2.00 too high"))

    # Problem 2: a refund is recorded against the wrong payout. It was deducted
    # from payout X, but the refund row points at the same clinic's next payout Y.
    candidates = [
        r for r in refunds
        if not r["is_one_of_two"]
        and r["clinic_id"] not in (CLINIC_PAYOUT_TOO_HIGH, CLINIC_MISSING_PAYMENT)
        and r["payout_id"] is not clinic_payouts[r["clinic_id"]][-1]
    ]
    r = rng.choice(candidates)
    x = r["payout_id"]
    y = clinic_payouts[r["clinic_id"]][clinic_payouts[r["clinic_id"]].index(x) + 1]
    r["payout_id"] = y
    planted.append((x["payout_id"], -r["amount"], f"{r['refund_id']} was deducted here but is recorded against {y['payout_id']}"))
    planted.append((y["payout_id"], r["amount"], f"{r['refund_id']} is recorded here but was deducted from {x['payout_id']}"))

    # Problem 3: a payment is missing from its payout. The payment row says it
    # was paid out in payout Z, but Z's amount was calculated without it.
    refunded_ids = {rf["payment_id"] for rf in refunds}
    po = rng.choice([z for z in clinic_payouts[CLINIC_MISSING_PAYMENT] if len(z["payments"]) >= 2 and not z["refunds"]])
    p = rng.choice([q for q in po["payments"] if q["payment_id"] not in refunded_ids])
    po["amount"] -= p["amount"] - p["fee"]
    planted.append((po["payout_id"], -(p["amount"] - p["fee"]), f"{p['payment_id']} is recorded in this payout but left out of its amount"))

    assert len({pid for pid, _, _ in planted}) == 4, "planted problems must touch four different payouts"

    # Write the seeds.
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    def write(name, header, rows):
        with open(OUT_DIR / f"{name}.csv", "w", newline="") as f:
            w = csv.writer(f, lineterminator="\n")
            w.writerow(header)
            w.writerows(rows)

    write("clinics", ["clinic_id", "clinic_name", "specialty"],
          [[c["clinic_id"], c["clinic_name"], c["specialty"]] for c in clinics])
    write("payments", ["payment_id", "clinic_id", "paid_at", "amount", "fee", "status", "payout_id"],
          [[p["payment_id"], p["clinic_id"], p["paid_at"].isoformat(sep=" "), money(p["amount"]), money(p["fee"]),
            p["status"], p["payout_id"]["payout_id"] if p["payout_id"] else ""] for p in payments])
    write("refunds", ["refund_id", "payment_id", "refunded_at", "amount", "payout_id"],
          [[r["refund_id"], r["payment_id"], r["refunded_at"].isoformat(sep=" "), money(r["amount"]),
            r["payout_id"]["payout_id"]] for r in refunds])
    write("payouts", ["payout_id", "clinic_id", "paid_out_at", "amount"],
          [[po["payout_id"], po["clinic_id"], days[po["day_idx"]].isoformat(), money(po["amount"])] for po in payouts])

    pending = [p for p in payments if p["status"] == "succeeded" and p["payout_id"] is None]
    print(f"clinics {len(clinics)}, payments {len(payments)} "
          f"({sum(p['status'] == 'failed' for p in payments)} failed, {len(pending)} pending), "
          f"refunds {len(refunds)} ({N_DOUBLE_REFUNDED} payments refunded twice), payouts {len(payouts)}")
    print("Planted problems (payout_id, difference = actual - expected):")
    for pid, cents, why in sorted(planted):
        print(f"  {pid}  {money(cents):>8}  {why}")


if __name__ == "__main__":
    main()
