@echo off
chcp 65001 >nul
title Recuperacao de arquivos apagados

rem ---------------------------------------------------------------
rem  SERVICO SEPARADO. Nao faz parte do Raio-X.
rem
rem  A origem e sempre aberta SOMENTE PARA LEITURA. Nada e gravado
rem  no disco do cliente, em nenhum modo. Os arquivos recuperados
rem  vao obrigatoriamente para OUTRO disco - o programa se recusa a
rem  gravar no mesmo disco de onde esta lendo.
rem
rem  REGRA DE OURO: quanto menos a maquina for usada depois do
rem  acidente, maior a chance. Se o arquivo importa, DESLIGUE.
rem ---------------------------------------------------------------

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo.
    echo   Preciso de permissao de administrador para ler o disco direto.
    echo   Clique em SIM na janela que vai aparecer.
    echo.
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Recuperar-Dados.ps1" -Menu %*

echo.
pause
