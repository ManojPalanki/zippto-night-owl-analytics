@echo off
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" python -m venv .venv
".venv\Scripts\python.exe" -m pip install -r requirements.txt || exit /b 1
".venv\Scripts\python.exe" src/clean_data.py || exit /b 1
".venv\Scripts\python.exe" src/analyze.py || exit /b 1
".venv\Scripts\python.exe" src/build_report.py || exit /b 1
".venv\Scripts\python.exe" -m unittest discover -s tests
pause
