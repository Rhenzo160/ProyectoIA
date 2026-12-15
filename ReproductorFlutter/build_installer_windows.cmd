@echo off
setlocal EnableExtensions
cd /d "%~dp0"

echo ==========================================
echo  Build + Instalador - Reproductor Inteligente
echo ==========================================
echo.

echo [1/3] Compilando Release (Windows)...
flutter build windows --release
if errorlevel 1 (
  echo.
  echo ERROR: fallo la compilacion Release.
  echo Si fue por symlinks, ejecuta primero fix_windows_symlinks_admin.cmd
  echo o activa Modo desarrollador: start ms-settings:developers
  pause
  exit /b 1
)

echo.
echo [2/3] Buscando Inno Setup (ISCC.exe)...
set "ISCC="
if exist "%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe" set "ISCC=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
if exist "%ProgramFiles%\Inno Setup 6\ISCC.exe" set "ISCC=%ProgramFiles%\Inno Setup 6\ISCC.exe"
if exist "%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe" set "ISCC=%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe"

if "%ISCC%"=="" (
  echo.
  echo No se encontro Inno Setup 6.
  echo Instalalo desde: https://jrsoftware.org/isdl.php
  echo Luego vuelve a ejecutar este script, o compila manualmente:
  echo   "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" installer_windows.iss
  pause
  exit /b 1
)

echo Usando: %ISCC%
echo.
echo [3/3] Generando instalador...
"%ISCC%" "installer_windows.iss"
if errorlevel 1 (
  echo.
  echo ERROR: fallo la generacion del instalador.
  pause
  exit /b 1
)

echo.
echo ==========================================
echo  LISTO
echo  Instalador en: build\installer\
echo ==========================================
dir /b build\installer\*.exe 2>nul
pause
