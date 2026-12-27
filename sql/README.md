# SQL Server execution

1. Open and execute `01_database_setup.sql` in SSMS against SQL Server 2017+.
2. Install `pyodbc` (optional; Microsoft ODBC Driver 18 for SQL Server is also required). Set the connection string in your terminal, then run `python src/load_sql_server.py` from the repository root.
3. Execute `02_analytical_views.sql`, `03_data_validation.sql`, `04_indexes.sql`, `05_unit_economics.sql`, `06_business_questions.sql`, `07_experiment_analysis.sql`, and `08_cannibalization_analysis.sql` in order.
4. The canonical verified answers are in `outputs/answer_table.csv` and `reports/answer_table.md`. Reconcile SQL output with those results.

The scripts do not drop existing tables. Use a clean database or explicitly empty it after backing up any existing work. Saved earlier SQL snapshots are in `sql/recovered/`; do not run them in addition to the rebuilt scripts.

SQL Server is not installed in the recovery workspace. T-SQL scripts are provided for SSMS; actual results were generated and checked with the Python pipeline.
