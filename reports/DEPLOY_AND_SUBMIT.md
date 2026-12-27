# Deployment and submission checklist

## What is ready

- Rebuilt repository with raw/processed data, notebooks, scripts and CSV results.
- Five-page local Streamlit app, verified by page/filter tests.
- Full PDF report, all twelve questions with T-SQL queries, one-page CFO memo and AI log.
- 28-day demand forecast.

## Publish to GitHub

The ZIP is a fresh repository directory with no authenticated Git credentials.

Create a public empty GitHub repository named zippto-night-owl-analytics (after challenge unlock, as required). Confirm the challenge permits sharing the derived dashboard Parquet files. Original CSV data is included in the private ZIP but excluded from Git by default.

Open a terminal inside the extracted folder:

~~~bash
git init -b main
git add .
git commit -m "Complete Zippto Night Owl analytics project"
git remote add origin https://github.com/YOUR_USERNAME/zippto-night-owl-analytics.git
git push -u origin main
~~~

If you already have a repository containing work, **do not force-push**. Clone that repo, copy the recovered files into the clone, review git status, commit and push normally. Authenticate using GitHub's own sign-in or Git Credential Manager; never put tokens in code. Alternatively use gh auth login.

## Publish the live dashboard

Use Streamlit Community Cloud (https://share.streamlit.io/) connected to your GitHub account. Select the public project repository, main branch, and entry file dashboard/app.py. The root requirements.txt and .streamlit/config.toml are included. The app reads local Parquet artifacts; it needs no database password or raw CSV upload at runtime.

If the challenge prohibits public derived row-level data publication, do not publish those files without permission or preparing an approved alternative.

After deployment:
- Open the live URL in incognito (no sign-in).
- Confirm default weeks 9–16 and all cities/groups/bands show 173,726 delivered orders and net GMV INR 95,121,024.41; night-only should show 29,343 and contribution/order INR -21.52.
- Check all five pages and a city/week/group filter.
- Open the full report PDF in incognito; link the verified public repo PDF or a permitted public document host.

## Submission form

| Required field | Fill after publication |
|---|---|
| Public GitHub repository | Paste real repo URL |
| Live Streamlit dashboard | Paste real no-login app URL |
| Public report PDF | Paste real public full report link |
| What you built (3 lines, under 600 chars) | Use the text below |

**What you built:**

~~~text
Built a reproducible SQL Server and Python pipeline for 316,981 delivered Zippto orders with timezone, duplicate and refund reconciliation.
Measured night profitability and experiment lift using customer-level statistics; found INR 21.52 loss per night order despite 14.85% order lift from free delivery.
Created a five-page Streamlit dashboard, 28-day demand forecast and CFO memo recommending focused optimization instead of expansion.
~~~

## Final verification

- [x] Source data, cleaning and validation reconstructed.
- [x] Economics, twelve answers, experiment, customer behavior and forecast generated.
- [x] Local Streamlit page/filter tests passed.
- [x] Report, CFO memo and AI judgment included.
- [ ] Run T-SQL on SQL Server and reconcile.
- [ ] Confirm dataset/publication rules; publish GitHub repository.
- [ ] Publish no-login dashboard and public PDF; test the links.
- [ ] Submit actual links and three-line description.

Original challenge deadline recorded in project brief history: 27 December 2026, 11:59 PM IST. Verify availability on the challenge portal. Publication and competition submission are not claimed.
