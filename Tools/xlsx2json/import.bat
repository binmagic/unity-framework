@echo off
set "XLSX2JSON_CWD=%CD%"
cd /D %~dp0
title [restore json/lua to excel]
echo start restoring ....
node index.js --import %*
echo restore over!
@pause