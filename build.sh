#!/bin/sh
# ShotLog.app をビルドする（Xcode のコマンドラインツールだけで OK）
#   ./build.sh            … build/ShotLog.app を作る
#   ./build.sh --install  … さらに /Applications にコピーする
#
# 署名について: フォルダへのアクセス許可は「署名」にひもづきます。
# Apple Development などの証明書があればそれで署名するので、作り直しても許可が外れません。
# 無い場合はアドホック署名になり、作り直すたびに許可をやり直す必要があります。
# 使う証明書は SIGN_IDENTITY="…" で指定することもできます。
set -e
cd "$(dirname "$0")"

APP="build/ShotLog.app"
ARCH="$(uname -m)"
mkdir -p build

# Xcode のライセンスに未同意でも、Command Line Tools があればそちらでビルドする
if ! xcrun --show-sdk-path >/dev/null 2>&1 && [ -d /Library/Developer/CommandLineTools ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

# SDK がコンパイラより新しいとビルドできないので、使える SDK を新しい順に試す
if [ -z "$SDKROOT" ]; then
    echo 'import AppKit' > build/sdkcheck.swift
    if ! swiftc -typecheck build/sdkcheck.swift >/dev/null 2>&1; then
        SDKDIR="$(xcode-select -p 2>/dev/null)"
        [ -n "$DEVELOPER_DIR" ] && SDKDIR="$DEVELOPER_DIR"
        for sdk in $(ls -d "$SDKDIR"/SDKs/MacOSX[0-9]*.sdk "$SDKDIR"/Platforms/MacOSX.platform/Developer/SDKs/MacOSX[0-9]*.sdk 2>/dev/null \
                     | while read -r p; do echo "$(basename "$p") $p"; done | sort -rV | cut -d' ' -f2-); do
            if SDKROOT="$sdk" swiftc -typecheck build/sdkcheck.swift >/dev/null 2>&1; then
                export SDKROOT="$sdk"; echo "SDK: $sdk"; break
            fi
        done
    fi
    rm -f build/sdkcheck.swift
fi

echo "コンパイル中…"
swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" \
    -o build/ShotLog Sources/*.swift

# デスクトップ上だと Finder が属性を付けて署名に失敗することがあるので、一時フォルダで組み立てて署名する
STAGE="$(mktemp -d)/ShotLog.app"
mkdir -p "$STAGE/Contents/MacOS"
cp build/ShotLog "$STAGE/Contents/MacOS/ShotLog"
cp Info.plist "$STAGE/Contents/Info.plist"

# アイコン（assets/icon.png から作る。絵を変えたいときは scripts/make-icon.swift を直して作り直す）
mkdir -p "$STAGE/Contents/Resources"
ICONSET="$(dirname "$STAGE")/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
    sips -z $s $s assets/icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d assets/icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$STAGE/Contents/Resources/AppIcon.icns"
# メニューバー用（絵そのまま・カラー）。周りの透明な余白を落としてから 18pt 分に縮める
sips --cropToHeightWidth 824 824 assets/icon.png --out "$(dirname "$STAGE")/menu-src.png" >/dev/null
sips -z 36 36 "$(dirname "$STAGE")/menu-src.png" --out "$STAGE/Contents/Resources/MenuIcon@2x.png" >/dev/null
sips -z 18 18 "$(dirname "$STAGE")/menu-src.png" --out "$STAGE/Contents/Resources/MenuIcon.png" >/dev/null
rm -rf "$ICONSET"

# 署名
if [ -z "$SIGN_IDENTITY" ]; then
    SIGN_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)
fi
[ -z "$SIGN_IDENTITY" ] && SIGN_IDENTITY="-"
xattr -cr "$STAGE"
codesign --force --sign "$SIGN_IDENTITY" "$STAGE"
echo "署名: $SIGN_IDENTITY"

rm -rf "$APP"
ditto "$STAGE" "$APP"
echo "OK: $APP"

if [ "$1" = "--install" ]; then
    pkill -x ShotLog 2>/dev/null && sleep 0.5 || true
    rm -rf /Applications/ShotLog.app   # 上書きせず作り直す（署名の食い違いで起動できなくなるのを防ぐ）
    ditto "$STAGE" /Applications/ShotLog.app
    echo "インストール: /Applications/ShotLog.app"
fi
rm -rf "$(dirname "$STAGE")"
