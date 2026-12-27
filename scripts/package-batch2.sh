#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if find F102 Tests scripts F102.xcodeproj -iname 'API key.txt' | grep -q .; then echo "构建目录含凭证，已中止"; exit 1; fi
mkdir -p .build
case "${1:-}" in
    --verify-only) out="" ;;
    --output)
        [[ "${2:-}" =~ ^artifacts/Batch2/[0-9]{8}-[0-9]{6}$ ]] || exit 2
        out="$PWD/$2"
        mkdir -p "$out"
        [[ ! -e "$out/F102.app" && ! -L "$out" ]] || { echo "不覆盖既有应用"; exit 1; }
        echo "$out"
        ;;
    "")
        mkdir -p artifacts/Batch2
        out="$PWD/artifacts/Batch2/$(date +%Y%m%d-%H%M%S)"
        mkdir "$out"
        echo "$out"
        ;;
    *) echo "用法：scripts/package-batch2.sh [--verify-only | --output artifacts/Batch2/时间戳]" >&2; exit 2 ;;
esac
work=$(mktemp -d "$PWD/.build/release.XXXXXX")
cleanup_release_work() {
    # Only the temporary DerivedData tree created by this invocation.
    [[ "$work" == "$PWD"/.build/release.?????? && -d "$work" && ! -L "$work" ]] || return 0
    local registry=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    local product
    for product in "$work/Build/Products/Release/F102.app" "$work/F102.app"; do
        if [[ -d "$product" && -x "$registry" ]]; then
            "$registry" -u "$product" >/dev/null 2>&1 || true
        fi
    done
    /bin/rm -rf -- "$work"
}
trap cleanup_release_work EXIT
if ! xcodebuild -project F102.xcodeproj -scheme F102 -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$work" build > "$work/build.log" 2>&1; then
    grep -E 'error:|warning:' "$work/build.log" | tail -25 || true
    if [[ -n "$out" ]]; then mv "$work/build.log" "$out/build.log"; fi
    exit 1
fi
app="$work/F102.app"
ditto "$work/Build/Products/Release/F102.app" "$app"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
codesign -dv "$app" 2>&1 | grep -E 'Identifier|Signature|Format'
python3 - "$app" <<'PY'
from pathlib import Path
import re, sys
app = Path(sys.argv[1])
files = list(app.rglob('*'))
for p in files:
    if p.is_symlink() or p.name.lower() in ('api key.txt', 'drafts.json','index.sqlite','images','tests','samples') or p.suffix.lower() in ['.xctest','.sqlite','.md','.log','.mp4','.zip','.swift']:
        sys.exit('包内资源名单异常')
    if p.is_file() and re.search(rb'sk-[A-Za-z0-9_-]{16,180}',p.read_bytes()):
        sys.exit('包内出现疑似凭证，停止交付')
print('资源审计通过',sum(p.is_file() for p in files),'个文件')
PY
file "$app/Contents/MacOS/F102"
/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist"
[[ "$(lipo -archs "$app/Contents/MacOS/F102")" == "arm64" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == "studio.markshawn.F102" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist")" == "14.0" ]]
if [[ -n "$out" ]]; then
    mv "$app" "$out/F102.app"
else
    echo "Release 验证通过，未生成额外交付副本。"
fi
