@echo off
setlocal
title GTA 6 Capture Card einrichten
rem Pro Bau beide Platzhalter ersetzen: Name der Datei von GitHub und ihre SHA-256-Pruefsumme.
set "ZIP_NAME=__ZIP_NAME__"
set "ZIP_SHA256=__ZIP_SHA256__"
rem Mit eigenen Einstellungen aus der Testkopie: GTA6-einrichten.cmd -MeineEinstellungen
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0GTA6-einrichten.ps1" -ZipName "%ZIP_NAME%" -Pruefsumme "%ZIP_SHA256%" %*
set "ERGEBNIS=%ERRORLEVEL%"
echo.
pause
exit /b %ERGEBNIS%
