#!/usr/bin/env bash
# Builds lambda.zip (handler + pure-Python pg8000) in the project root.
# Run before `terraform apply`:  ./scripts/build_lambda.sh
set -euo pipefail

# Project root = parent of the directory this script lives in
cd "$(dirname "${BASH_SOURCE[0]}")/.."

rm -rf build lambda.zip
mkdir build
python3 -m pip install -r lambda/requirements.txt -t build --quiet --upgrade --ignore-installed --no-compile
cp lambda/ingest.py build/
(cd build && zip -qr ../lambda.zip . -x '*.pyc' '*/__pycache__/*')
echo "Built $(pwd)/lambda.zip ($(du -h lambda.zip | cut -f1))"