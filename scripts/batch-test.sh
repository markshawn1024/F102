#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
if find F102 Tests scripts F102.xcodeproj -iname 'API key.txt' | grep -q .; then echo "凭证不能放入构建目录"; exit 1; fi
mkdir -p .build/batch
out=$(mktemp -d "$PWD/.build/batch/$1.XXXXXX")
cleanup_test_app() {
    # Keep the test binaries, logs and samples, but don't leave a launchable app.
    local registry=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    local product
    for product in "$out"/DerivedData/Build/Products/*/F102.app; do
        [[ -d "$product" && ! -L "$product" ]] || continue
        if [[ -x "$registry" ]]; then
            "$registry" -u "$product" >/dev/null 2>&1 || true
        fi
        mv "$product" "$product.test-bundle"
    done
}
trap cleanup_test_app EXIT
shift
echo "$out"
export F102_HOME="$out/home" TEST_RUNNER_F102_HOME="$out/home" TEST_RUNNER_F102_SAMPLES="$out/Samples"
mkdir -p "$F102_HOME"
status=0
xcodebuild -project F102.xcodeproj -scheme F102 -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$out/DerivedData" build test "$@" > "$out/log" 2>&1 || status=$?
grep -E 'error:|warning:|SUCCEEDED|FAILED|Executed .*test' "$out/log" | tail -35
exit $status
