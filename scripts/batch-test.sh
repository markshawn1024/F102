#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
if find F102 Tests scripts F102.xcodeproj -iname 'API key.txt' | grep -q .; then echo "凭证不能放入构建目录"; exit 1; fi
mkdir -p .build/batch
out=$(mktemp -d "$PWD/.build/batch/$1.XXXXXX")
shift
echo "$out"
export F102_HOME="$out/home" TEST_RUNNER_F102_HOME="$out/home" TEST_RUNNER_F102_SAMPLES="$out/Samples"
mkdir -p "$F102_HOME"
status=0
xcodebuild -project F102.xcodeproj -scheme F102 -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build/BatchDD" build test "$@" > "$out/log" 2>&1 || status=$?
grep -E 'error:|warning:|SUCCEEDED|FAILED|Executed .*test' "$out/log" | tail -35
exit $status
