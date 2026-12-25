@echo off
setlocal
pushd "%~dp0"
if errorlevel 1 (
    echo ERROR: failed to enter project root.
    exit /b 1
)

set "SRC_DIR=Assets\Resources\DataTables"
set "TOOL_DIR=Tools\xlsx2json"
set "TOOL_EXCEL=%TOOL_DIR%\excel"
set "TOOL_LUA=%TOOL_DIR%\lua"
set "DST_LUA=Assets\Main\DataTable\Lua\LuaDatatable"

echo ============================================================
echo [1/6] checking prerequisites
echo ============================================================
where node >nul 2>nul
if errorlevel 1 (
    echo ERROR: node is not available.
    goto :fail
)
if not exist "%SRC_DIR%" (
    echo ERROR: source directory not found: %SRC_DIR%
    goto :fail
)
if not exist "%TOOL_DIR%" (
    echo ERROR: tool directory not found: %TOOL_DIR%
    goto :fail
)
if not exist "%TOOL_DIR%\index.js" (
    echo ERROR: tool entry not found: %TOOL_DIR%\index.js
    goto :fail
)
dir /s /b /a-d "%SRC_DIR%\*.xlsx" >nul 2>nul
if errorlevel 1 (
    echo ERROR: no source xlsx files found in %SRC_DIR%
    goto :fail
)
dir /s /b /a-d "%SRC_DIR%\~$*.xlsx" >nul 2>nul
if not errorlevel 1 (
    echo ERROR: lock file found in %SRC_DIR%. Close the workbook first.
    goto :fail
)
dir /s /b /a-d "%TOOL_EXCEL%\~$*.xlsx" >nul 2>nul
if not errorlevel 1 (
    echo ERROR: lock file found in %TOOL_EXCEL%. Close the workbook first.
    goto :fail
)

echo ============================================================
echo [2/6] preparing directories
echo ============================================================
rem Create missing directories only. Existing output is left untouched because
rem --export does not clean stale files; verify exact outputs before delivery.
if not exist "%TOOL_EXCEL%" (
    mkdir "%TOOL_EXCEL%"
    if errorlevel 1 (
        echo ERROR: failed to create %TOOL_EXCEL%
        goto :fail
    )
)
if not exist "%DST_LUA%" (
    mkdir "%DST_LUA%"
    if errorlevel 1 (
        echo ERROR: failed to create %DST_LUA%
        goto :fail
    )
)

echo ============================================================
echo [3/6] copying source xlsx into tool input
echo ============================================================
robocopy "%SRC_DIR%" "%TOOL_EXCEL%" *.xlsx /E /XF "~$*" /NFL /NDL /NJH /NJS /NP
set "COPY_EXIT=%ERRORLEVEL%"
if %COPY_EXIT% GEQ 8 (
    echo ERROR: failed to copy source xlsx files.
    goto :fail
)

echo ============================================================
echo [4/6] running node index.js --export
echo ============================================================
pushd "%TOOL_DIR%"
if errorlevel 1 (
    echo ERROR: failed to enter %TOOL_DIR%
    goto :fail
)
node index.js --export
set "EXPORT_EXIT=%ERRORLEVEL%"
popd
if not "%EXPORT_EXIT%"=="0" (
    echo ERROR: node export failed with exit code %EXPORT_EXIT%.
    goto :fail
)

echo ============================================================
echo [5/6] checking generated Lua
echo ============================================================
if not exist "%TOOL_LUA%" (
    echo ERROR: Lua output directory not found: %TOOL_LUA%
    goto :fail
)
dir /b /a-d "%TOOL_LUA%\*.lua" >nul 2>nul
if errorlevel 1 (
    echo ERROR: no generated Lua files found in %TOOL_LUA%
    goto :fail
)

echo ============================================================
echo [6/6] syncing generated Lua into runtime directory
echo ============================================================
copy /B /Y "%TOOL_LUA%\*.lua" "%DST_LUA%\" >nul
if errorlevel 1 (
    echo ERROR: failed to copy generated Lua files.
    goto :fail
)

echo.
echo Export completed successfully.
popd
if errorlevel 1 (
    echo ERROR: failed to restore project root.
    exit /b 1
)
exit /b 0

:fail
echo.
echo Export failed.
popd
exit /b 1
