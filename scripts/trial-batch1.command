#!/bin/zsh
set -eu
umask 077
cd "${0:A:h}"
if /usr/bin/pgrep -x F102 >/dev/null; then
    echo "请先保存并退出正在运行的 F102，再打开隔离试用。"
    exit 1
fi
home="$HOME/Library/Application Support/F102-Batch1-Trial"
if [[ -L "$home" ]]; then
    echo "试用目录是链接，为保护原资料已停止。"
    exit 1
fi
if [[ ! -e "$home" ]]; then
    mkdir -p "$home"
    /usr/bin/ditto "$PWD/试拍示例" "$home"
fi
if [[ ! -f "$home/drafts.json" || -L "$home/drafts.json" ]]; then
    echo "试用目录不完整，已保留原内容。"
    exit 1
fi
echo "本次使用独立示例资料库，编辑可保存，不使用正式密钥。"
/usr/bin/open -n --env F102_HOME="$home" "$PWD/F102.app"
