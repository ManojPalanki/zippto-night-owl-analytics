"""Optional SQL Server loader. Run schema script first; no passwords stored."""
from pathlib import Path
import os
import json
import pandas as pd

ROOT=Path(__file__).resolve().parents[1]
RAW=ROOT/"data/raw"
P=ROOT/"data/processed"
OUT=ROOT/"outputs"

def main():
    import pyodbc
    cs=os.environ.get("ZIPPTO_SQL_CONNECTION")
    if not cs:
        raise SystemExit("Set ZIPPTO_SQL_CONNECTION to your SQL Server ODBC connection string first.")
    con=pyodbc.connect(cs,autocommit=False)
    cur=con.cursor()
    # Do not overwrite an existing database.
    names=["dim_customer","dim_store","dim_rider","dim_experiment","dim_date","dim_rider_cost","cost_assumptions","fact_orders","data_quality_audit"]
    for table in names:
        if cur.execute(f"SELECT COUNT_BIG(*) FROM dbo.{table}").fetchval():
            con.close()
            raise SystemExit(f"{table} is not empty; use a fresh database instead of overwriting data.")
    def insert(table,df):
        columns=",".join(f"[{c}]" for c in df.columns)
        placeholders=",".join("?" for _ in df.columns)
        cmd=f"INSERT INTO dbo.{table} ({columns}) VALUES ({placeholders})"
        # Small batches reduce memory pressure on constrained laptops.
        cur.fast_executemany=True
        for start in range(0,len(df),2000):
            part=df.iloc[start:start+2000]
            values=[tuple(None if pd.isna(x) else x.item() if hasattr(x,"item") else x for x in row) for row in part.itertuples(index=False,name=None)]
            cur.executemany(cmd,values)
        print(table,len(df))
    try:
        for table,file in [("dim_customer","customers.csv"),("dim_store","stores.csv"),("dim_rider","riders.csv"),("dim_experiment","experiment_assignment.csv"),("dim_rider_cost","cost_rider_by_hour.csv")]:
            insert(table,pd.read_csv(RAW/file))
        dates=pd.DataFrame({"order_date":pd.date_range("2026-08-03","2026-11-22")})
        dates["week_number"]=((dates.order_date-pd.Timestamp("2026-08-03")).dt.days//7+1)
        dates["week_start"]=(dates.order_date-pd.to_timedelta(dates.order_date.dt.dayofweek,unit="D")).dt.strftime("%Y-%m-%d")
        dates["order_date"]=dates.order_date.dt.strftime("%Y-%m-%d")
        insert("dim_date",dates)
        cost=json.loads((RAW/"cost_sheet.json").read_text()); cost.pop("notes",None); cost["config_id"]=1
        insert("cost_assumptions",pd.DataFrame([cost]))
        cols=["order_id","customer_id","store_id","rider_id","city","created_at_ist","order_date","hour","hour_band","week_number","is_post_launch","gmv","discount","delivery_fee","refund_amount","net_gmv","promo_code","promised_minutes","delivered_minutes","on_time"]
        data=pd.read_csv(P/"cleaned_delivered_orders.csv",usecols=cols)
        insert("fact_orders",data[cols]);insert("data_quality_audit",pd.read_csv(OUT/"data_quality_audit.csv"))
        con.commit()
    except Exception:
        con.rollback()
        raise
    finally:
        con.close()

if __name__=="__main__": main()
