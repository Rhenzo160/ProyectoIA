@echo off
setlocal EnableExtensions
cd /d "%~dp0"

:: Self-elevate to admin (needed for mklink)
net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Solicitando permisos de administrador...
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs -WorkingDirectory '%~dp0'"
  exit /b
)

echo ==========================================
echo  Reproductor Ultra Pro - Windows Debug
echo ==========================================
echo.

echo [1/3] Habilitando symlinks...
fsutil behavior set symlinkEvaluation L2L:1 L2R:1 R2R:1 R2L:1 >nul

echo [2/3] Limpiando archivos de symlink rotos...
if exist ".flutter-plugins" (
  del /f /q ".flutter-plugins" 2>nul
  rmdir /s /q ".flutter-plugins" 2>nul
)
if exist ".flutter-plugins-dependencies" (
  del /f /q ".flutter-plugins-dependencies" 2>nul
  rmdir /s /q ".flutter-plugins-dependencies" 2>nul
)

echo [3/3] Lanzando Flutter en Windows...
echo.
flutter run -d windows
if errorlevel 1 (
  echo.
  echo Si fallo por symlinks, activa "Modo de desarrollador" en:
  echo   Configuracion ^> Privacidad y seguridad ^> Para desarrolladores
  echo (o ejecuta: start ms-settings:developers)
  echo.
  pause
)
