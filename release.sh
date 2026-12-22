#!/bin/sh
# リリース用の zip を作る
#   ./release.sh 1.2.0
#     1. Info.plist のバージョンを 1.2.0 にする
#     2. ビルドして build/ShotLog-1.2.0.zip を作る
#   そのあと GitHub で「v1.2.0」というタグのリリースを作り、この zip を添付すると、
#   インストール済みの ShotLog が「新しい版があります」と知らせて入れ替えられるようになる。
#
# 注意: アプリは「今のアプリと同じ開発者の証明書で署名された版」しか受け入れない。
#       必ず同じ証明書（Apple Development など）があるこの Mac で作ること。
set -e
cd "$(dirname "$0")"

VER="$1"
case "$VER" in
    [0-9]*.[0-9]*) ;;
    *) echo "使い方: ./release.sh 1.2.0"; exit 1 ;;
esac

PB=/usr/libexec/PlistBuddy
BUILD=$($PB -c "Print :CFBundleVersion" Info.plist)
$PB -c "Set :CFBundleShortVersionString $VER" Info.plist
$PB -c "Set :CFBundleVersion $((BUILD + 1))" Info.plist

./build.sh

if codesign -dv build/ShotLog.app 2>&1 | grep -q 'TeamIdentifier=not set'; then
    echo "注意: 開発者の証明書で署名されていません。この zip では自動アップデートできません。" >&2
fi

ZIP="build/ShotLog-$VER.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/ShotLog.app "$ZIP"
echo
echo "できました: $ZIP"
echo "次の手順:"
echo "  git commit -am \"v$VER\" && git tag v$VER && git push && git push origin v$VER"
echo "  GitHub の Releases → v$VER のリリースを作り、$ZIP を添付する"
