@echo off
setlocal DisableDelayedExpansion
title Diagnostic PC
if not exist "%~dp0Diagnostic-PC.ps1" goto zip
cd /d "%~dp0"
net session >nul 2>&1
if %errorlevel% equ 0 goto lancer
rem Le chemin passe par une variable : une apostrophe dans le nom du dossier ne pose plus de probleme
set "DIAG_BAT=%~f0"
powershell -NoProfile -Command "try { Start-Process -FilePath $env:DIAG_BAT -Verb RunAs -ErrorAction Stop } catch { exit 1 }"
if errorlevel 1 goto refus
exit /b 0

:lancer
powershell -NoProfile -ExecutionPolicy Bypass -Command "if ((Get-ExecutionPolicy) -in 'AllSigned', 'Restricted') { exit 1 }"
if errorlevel 1 goto bloque
start "" powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0Diagnostic-PC.ps1"
exit /b 0

:zip
echo.
echo  Extrais d'abord le fichier ZIP : clic droit dessus, puis "Extraire tout".
echo  Lance ensuite LANCER-DIAGNOSTIC.bat dans le dossier extrait.
echo.
echo  Extract the ZIP file first, then run LANCER-DIAGNOSTIC.bat from the extracted folder.
goto fin

:refus
echo.
echo  L'appli a besoin des droits administrateur. Relance-la et clique sur "Oui".
echo  The app needs administrator rights. Start it again and click "Yes".
goto fin

:bloque
echo.
echo  Ce PC bloque les scripts (reglage de l'entreprise ou de l'ecole). L'appli ne peut pas s'ouvrir ici.
echo  This PC blocks scripts (work or school policy). The app cannot open here.

:fin
echo.
pause
exit /b 1
