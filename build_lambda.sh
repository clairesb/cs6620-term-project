#!/usr/bin/env bash
# Builds lambda.zip (handler + pure-Python pg8000). Run before `terraform apply`.
set -euo pipefail
cd "$(dirname "$0")"

rm -rf build lambda.zip
mkdir build
python3 -m pip install -r lambda/requirements.txt -t build --quiet --upgrade --ignore-installed --no-compile
cp lambda/ingest.py build/
(cd build && zip -qr ../lambda.zip . -x '*.pyc' '*/__pycache__/*')
echo "Built lambda.zip ($(du -h lambda.zip | cut -f1))"