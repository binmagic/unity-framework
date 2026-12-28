#!/bin/sh
export XLSX2JSON_CWD="$(pwd)"
cd "$(dirname "$0")" || exit 1
node index.js --import "$@"
