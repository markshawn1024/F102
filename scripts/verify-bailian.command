#!/bin/zsh
set -eu
cd "${0:A:h}"
if [[ ! -x "$PWD/F102.app/Contents/MacOS/F102" ]]; then
    echo '请把检查脚本和交付的 F102.app 放在同一文件夹。'
    exit 1
fi
if ! /usr/bin/codesign --verify --deep --strict "$PWD/F102.app"; then
    echo '签名校验未通过，未启动应用。'
    exit 1
fi
echo '仅在本机读取钥匙串状态，不打开资料库，不向百炼发请求。'
echo '若系统询问，请确认请求来自本目录中的 F102。无需在终端输入密码。'
result=$("$PWD/F102.app/Contents/MacOS/F102" --verify-bailian)
case "$result" in
    READABLE_UNBOUND) echo '钥匙串可读。请在正式应用的设置里核对地域并绑定。' ;;
    READABLE_BOUND) echo '当前地域的钥匙串凭证可读。在线权限需在应用内另行验证。' ;;
    ISOLATED) echo '当前处于隔离模式，未读取正式凭证。' ;;
    *) echo '未确认凭证可读。请在正式应用中按 ⌘, 复核本机钥匙串访问权限、待绑定项和地域。' ; exit 1 ;;
esac
