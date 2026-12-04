#!/bin/bash
set -euo pipefail
app=$1
dir=$2
target="$dir/istatus.app"
marker=com.istatus.local-install

if [ ! -d "$app" ] || [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" != com.istatus.app ]; then
    echo '构建产物不存在或 bundle identifier 不匹配' >&2
    exit 1
fi
if [ ! -d "$dir" ] || [ ! -w "$dir" ]; then
    echo "安装目录不存在或不可写：$dir" >&2
    exit 1
fi
if [ -e "$target" ] || [ -L "$target" ]; then
    if [ -L "$target" ] || [ ! -d "$target" ] || [ "$(xattr -p "$marker" "$target" 2>/dev/null || :)" != istatus ] || [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target/Contents/Info.plist" 2>/dev/null || :)" != com.istatus.app ]; then
        echo "拒绝覆盖非本工具安装的应用：$target" >&2
        exit 1
    fi
fi
stage=$(mktemp -d "$dir/.istatus-install.XXXXXXXX") || { echo "无法在安装目录创建临时目录：$dir" >&2; exit 1; }
backup="$stage/previous.app"
cleanup() {
    if [ -e "$backup" ] && [ ! -e "$target" ]; then
        mv "$backup" "$target" || echo "恢复旧应用失败，请手动恢复：$backup" >&2
    fi
    if [ ! -e "$backup" ]; then rm -rf -- "$stage"; fi
}
trap cleanup EXIT
ditto "$app" "$stage/istatus.app"
identity=${ISTATUS_INSTALL_SIGN_IDENTITY:-}
requirement=
# 普通重装沿用已安装版本的证书。签名失败时保留旧版本及其授权。
if [ -z "$identity" ] && [ -d "$target" ]; then
    signature=$(codesign --display --verbose=2 "$target" 2>&1)
    if ! grep -qx 'Signature=adhoc' <<< "$signature"; then
        codesign --display --extract-certificates="$stage/cert-" "$target"
        identity=$(shasum -a 1 "$stage/cert-0" | cut -d ' ' -f 1 | tr '[:lower:]' '[:upper:]')
        requirement=$(codesign --display --requirements - "$target" | sed -n 's/^designated => //p')
        if [ -z "$identity" ] || [ -z "$requirement" ]; then
            echo '无法读取已安装版本的签名身份，已取消重装。' >&2
            exit 1
        fi
    fi
fi
if [ -n "$identity" ]; then
    codesign --force --timestamp=none --sign "$identity" "$stage/istatus.app"
    codesign --verify --deep --strict "$stage/istatus.app"
    if [ -n "$requirement" ]; then
        codesign --verify --test-requirement="=$requirement" "$stage/istatus.app"
    fi
else
    echo '本地构建使用临时签名。可在安装时设置 ISTATUS_INSTALL_SIGN_IDENTITY，避免重装后反复授权。' >&2
fi
xattr -w "$marker" istatus "$stage/istatus.app"
if [ -e "$target" ]; then mv "$target" "$backup"; fi
mv "$stage/istatus.app" "$target"
rm -rf -- "$backup"
# 结束正在运行的旧版本：只认可执行路径正好是安装目标的 istatus 进程；SIGTERM 不需要自动化授权（AppleScript quit 会弹 TCC 提示）
exe="$target/Contents/MacOS/istatus"
for pid in $(pgrep -x istatus || :); do
    [ "$(ps -o comm= -p "$pid" 2>/dev/null || :)" = "$exe" ] || continue
    echo "结束旧进程 $pid"
    kill -TERM "$pid" 2>/dev/null || continue
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$pid" 2>/dev/null; then echo "旧进程 $pid 5 秒内未退出" >&2; exit 1; fi
done
open "$target"
