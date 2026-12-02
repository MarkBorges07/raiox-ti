@echo off
chcp 65001 >nul
title Teste de memoria RAM - so com autorizacao do cliente

rem ---------------------------------------------------------------
rem  SEPARADO DO RAIO-X DE PROPOSITO.
rem
rem  O teste de memoria REINICIA a maquina do cliente e a deixa fora
rem  do ar de 20 a 60 minutos. Por isso ele nao roda junto com a
rem  analise: ninguem dispara por engano.
rem
rem  Este menu abre no modo somente leitura. Nada e alterado sem
rem  voce digitar uma confirmacao.
rem ---------------------------------------------------------------

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo.
    echo   Preciso de permissao de administrador para ler o BitLocker e a
    echo   configuracao de inicializacao. Clique em SIM na janela que vem.
    echo.
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Testar-Memoria.ps1" -Menu %*

echo.
pause
