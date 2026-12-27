"""Run with python -m unittest discover -s tests -p 'test_invariants.py'."""
import unittest
from pathlib import Path
import pandas as pd
import numpy as np

ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/"outputs"
DASH=ROOT/"dashboard/data"

class Invariants(unittest.TestCase):
    def test_cleaning_reconciliation(self):
        recon=pd.read_csv(OUT/"row_count_reconciliation.csv")
        self.assertEqual(recon.remaining_rows.iloc[0],340249)
        self.assertEqual(recon.remaining_rows.iloc[-1],316981)
        self.assertEqual(recon.rows_removed.sum(),340249-316981)
        self.assertTrue(pd.read_csv(OUT/"reconciliation.csv").status.eq("PASS").all())
    def test_fixed_costs_and_orders(self):
        n=pd.read_parquet(DASH/"store_nights.parquet")
        self.assertEqual(len(n),896)
        self.assertEqual(n.fixed_store_cost.sum(),2060800)
        self.assertEqual(n.night_orders.sum(),29343)
        self.assertFalse(n.duplicated(["store_id","operating_date"]).any())
        self.assertAlmostEqual(n.final_contribution.sum(),-631513.4296,places=3)
    def test_experiment(self):
        u=pd.read_parquet(DASH/"experiment_users.parquet")
        self.assertEqual(len(u),42000)
        self.assertTrue(u.customer_id.is_unique)
        self.assertEqual(u.night_orders.sum(),29343)
        self.assertGreater(u.night_orders.eq(0).sum(),0)
        exp=pd.read_csv(OUT/"experiment_results.csv")
        metric=exp[exp.metric.eq("Night orders / assigned user")].iloc[0]
        self.assertAlmostEqual(metric.lift_pct,14.854998,places=4)
        self.assertLess(metric.p_value,.05)
    def test_answers_and_forecast(self):
        a=pd.read_csv(OUT/"answer_table.csv")
        self.assertEqual(set(a.question),set(range(1,13)))
        f=pd.read_csv(OUT/"night_demand_forecast.csv")
        self.assertEqual(len(f),112)
        self.assertEqual(f.date.nunique(),28)
        self.assertTrue((f.low_orders<=f.base_orders).all())
        self.assertTrue((f.base_orders<=f.high_orders).all())
        self.assertTrue(np.allclose(f.base_contribution,f.base_orders*f.variable_contribution_per_order-f.daily_fixed_cost))
    def test_report_exists(self):
        for name in ["CFO_memo.pdf","Zippto_Night_Owl_Report.pdf","answer_table.md"]:
            self.assertTrue((ROOT/"reports"/name).stat().st_size>500)
if __name__=="__main__": unittest.main()
