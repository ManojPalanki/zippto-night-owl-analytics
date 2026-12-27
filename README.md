# Zippto Night Owl | Night delivery, demand and profitability

India AI Open, Round 2 — Data Analyst (Build) · Manoj Palanki

**Decision: optimize, do not scale the current night-delivery model.**

Zippto launched midnight-to-4am grocery delivery on 28 September 2026. This project evaluates whether the new service creates profitable incremental demand, whether free delivery works financially, and what to do next.

## Results at a glance

| Verified result | Value |
|---|---:|
| Raw records | 340,249 |
| Clean delivered orders (16 weeks) | 316,981 |
| Post-launch delivered orders | 173,726 |
| Night orders | 29,343 (16.89%) |
| Night contribution after fixed costs | INR -631,513.43 |
| Night contribution per order | INR -21.52 |
| Day contribution per order | INR 97.17 |
| Lowest night contribution/order | Hyderabad: INR -52.14 |
| Night repeat rate | 85.72% |
| Free-delivery lift in orders/assigned user | +14.85% |
| Free-delivery change in variable contribution/user | INR -12.48 |
| 4-week baseline forecast | 14,196 night orders |

All values were generated from the supplied challenge data.

![Night contribution per order by city](reports/figures/city_margin.png)

## Run the dashboard immediately

The ZIP includes prebuilt Parquet datasets. No SQL Server connection or rebuilding is needed.

Windows PowerShell / VS Code terminal:

~~~powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
python -m streamlit run dashboard/app.py
~~~

If activation is restricted, call the virtual environment's Python executable directly, or double-click run_dashboard.bat.

Five pages: executive overview, profitability, experiment, customer behavior and demand forecast. City, week, hour band and experiment filters recalculate ratios from the selected numerators and denominators. Store drill-down is available on order/profitability views. Forecast uses city and future-horizon controls. Shared fixed costs are not allocated to a single experiment arm.

## Core deliverables

- [Full analytical report PDF](reports/Zippto_Night_Owl_Report.pdf)
- [One-page CFO memo PDF](reports/CFO_memo.pdf)
- [All 12 answers with executable T-SQL](reports/answer_table.md)
- [AI judgment and verification log](reports/ai_judgment.md)
- [Deployment instructions and submission checklist](reports/DEPLOY_AND_SUBMIT.md)
- [Business questions SQL](sql/06_business_questions.sql)
- [Actual result table](outputs/answer_table.csv)

## Reproduce from the original dataset

~~~bash
python src/clean_data.py
python src/analyze.py
python src/build_report.py
python -m unittest discover -s tests
~~~

Open the six notebooks in notebooks/ in numerical order. Rebuilt experiment, customer and forecast notebooks use canonical functions in src/analyze.py. Earlier snapshots preserved in notebooks/recovered/ and sql/recovered/ are for recovery/reference, not the canonical run. The original forecast snapshot used 14 days; the canonical rebuild corrects this to 28 days.

## Repository structure

~~~text
data/raw/                  Original challenge data (private ZIP)
data/processed/            Cleaned delivered orders and linked refunds
sql/                       SQL Server schema, validation, economics and 12 answers
notebooks/                 Analysis notebooks and recovered snapshots
src/                       Rebuild, model, report and optional SQL Server loader
dashboard/app.py           Five-page Streamlit dashboard
dashboard/data/            Prebuilt analytical Parquet datasets
outputs/                   CSV results, quality audits and validation logs
reports/                   Report, CFO memo, answers, AI log, submission guide
tests/                     Business invariants and dashboard filter/page tests
~~~

## Methodology

- Clean grain: one delivered order; test, cancelled and duplicate rows excluded; UTC timestamps converted to IST, refund amounts linked to parent orders.
- Post-launch scope: 28 September–22 November 2026, inclusive; night 00:00–04:00 IST.
- Net revenue: 22% × (GMV minus discount) + delivery fee; deduct hourly rider, INR 7 packaging and INR 2,300 for every enabled store-night. The full 896 store-nights include empty operating nights. Contribution is not net company profit.
- A/B: assigned-user denominator, SRM and baseline balance, fee-compliance checks, customer-level inference (z-test, Welch, clustered bootstrap); weekly lift exploratory.
- Customer behavior: pre/post descriptive analysis, separate inactive users, no causal claim for cannibalization.
- Forecast: four candidate daily models validated on chronological windows; select lowest city MAE; 28-day conditional profitability scenarios.

## Verification and publication

The Python cleaning and analysis pipeline ran on the original data. Nine numerical reconciliations and six automated tests pass, including all five dashboard views and filtered KPIs. Report PDFs were rendered and reviewed. Notebook code cells were executed directly in sequence because Jupyter kernel startup was restricted in the recovery runtime.

SQL Server scripts are provided for local execution; an actual SQL Server service was not available. No remote GitHub push, public dashboard deployment or competition submission has been performed. Follow the deployment guide and verify challenge data-publication permissions. The private ZIP has both raw and cleaned files. By default Git ignores raw/cleaned CSVs; only commit derived dashboard Parquet data publicly if challenge terms permit. Do not commit credentials.
