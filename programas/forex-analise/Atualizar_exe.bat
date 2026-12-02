@echo off
REM ==========================================================
REM  Gera / atualiza o ForexAnalyzer.exe a partir do codigo .py
REM  Rode este arquivo sempre que mudar alguma funcao do app.
REM ==========================================================
cd /d "%~dp0"
echo.
echo  Gerando ForexAnalyzer.exe ... (pode levar alguns minutos)
echo.
python -m PyInstaller --noconfirm --onefile --windowed --name ForexAnalyzer ^
  --collect-all vaderSentiment ^
  --collect-all mplfinance ^
  --collect-all yfinance ^
  --collect-all curl_cffi ^
  --distpath "%~dp0" ^
  --workpath "%~dp0_build" ^
  --specpath "%~dp0_build" ^
  "%~dp0forex_app.py"
echo.
if exist "%~dp0ForexAnalyzer.exe" (
  echo  PRONTO! ForexAnalyzer.exe atualizado nesta pasta.
) else (
  echo  FALHOU. Verifique as mensagens acima.
)
echo.
pause
