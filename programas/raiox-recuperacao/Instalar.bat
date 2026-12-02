@echo off
chcp 65001 >nul
title Instalar Raio-X Recuperacao de Dados

rem ---------------------------------------------------------------
rem  Compila e instala o programa nesta maquina.
rem
rem  NAO precisa de administrador para instalar - so para USAR,
rem  porque ler disco direto exige privilegio. O atalho criado ja
rem  pede a permissao sozinho.
rem
rem  Nao baixa nada: o compilador C# ja vem dentro do Windows.
rem ---------------------------------------------------------------

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Instalar.ps1" %*

echo.
pause
