#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -O -whole-module-optimization -D STRATA_TESTS -parse-as-library Strata/StrataApp.swift \
  Strata/Models/*.swift Strata/Services/*.swift Strata/Views/*.swift \
  Tests/Regression.swift -o build/StrataRegression
build/StrataRegression "$@"
