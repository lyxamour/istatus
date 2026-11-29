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
xattr -w "$marker" istatus "$stage/istatus.app"
if [ -e "$target" ]; then mv "$target" "$backup"; fi
mv "$stage/istatus.app" "$target"
rm -rf -- "$backup"
open "$target"
