@echo off
setlocal
cd /d "%~dp0"

echo ==========================================
echo  Fix Flutter Windows symlink (run as Admin)
echo ==========================================
echo.

REM Enable symlink evaluation (admin required)
fsutil behavior set symlinkEvaluation L2L:1 L2R:1 R2R:1 R2L:1

REM Clean bad placeholder files/symlinks if they exist
if exist ".flutter-plugins" (
  del /f /q ".flutter-plugins" 2>nul
  rmdir /s /q ".flutter-plugins" 2>nul
)
if exist ".flutter-plugins-dependencies" (
  del /f /q ".flutter-plugins-dependencies" 2>nul
  rmdir /s /q ".flutter-plugins-dependencies" 2>nul
)

echo.
echo Symlink policy enabled. Now run:
echo   flutter run -d windows
echo.
pause
