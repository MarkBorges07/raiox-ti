@echo off
chcp 65001 >nul
cd /d "%~dp0"
title Plano de troca de senhas
where python >nul 2>&1
if %errorlevel%==0 (
  python "plano-de-troca.py" %*
) else (
  py "plano-de-troca.py" %*
)
