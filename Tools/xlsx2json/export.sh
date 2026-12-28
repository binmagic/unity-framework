#!/bin/sh
cd /D %~dp0
title [convert excel to json]
chmod u+x ./export.sh
node index.js --export