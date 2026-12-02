@echo off
chcp 65001 >nul
cd /d "%~dp0"
title Verificador de senhas vazadas
where python >nul 2>&1
if %errorlevel%==0 (
  python "verificar-senhas.py" %*
) else (
  py "verificar-senhas.py" %*
)
if errorlevel 1 (
  echo.
  echo Se aparecer erro acima, copie e mande para o Claude.
  pause
)
