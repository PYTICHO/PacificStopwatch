#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
xcrun swiftc -module-cache-path "$PWD/build/ModuleCache" -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target arm64-apple-macosx13.0 Sources/Stopwatch.swift Sources/History.swift Tests/main.swift -o build/StopwatchTests
build/StopwatchTests
