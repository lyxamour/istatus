#!/bin/bash

### 用法: make-appcast.sh <tag 如 v1.2.3> <build 号> <RFC2822 日期> <sign_update 输出>
### 复用 Scripts/appcast.xml 模板，填版本/日期/Ed25519 签名，appcast 输出到 stdout。
### 日期留空用当前时间（date -R 即 RFC 2822）。
set -euo pipefail
TAG="${1:?usage: make-appcast.sh <tag> <build> <rfc2822-date> <sign-update-output>}"
BUILD="${2:?missing build number}"
DATE="${3:-$(date -R)}"
SIG="${4:?missing sign_update output}"
DIR="$(cd "$(dirname "$0")" && pwd)"
VER="${TAG#v}"
sed \
  -e "s|<sparkle:version>APPCAST_VERSION</sparkle:version>|<sparkle:version>$BUILD</sparkle:version>|" \
  -e "s|APPCAST_VERSION|$VER|g" \
  -e "s|APPCAST_SHORT_VERSION|$VER|g" \
  -e "s|APPCAST_PUB_DATE|$DATE|g" \
  -e "s|APPCAST_ED_SIGNATURE|$SIG|g" \
  "$DIR/appcast.xml"
