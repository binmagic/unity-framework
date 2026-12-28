@echo off
cd /D %~dp0
title [convert excel to json]
echo start converting ....
node index.js --export
echo convert over!
@pause