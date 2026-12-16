#!/usr/bin/env bash
# Compiles the app's pure-logic files together with the tests and runs them.
# Usage (from the repo root): Tests/run.sh
set -euo pipefail
cd "$(dirname "$0")/.."

SOURCES="SplitEar/AppRoute.swift SplitEar/AppOwner.swift SplitEar/CoreAudioHelpers.swift SplitEar/RoutePlanner.swift SplitEar/HeadsetWarning.swift SplitEar/PickerModel.swift SplitEar/Log.swift SplitEar/RouteEngine.swift SplitEar/Router.swift"

OUT="${TMPDIR:-/tmp}/splitear-tests"
swiftc -O -o "$OUT" $SOURCES Tests/*.swift
"$OUT"
