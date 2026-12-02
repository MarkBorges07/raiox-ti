@echo off
chcp 65001 >nul
title Raio-X da Maquina - analise antes de formatar

rem ---------------------------------------------------------------
rem  Clique duplo neste arquivo na maquina do cliente.
rem  Ele pede permissao de administrador (precisa, para ler a saude
rem  do disco) e roda a analise. NADA e alterado na maquina.
rem ---------------------------------------------------------------

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo.
    echo   Preciso de permissao de administrador para ler a saude do disco.
    echo   Clique em SIM na janela que vai aparecer.
    echo.
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Raio-X.ps1" %*

echo.
echo   Terminou. A pasta Relatorios tem o laudo.
echo.
pause
