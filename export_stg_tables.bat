@echo off
rem Export STG level tables: Resources\STG\Levels xlsx -> xlsx2json export -> overwrite LuaDatatable
rem All paths are relative to this script's own directory (%~dp0),
rem so this script must be run from inside the repo root (D:\Unity Projects\space).
cd /D %~dp0

set SRC_XLSX=Assets\Resources\STG\Levels
set TOOL_DIR=Tools\xlsx2json
set TOOL_EXCEL=%TOOL_DIR%\excel
set TOOL_LUA=%TOOL_DIR%\lua
set DST_LUA=Assets\Main\DataTable\Lua\LuaDatatable

echo ============================================================
echo [1/3] copy %SRC_XLSX%\*.xlsx -^> %TOOL_EXCEL%
echo ============================================================
if not exist "%SRC_XLSX%" (
    echo ERROR: source dir not found: %SRC_XLSX%
    goto :fail
)
if not exist "%TOOL_EXCEL%" (
    echo ERROR: xlsx2json excel dir not found: %TOOL_EXCEL%
    goto :fail
)
copy /Y "%SRC_XLSX%\*.xlsx" "%TOOL_EXCEL%\" >nul
if errorlevel 1 (
    echo ERROR: copy xlsx failed
    goto :fail
)
echo done.

echo ============================================================
echo [2/3] run %TOOL_DIR%\export.bat
echo ============================================================
if not exist "%TOOL_DIR%\export.bat" (
    echo ERROR: not found: %TOOL_DIR%\export.bat
    goto :fail
)
call "%TOOL_DIR%\export.bat"
if errorlevel 1 (
    echo ERROR: export.bat failed
    goto :fail
)
rem export.bat does "cd /D %%~dp0" internally, which changes our cwd to Tools\xlsx2json
rem since "call" runs it in the same cmd instance. Restore our own base dir before
rem resolving any more relative paths below.
cd /D %~dp0

echo ============================================================
echo [3/3] copy %TOOL_LUA%\*.lua -^> %DST_LUA%
echo ============================================================
if not exist "%TOOL_LUA%" (
    echo ERROR: export output dir not found: %TOOL_LUA%
    goto :fail
)
if not exist "%DST_LUA%" (
    echo ERROR: target dir not found: %DST_LUA%
    goto :fail
)
copy /Y "%TOOL_LUA%\*.lua" "%DST_LUA%\" >nul
if errorlevel 1 (
    echo ERROR: copy lua failed
    goto :fail
)
echo done.

echo ============================================================
echo All done.
echo ============================================================
goto :end

:fail
echo.
echo FAILED, see error messages above.
exit /b 1

:end
pause
