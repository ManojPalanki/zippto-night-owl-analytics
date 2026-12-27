# Recover and reproduce the validated cleaning workflow.
from pathlib import Path

def display(value):
    print(value.to_string() if hasattr(value, 'to_string') else value)

import pandas as pd
import numpy as np
from pathlib import Path

pd.set_option("display.max_columns", None)

ROOT = Path(__file__).resolve().parents[1]

RAW = ROOT / "data" / "raw"
PROCESSED = ROOT / "data" / "processed"
OUTPUT = ROOT / "outputs"

PROCESSED.mkdir(parents=True, exist_ok=True)
OUTPUT.mkdir(parents=True, exist_ok=True)

raw_orders = pd.read_csv(RAW / "orders.csv")

customers = pd.read_csv(RAW / "customers.csv")
stores = pd.read_csv(RAW / "stores.csv")
riders = pd.read_csv(RAW / "riders.csv")
experiment = pd.read_csv(RAW / "experiment_assignment.csv")

orders = raw_orders.copy()

print("Raw orders:", len(raw_orders))

city_mapping = {
    "bengaluru": "Bengaluru",
    "bangalore": "Bengaluru",
    "blr": "Bengaluru",
    "mumbai": "Mumbai",
    "bombay": "Mumbai",
    "hyderabad": "Hyderabad",
    "hyd": "Hyderabad",
    "gurugram": "Gurugram",
    "gurgaon": "Gurugram"
}

original_city = orders["city"].copy()

orders["city"] = (
    orders["city"]
    .str.strip()
    .str.lower()
    .map(city_mapping)
)

assert orders["city"].notna().all(), "Unknown city found"

city_rows_fixed = (
    original_city != orders["city"]
).sum()

print("City values corrected:", city_rows_fixed)
print("Standardized cities:", orders["city"].nunique())

display(orders["city"].value_counts())

utc_mask = orders["source_system"].eq("legacy_pos")
ist_mask = orders["source_system"].eq("app")

assert (utc_mask | ist_mask).all()
assert orders["created_at"].str.endswith("Z").eq(utc_mask).all()

utc_rows = int(utc_mask.sum())

orders["created_at_ist"] = pd.NaT

orders.loc[utc_mask, "created_at_ist"] = (
    pd.to_datetime(
        orders.loc[utc_mask, "created_at"],
        format="%Y-%m-%dT%H:%M:%SZ",
        utc=True
    )
    .dt.tz_convert("Asia/Kolkata")
    .dt.tz_localize(None)
)

orders.loc[ist_mask, "created_at_ist"] = (
    pd.to_datetime(
        orders.loc[ist_mask, "created_at"],
        format="%Y-%m-%d %H:%M:%S"
    )
)

assert orders["created_at_ist"].notna().all()

print("UTC rows converted:", utc_rows)

display(
    orders[
        ["created_at", "source_system", "created_at_ist"]
    ].head(10)
)

raw_exact_duplicates = int(
    raw_orders.duplicated().sum()
)

before_dedup = len(orders)

# Remove source-specific fields from comparison.
normalized = orders.drop(
    columns=["created_at", "source_system"]
)

# Duplicate transactions should become identical
# after city and timestamp normalization.
deduplicated = normalized.drop_duplicates().copy()

# Stop if the same order ID still contains
# conflicting transaction information.
conflicts = deduplicated[
    deduplicated.duplicated(
        subset=["order_id"],
        keep=False
    )
]

assert conflicts.empty, "Conflicting order IDs require investigation"

orders = deduplicated

duplicates_removed = before_dedup - len(orders)

print("Raw exact duplicates:", raw_exact_duplicates)

print(
    "Additional disguised duplicates:",
    duplicates_removed - raw_exact_duplicates
)

print("Total duplicates removed:", duplicates_removed)
print("Remaining rows:", len(orders))

assert orders["is_test"].isin([True, False]).all()

before_test_removal = len(orders)

test_records = orders[
    orders["is_test"].eq(True)
].copy()

orders = orders[
    orders["is_test"].eq(False)
].copy()

test_rows_removed = before_test_removal - len(orders)

print("Test records removed:", test_rows_removed)
print("Remaining records:", len(orders))

display(orders["status"].value_counts())

delivered = orders[
    orders["status"].eq("DELIVERED")
].copy()

cancelled = orders[
    orders["status"].eq("CANCELLED")
].copy()

refunds = orders[
    orders["status"].eq("REFUNDED")
].copy()

assert len(orders) == (
    len(delivered) + len(cancelled) + len(refunds)
)

print("Delivered:", len(delivered))
print("Cancelled:", len(cancelled))
print("Refunds:", len(refunds))

assert refunds["order_id"].str.endswith("-R").all()
assert refunds["gmv"].lt(0).all()

refunds["parent_order_id"] = (
    refunds["order_id"]
    .str.replace(r"-R$", "", regex=True)
)

refunds["refund_amount"] = -refunds["gmv"]

display(
    refunds[
        ["order_id", "parent_order_id", "gmv", "refund_amount"]
    ].head()
)

refund_check = refunds.merge(
    delivered[
        ["order_id", "customer_id", "store_id", "gmv"]
    ],
    left_on="parent_order_id",
    right_on="order_id",
    how="left",
    suffixes=("_refund", "_original"),
    indicator=True,
    validate="many_to_one"
)

unmatched_refunds = (
    refund_check["_merge"] != "both"
).sum()

assert unmatched_refunds == 0

assert (
    refund_check["customer_id_refund"] ==
    refund_check["customer_id_original"]
).all()

assert (
    refund_check["store_id_refund"] ==
    refund_check["store_id_original"]
).all()

print("Unmatched refund records:", unmatched_refunds)

refund_summary = (
    refunds.groupby("parent_order_id", as_index=False)
    ["refund_amount"]
    .sum()
)

refund_summary = refund_summary.rename(
    columns={"parent_order_id": "order_id"}
)

delivered = delivered.merge(
    refund_summary,
    on="order_id",
    how="left",
    validate="one_to_one"
)

delivered["refund_amount"] = (
    delivered["refund_amount"].fillna(0).round(2)
)

delivered["net_gmv"] = (
    delivered["gmv"] - delivered["refund_amount"]
).round(2)

assert delivered["net_gmv"].ge(0).all()

print("Total linked refund amount:",
      delivered["refund_amount"].sum().round(2))

display(
    delivered[
        ["order_id", "gmv", "refund_amount", "net_gmv"]
    ].head(10)
)

display(delivered.isna().sum())

delivered["has_promo"] = (
    delivered["promo_code"].notna()
)

assert delivered["delivered_minutes"].notna().all()

assert delivered["promised_minutes"].notna().all()

delivered["order_date"] = (
    delivered["created_at_ist"].dt.normalize()
)

delivered["hour"] = (
    delivered["created_at_ist"].dt.hour
)

delivered["day_name"] = (
    delivered["created_at_ist"].dt.day_name()
)

delivered["week_start"] = (
    delivered["order_date"] -
    pd.to_timedelta(
        delivered["order_date"].dt.dayofweek,
        unit="D"
    )
)

DATA_START = pd.Timestamp("2026-08-03")

delivered["week_number"] = (
    (delivered["order_date"] - DATA_START)
    .dt.days // 7 + 1
)

delivered["hour_band"] = np.where(
    delivered["hour"].between(0, 3),
    "Night",
    "Day"
)

LAUNCH_DATE = pd.Timestamp("2026-09-28 00:00:00")

delivered["is_post_launch"] = (
    delivered["created_at_ist"] >= LAUNCH_DATE
)

delivered["launch_period"] = np.where(
    delivered["is_post_launch"],
    "Post Launch",
    "Pre Launch"
)

delivered["on_time"] = (
    delivered["delivered_minutes"] <=
    delivered["promised_minutes"]
)

delivered["is_refunded"] = (
    delivered["refund_amount"] > 0
)

assert delivered["order_id"].is_unique
assert delivered["order_id"].notna().all()

assert delivered["customer_id"].isin(
    customers["customer_id"]
).all()

assert delivered["store_id"].isin(
    stores["store_id"]
).all()

assert delivered["rider_id"].isin(
    riders["rider_id"]
).all()

assert delivered["customer_id"].isin(
    experiment["customer_id"]
).all()

assert delivered["status"].eq("DELIVERED").all()
assert delivered["is_test"].eq(False).all()
assert delivered["gmv"].gt(0).all()
assert delivered["discount"].ge(0).all()
assert delivered["delivery_fee"].ge(0).all()

assert (
    delivered["discount"] <= delivered["gmv"]
).all()

assert delivered["hour"].between(0, 23).all()
assert delivered["week_number"].between(1, 16).all()

assert delivered["delivered_minutes"].gt(0).all()
assert delivered["promised_minutes"].gt(0).all()

store_check = delivered.merge(
    stores,
    on="store_id",
    how="left",
    suffixes=("_order", "_store"),
    validate="many_to_one"
)

assert (
    store_check["city_order"] ==
    store_check["city_store"]
).all()

night_disabled = store_check[
    store_check["hour_band"].eq("Night") &
    store_check["night_enabled"].eq(False)
]

assert night_disabled.empty

print("All business validation checks passed.")

post_launch = delivered[
    delivered["is_post_launch"]
]

night_orders = post_launch[
    post_launch["hour_band"].eq("Night")
]

day_orders = post_launch[
    post_launch["hour_band"].eq("Day")
]

print("Total delivered orders:", len(delivered))
print("Post-launch orders:", len(post_launch))
print("Night orders:", len(night_orders))
print("Day orders:", len(day_orders))

audit = pd.DataFrame([
    {
        "issue": "Inconsistent city spellings",
        "rows_affected": int(city_rows_fixed),
        "fix": "Standardized to four canonical city names"
    },
    {
        "issue": "Mixed UTC and IST timestamps",
        "rows_affected": int(utc_rows),
        "fix": "Converted UTC records to IST"
    },
    {
        "issue": "Exact duplicates",
        "rows_affected": raw_exact_duplicates,
        "fix": "Removed duplicate transactions"
    },
    {
        "issue": "Disguised duplicates",
        "rows_affected": duplicates_removed - raw_exact_duplicates,
        "fix": "Normalized city and timestamps before deduplication"
    },
    {
        "issue": "Test records",
        "rows_affected": test_rows_removed,
        "fix": "Excluded unique test transactions"
    },
    {
        "issue": "Cancelled transactions",
        "rows_affected": len(cancelled),
        "fix": "Separated from delivered orders"
    },
    {
        "issue": "Negative refund records",
        "rows_affected": len(refunds),
        "fix": "Linked refund amount to parent order"
    },
    {
        "issue": "Missing promotion codes",
        "rows_affected": int(delivered["promo_code"].isna().sum()),
        "fix": "Preserved NULL and added promotion indicator"
    },
    {
        "issue": "Invalid customer references in raw data",
        "rows_affected": int(
            (~raw_orders["customer_id"].isin(
                customers["customer_id"]
            )).sum()
        ),
        "fix": "Resolved by excluding test transactions"
    }
])

display(audit)

reconciliation = pd.DataFrame({
    "stage": [
        "Raw records",
        "After city standardization",
        "After timestamp conversion",
        "After duplicate removal",
        "After test removal",
        "After excluding cancelled records",
        "After separating refund records",
        "Final delivered orders after refund linkage"
    ],
    "remaining_rows": [
        len(raw_orders),
        len(raw_orders),
        len(raw_orders),
        before_dedup - duplicates_removed,
        len(orders),
        len(orders) - len(cancelled),
        len(delivered),
        len(delivered)
    ]
})

reconciliation["rows_removed"] = (
    reconciliation["remaining_rows"]
    .shift(1)
    .sub(reconciliation["remaining_rows"])
    .fillna(0)
    .astype(int)
)

display(reconciliation)

delivered.to_csv(
    PROCESSED / "cleaned_delivered_orders.csv",
    index=False
)

refunds.to_csv(
    PROCESSED / "cleaned_refunds.csv",
    index=False
)

audit.to_csv(
    OUTPUT / "data_quality_audit.csv",
    index=False
)

reconciliation.to_csv(
    OUTPUT / "row_count_reconciliation.csv",
    index=False
)

print("All cleaned datasets and audit files exported.")
