# AI judgment and verification

This project uses AI assistance explicitly. The following records reflect actual recovery work.

| AI-assisted task | Verification performed | Error or correction |
|---|---|---|
| Restore data cleaning | Recovered the earlier notebook; ran cleaning code on 340,249 raw records; reconciled 316,981 delivered rows, 3,702 duplicates and linked refunds. | Did not infer missing records or fabricate values. |
| Forecasting | Compared notebooks/recovered/05_demand_forecast.ipynb with the original 4-week scope. The older cell says "Generate dates for the next 14 days." | **Genuine correction:** previous implementation forecast only 14 days. Replaced it with 28 days per city, adding 112-row and horizon assertions. Evaluated four models with chronological validation. |
| SQL/economics | Calculated orders and fixed costs independently, compared city/band and store-night totals, verified all 896 store-nights. | Avoided multiplying fixed costs by orders; excluded shared costs from treatment/control contrasts. T-SQL itself must be executed on local SQL Server. |
| A/B tests | Checked assignments, 42,000 eligible users, assumed 50:50 SRM, city/pre-launch balance, fee compliance and actual customer-level outcomes. | Orders/person lift significant; conversion lift not significant. Do not infer equivalence from non-significance or attribute the weekly pattern causally. |
| Dashboard | Cached columnar narrow order data and explicit store-night data. AppTest executed all five views and checked a multi-filter KPI. | Replaced repeated broad copies; avoided charging store costs to a single experiment arm. |
| Report | Recomputed values, rendered full report and standalone one-page CFO memo, and reviewed PDF layout. | Disclosed pending remote deployment and SQL Server execution. No fake published links. |

## Human review still needed

- Run AI-generated SQL in your SQL Server instance and compare with outputs/answer_table.csv.
- Check challenge publication permission for derived data before publishing a public repository.
- Verify the public dashboard and report in incognito; review the CFO memo and AI disclosure before submission.
