@echo off
REM Abre o Forex Analyzer sem janela de console (usa pythonw).
cd /d "%~dp0"
start "" pythonw "%~dp0forex_app.py"
