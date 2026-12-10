@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

echo.
echo  MisBlocks - register the Play! link
echo  -----------------------------------
echo.

if not exist "%~dp0MisBlocksClient.exe" goto no_client

set "CLIENT=%~dp0MisBlocksClient.exe"
set "REG=%TEMP%\misblocks-play.reg"

echo  Client: %CLIENT%
echo.

rem A .reg file avoids cmd/reg.exe quote loss when the folder contains
rem spaces or non-ASCII characters. Backslashes are doubled for the format.
> "%REG%" echo Windows Registry Editor Version 5.00
>> "%REG%" echo.
>> "%REG%" echo [HKEY_CURRENT_USER\Software\Classes\misblocks]
>> "%REG%" echo @="URL:MisBlocks Game Link"
>> "%REG%" echo "URL Protocol"=""
>> "%REG%" echo.
>> "%REG%" echo [HKEY_CURRENT_USER\Software\Classes\misblocks\DefaultIcon]
>> "%REG%" echo @="\"%CLIENT:\=\\%\",0"
>> "%REG%" echo.
>> "%REG%" echo [HKEY_CURRENT_USER\Software\Classes\misblocks\shell\open\command]
>> "%REG%" echo @="\"%CLIENT:\=\\%\" \"--play-link=%%1\""
>> "%REG%" echo.
>> "%REG%" echo [HKEY_CURRENT_USER\Software\Classes\MisBlocks.Play]
>> "%REG%" echo @="MisBlocks game link"
>> "%REG%" echo.
>> "%REG%" echo [HKEY_CURRENT_USER\Software\Classes\MisBlocks.Play\DefaultIcon]
>> "%REG%" echo @="\"%CLIENT:\=\\%\",0"
>> "%REG%" echo.
>> "%REG%" echo [HKEY_CURRENT_USER\Software\Classes\MisBlocks.Play\shell\open\command]
>> "%REG%" echo @="\"%CLIENT:\=\\%\" \"--play-link=%%1\""
>> "%REG%" echo.

reg import "%REG%" >nul 2>&1
set "IMPORT_ERROR=%ERRORLEVEL%"
del "%REG%" >nul 2>&1

if not "%IMPORT_ERROR%"=="0" goto failed

echo  Done. The misblocks:// link is registered.
echo  Go back to the site and press Play! again.
echo.
pause
exit /b 0

:no_client
echo  ERROR: MisBlocksClient.exe is not next to this file.
echo  Unpack the whole archive into one folder and run this file again.
echo.
pause
exit /b 1

:failed
echo  ERROR: could not write the link to the registry.
echo  Try again, or start MisBlocksClient.exe once - it registers the link itself.
echo.
pause
exit /b 1
