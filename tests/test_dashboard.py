"""Exercise all five views plus city, time-band, week and experiment filters."""
from pathlib import Path
import unittest
import pandas as pd
from streamlit.testing.v1 import AppTest

ROOT=Path(__file__).resolve().parents[1]

class Dashboard(unittest.TestCase):
    def test_pages_and_filters(self):
        app=AppTest.from_file(str(ROOT/"dashboard/app.py"),default_timeout=60).run()
        self.assertFalse(app.exception)
        self.assertEqual(app.metric[0].value,"173,726")
        # Test narrowed scope against the canonical order data.
        app.sidebar.multiselect[0].set_value(["Bengaluru"]).run()
        app.sidebar.multiselect[1].set_value(["Night"]).run()
        app.sidebar.multiselect[2].set_value(["control"]).run()
        app.sidebar.slider[0].set_value((9,10)).run()
        self.assertFalse(app.exception)
        orders=pd.read_parquet(ROOT/"dashboard/data/orders.parquet", columns=["city","hour_band","experiment_group","week_number"])
        n=len(orders[orders.city.eq("Bengaluru")&orders.hour_band.eq("Night")&orders.experiment_group.eq("control")&orders.week_number.between(9,10)])
        self.assertEqual(app.metric[0].value,f"{n:,}")
        for page in ["Profitability & Unit Economics","A/B Experiment","Customer Behavior","Demand Forecast"]:
            app.sidebar.radio[0].set_value(page).run()
            self.assertFalse(app.exception,f"{page}: {[x.message for x in app.exception]}")
if __name__=="__main__": unittest.main()
