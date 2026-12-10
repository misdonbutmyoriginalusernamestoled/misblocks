@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo Starting MisBlocks Client in compatibility mode (OpenGL)...
echo.
"%~dp0MisBlocksClient.console.exe" --rendering-method gl_compatibility --rendering-driver opengl3 --verbose
set CODE=%errorlevel%
echo.
echo Exit code: %CODE%
echo Log: %APPDATA%\Godot\app_userdata\MisBlocks\logs\godot.log
echo.
pause
