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
echo  Fix Flutter Windows symlink (Admin)
echo ==========================================
echo.

fsutil behavior set symlinkEvaluation L2L:1 L2R:1 R2R:1 R2L:1

if exist ".flutter-plugins" (
  del /f /q ".flutter-plugins" 2>nul
  rmdir /s /q ".flutter-plugins" 2>nul
)
if exist ".flutter-plugins-dependencies" (
  del /f /q ".flutter-plugins-dependencies" 2>nul
  rmdir /s /q ".flutter-plugins-dependencies" 2>nul
)

echo.
echo [OK] Politica de symlinks habilitada.
echo.
echo Ahora ejecuta en esta carpeta:
echo   flutter run -d windows
echo.
echo (Si ya tenias la app abierta, cierrala antes.)
echo.
pause
