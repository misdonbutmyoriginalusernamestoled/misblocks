@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo Starting MisBlocks Client with console output...
echo.
"%~dp0MisBlocksClient.console.exe" --verbose
set CODE=%errorlevel%
echo.
echo Exit code: %CODE%
echo Log: %APPDATA%\Godot\app_userdata\MisBlocks\logs\godot.log
echo.
pause
