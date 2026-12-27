#!/bin/bash
# Run after batch-test.sh has finished and the Release build is signed.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:?artifacts/Batch2/时间戳}"
run="${2:?测试输出目录}"
[[ "$out" =~ ^artifacts/Batch2/[0-9]{8}-[0-9]{6}$ && -d "$out/F102.app" && ! -L "$out" ]]
[[ ! -e "$out/试拍示例" && ! -e "$out/隔离试用.command" ]]
grep -Fq '** TEST SUCCEEDED **' "$run/log"
codesign --verify --deep --strict --verbose=2 "$out/F102.app"
src="$run/Samples"
proof="$out/验收记录"
mkdir -p "$proof" "$out/试拍示例"
cp "$src/Batch2Trial/drafts.json" "$out/试拍示例/"
ditto "$src/Batch2Trial/Images" "$out/试拍示例/Images"
install -m 755 scripts/trial-batch2.command "$out/隔离试用.command"
ditto "$src/Batch2Print" "$out/样张"
if [[ -d "$src/ReleaseChecks" ]]; then
    mkdir -p "$out/界面对照/旧库升级"
    cp "$src/ReleaseChecks/"*.png "$out/界面对照/旧库升级/"
    cp "$src/ReleaseChecks/"*.pdf "$out/样张/"
fi
ditto "$src/Batch2Windows" "$out/界面对照/统筹与全貌"
ditto "$src/Matched" "$out/界面对照/改造后"
ditto "$src/BreakdownChecks" "$out/界面对照/场景与拍摄地"
ditto "$src/Windows" "$out/界面对照/新版窗口"
if [[ -n "${3:-}" ]]; then
  ditto "$3/改造前" "$out/界面对照/改造前"
  ditto "$3/原版窗口" "$out/界面对照/原版窗口"
fi
if [[ -d "$out/界面对照/改造前" ]]; then cp docs/Batch2-Review.html "$out/界面对照.html"; fi
cp Batch2-Trial.zh-CN.md "$out/中文试用说明.md"
grep -E "Test Case .* (passed|failed) |Test Suite .* (passed|failed) |Executed .*test|B2-(PERF|EDGE|LEGACY|REPLAY|RESTORE)|^\*\* (TEST|BUILD)" "$run/log" > "$proof/自动化.txt"
scripts/validate.sh "$src/C" > "$proof/剪辑交换格式.txt"
{
    codesign --verify --deep --strict --verbose=2 "$out/F102.app"
    codesign -dv "$out/F102.app"
    /usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$out/F102.app/Contents/Info.plist"
    file "$out/F102.app/Contents/MacOS/F102"
    find "$out/F102.app" -type f
    shasum -a 256 "$out/F102.app/Contents/MacOS/F102"
} > "$proof/构建签名.txt" 2>&1
echo "$out"
