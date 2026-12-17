#!/bin/sh
# ShotLog のアンインストーラ
#   ./uninstall.sh        … 確認しながら消す
#   ./uninstall.sh --yes  … 確認なしでアプリと設定を消す（ためたスクショは残す）
#   ./uninstall.sh --all  … ためたスクショも含めて全部消す（確認なし）
set -e

APP="/Applications/ShotLog.app"
BUNDLE_ID="io.github.goldxegg.ShotLog"
OLD_BUNDLE_ID="io.github.goldxegg.ShotDeck"   # 前の名前
DATA="$HOME/Library/Application Support/ShotLog"
OLD_DATA="$HOME/Library/Application Support/ShotDeck"

YES=0; ALL=0
case "$1" in
    --yes) YES=1 ;;
    --all) YES=1; ALL=1 ;;
esac

ask() {   # ask "質問" → y なら 0
    [ "$YES" = 1 ] && return 0
    printf '%s [y/N] ' "$1"
    read -r a
    [ "$a" = "y" ] || [ "$a" = "Y" ]
}

echo "ShotLog をアンインストールします。"
ask "続けますか？" || { echo "やめました。"; exit 0; }

# 1. ログイン時に起動を外す（アプリ自身にしか外せないので、消す前に頼む）
if [ -x "$APP/Contents/MacOS/ShotLog" ]; then
    "$APP/Contents/MacOS/ShotLog" --login off || true
fi

# 2. 終了させる
if pgrep -x ShotLog >/dev/null; then
    osascript -e 'tell application id "'"$BUNDLE_ID"'" to quit' >/dev/null 2>&1 || true
    sleep 1
    pkill -x ShotLog 2>/dev/null || true
fi

# 3. アプリ本体
if [ -d "$APP" ]; then
    rm -rf "${APP:?}"
    echo "削除: $APP"
fi

# 4. 設定（ショートカット・暗さなど）と、許可（デスクトップの読み取りなど）
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 && echo "削除: 設定 ($BUNDLE_ID)" || true
defaults delete "$OLD_BUNDLE_ID" >/dev/null 2>&1 && echo "削除: 前の名前の設定 ($OLD_BUNDLE_ID)" || true
tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1 || true

# 5. ためたスクショ（元のスクショはデスクトップなどにそのまま残っています）
if [ -d "$DATA" ] || [ -d "$OLD_DATA" ]; then
    COUNT=$(find "$DATA" "$OLD_DATA" -type f 2>/dev/null | wc -l | tr -d ' ')
    if [ "$ALL" = 1 ] || { [ "$YES" = 0 ] && ask "ためたスクショ ${COUNT}枚 も削除しますか？（元のスクショは消えません）"; }; then
        rm -rf "${DATA:?}" "${OLD_DATA:?}"
        echo "削除: $DATA"
    else
        echo "残しました: $DATA"
    fi
fi

echo "アンインストールしました。"
