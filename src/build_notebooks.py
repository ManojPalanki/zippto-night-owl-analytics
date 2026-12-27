"""Create the reproducible analysis notebooks from the canonical functions."""
from pathlib import Path
import nbformat as nbf

ROOT=Path(__file__).resolve().parents[1]
N=ROOT/"notebooks"
init="""from pathlib import Path
import sys
import pandas as pd
import matplotlib.pyplot as plt
ROOT = Path.cwd()
if ROOT.name == 'notebooks':
    ROOT = ROOT.parent
sys.path.insert(0, str(ROOT / 'src'))
OUT = ROOT / 'outputs'
RAW = ROOT / 'data' / 'raw'
"""

def notebook(name,heading,markdown,code_cells):
    nb=nbf.v4.new_notebook()
    nb.metadata.kernelspec={"display_name":"Python 3","language":"python","name":"python3"}
    nb.metadata.language_info={"name":"python","version":"3"}
    nb.cells=[nbf.v4.new_markdown_cell("# "+heading+"\n\n"+markdown),nbf.v4.new_code_cell(init)]
    for note,script in code_cells:
        if note:nb.cells.append(nbf.v4.new_markdown_cell(note))
        nb.cells.append(nbf.v4.new_code_cell(script))
    nbf.write(nb,N/name)

notebook("01_data_profiling.ipynb","Data understanding and profiling",
         "Profile raw inputs before cleaning. The original challenge dataset contains duplicates, mixed timezones, test transactions, cancellation and refund rows.",
         [("## Input shape and schema","""raw=pd.read_csv(RAW/'orders.csv')
display(raw.head())
display(pd.DataFrame({'dtype':raw.dtypes.astype(str),'missing':raw.isna().sum(),'unique':raw.nunique()}))
print('Raw rows:',len(raw),'Exact duplicates:',raw.duplicated().sum())
display(raw.status.value_counts().rename('rows'))
display(raw.source_system.value_counts().rename('rows'))
display(raw.city.value_counts().rename('rows'))"""),
         ("## Dimension checks","""for filename, key in [('customers.csv','customer_id'),('stores.csv','store_id'),('riders.csv','rider_id'),('experiment_assignment.csv','customer_id')]:
    df=pd.read_csv(RAW/filename)
    print(filename, 'rows:',len(df),'duplicate keys:',df[key].duplicated().sum())
display(pd.read_csv(RAW/'cost_rider_by_hour.csv'))
print((RAW/'cost_sheet.json').read_text())"""),
         ("## Raw-quality observations","""print('UTC-stamped rows:',raw.created_at.str.endswith('Z').sum())
print('Raw test rows:',raw.is_test.sum())
print('Negative GMV rows:',raw.gmv.lt(0).sum())
print('Missing promo codes:',raw.promo_code.isna().sum())""")])

notebook("03_experiment_analysis.ipynb","A/B experiment analysis",
         "Intent-to-treat; compare the entire assigned population. Use customer-level inference and keep shared store costs separate.",
         [("## Rebuild and verify experiment results","""from analyze import prepare, experiment
orders, nights, users, cost=prepare()
metrics, balance, fee=experiment(orders,nights,users)
display(balance)
display(fee)
display(pd.read_csv(OUT/'experiment_group_summary.csv'))
display(metrics)"""),
         ("## Weekly lift (exploratory)","""weekly=pd.read_csv(OUT/'experiment_weekly.csv')
display(weekly)
ax=weekly.plot(x='week_number',y='lift_pct',marker='o',legend=False,title='Relative order lift by experiment week')
ax.set_ylabel('Lift (%)');ax.axhline(0,color='gray');plt.show()"""),
         ("## Interpretation","""primary=metrics.loc[metrics.metric.eq('Night orders / assigned user')].iloc[0]
margin=metrics.loc[metrics.metric.str.startswith('Variable contribution')].iloc[0]
print(f'Order lift: {primary.lift_pct:.2f}%; p={primary.p_value:.3g}')
print(f'Variable contribution difference per assigned user: INR {margin.difference:.2f}; p={margin.p_value:.3g}')
print('More orders do not imply more profit. Test a targeted offer or fee threshold; weekly tests are exploratory.')""")])

notebook("04_customer_behavior.ipynb","Customer behavior and demand displacement",
         "Define segments across the full post-launch period. Pre/post differences are descriptive, not causal cannibalization.",
         [("## Customer-level cohort construction","""from analyze import prepare, behavior
orders,nights,users,cost=prepare()
segments,cannibalization=behavior(orders,nights,users)
display(segments)
display(cannibalization)
display(pd.read_csv(OUT/'daytime_experiment_behavior.csv'))"""),
         ("## Customer demand and spending","""segments.plot(x='segment',y=['pre_day_orders','post_day_orders','night_orders'],kind='bar',title='Purchasing before and after launch',rot=0)
plt.ylabel('Orders');plt.tight_layout();plt.show()
display(segments[['segment','orders_per_customer','gmv_per_customer','repeat_pct']])"""),
         ("## Cannibalization limitation","""pooled=cannibalization.iloc[0]
print(f"Constant daytime demand scenario: {pooled.scenario_displaced_day_orders:.0f} displaced orders ({pooled.scenario_cannibalization_pct:.2f}% of night orders).")
print('This is a planning proxy. Seasonality, customer selection and differing shopping behavior can explain observed changes.')""")])

notebook("05_demand_forecast.ipynb","Four-week night demand forecast",
         "Select simple models by chronological validation; generate 28-day city forecasts and conditional profit scenarios.",
         [("## Fit and evaluate models","""from analyze import prepare, forecast
orders,nights,users,cost=prepare()
future,projection,performance=forecast(orders,nights)
display(performance)
display(projection)
assert len(future)==112
assert future.date.nunique()==28
assert (future.low_orders<=future.base_orders).all()
assert (future.base_orders<=future.high_orders).all()"""),
         ("## Four-week planning scenario","""hist=pd.read_csv(OUT/'night_demand_history.csv',parse_dates=['date']).groupby('date').actual_orders.sum()
pred=future.groupby('date')[['low_orders','base_orders','high_orders']].sum()
fig,ax=plt.subplots(figsize=(11,4))
ax.plot(hist.index,hist,label='Actual')
ax.plot(pred.index,pred.base_orders,label='Base')
ax.fill_between(pred.index,pred.low_orders,pred.high_orders,alpha=.2,label='Planning range')
ax.legend();ax.set_ylabel('Night orders');plt.show()
print(f"Base orders: {projection.base_orders.sum():,.0f}; contribution: INR {projection.base_contribution.sum():,.2f}")
print('Range reflects empirical validation residuals, not a calibrated prediction interval. Costs and unit contribution are assumed constant.')""")])

notebook("06_unit_economics_and_answers.ipynb","Unit economics and all 12 business questions",
         "The T-SQL queries are provided in sql/06_business_questions.sql. This notebook independently regenerates their answer values from the cleaned source.",
         [("## Compute and reconcile","""from analyze import prepare,business
orders,nights,users,cost=prepare()
answers,band,city,store=business(orders,nights,users)
display(answers)
display(band)
display(city)
display(store)
display(pd.read_csv(OUT/'reconciliation.csv'))"""),
          ("## Profitability visual","""city.plot(x='city',y='contribution_per_order',kind='bar',legend=False,color='#6957D6',rot=0)
plt.ylabel('INR per night order');plt.axhline(0,color='gray');plt.show()""")])
print("Rebuilt notebooks generated; recovered snapshots retained separately.")
