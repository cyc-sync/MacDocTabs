#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/MacDocTabsTests.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
    Sources/{Models,TabFeatures,OfficeShortcuts,SettingsStore,AXWindowManager,BatchOperation}.swift Tests/main.swift -o "$test_dir/check"
"$test_dir/check" "$test_dir" "$@"
