#!/bin/zsh
set -euo pipefail
umask 077
cd "${0:A:h}"
trial="$HOME/Library/Application Support/F102-Batch2-Trial-${PWD:t}"
app="$PWD/F102.app"
if [[ -L "$trial" || -L "$trial/drafts.json" || -L "$trial/Images" || -L "$trial/index.sqlite" ]]; then
    echo '试用路径包含链接，已停止。'
    exit 1
fi
if [[ ! -e "$trial" ]]; then
    /bin/mkdir -p "${trial:h}"
    work=$(/usr/bin/mktemp -d "${trial}.new.XXXXXX")
    /usr/bin/ditto "$PWD/试拍示例" "$work"
    [[ -s "$work/drafts.json" && -d "$work/Images" ]] || { echo '试用样例不完整。'; exit 1; }
    /bin/mv -n "$work" "$trial"
fi
[[ -s "$trial/drafts.json" ]] || { echo '已有试用资料缺少稿件，未覆盖。'; exit 1; }
if /usr/bin/pgrep -x F102 >/dev/null; then
    echo '检测到另一个 F102 进程。请先保存并退出，再打开隔离试用。'
    exit 1
fi
echo "独立试用库 $trial"
echo '本地模拟，修改将保留。'
/usr/bin/open -n --env "F102_HOME=$trial" "$app" --args --isolated-trial
