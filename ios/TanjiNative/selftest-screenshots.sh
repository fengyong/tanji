#!/bin/bash
# 探记 iOS 自测脚本：多机型 × 浅色/深色 × 默认/AX5 字号 截图
#
# 档位说明：AX5 = accessibility-extra-extra-extra-large（系统「文字大小」最高档，310%）。
# 溢出是否可接受由 UITests/TanjiAXOverflowProbe.swift 量，不是靠肉眼看截图。
set -e

APP=$(find ~/Library/Developer/Xcode/DerivedData/TanjiNative-*/Build/Products/Debug-iphonesimulator -maxdepth 1 -name "TanjiNative.app" | head -1)
BUNDLE=com.ord.tanji.app
OUT="$(cd "$(dirname "$0")" && pwd)/screenshots"   # 脚本所在目录下的 screenshots/，不依赖本机绝对路径
mkdir -p "$OUT"

if [ -z "$APP" ]; then echo "找不到 TanjiNative.app"; exit 1; fi
echo "App: $APP"

udid_of() {
  xcrun simctl list devices | grep -E "    $1 \(" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'
}

shoot() {  # $1=udid $2=文件名
  sleep 3.0
  xcrun simctl io "$1" screenshot --type=png "$OUT/$2.png" >/dev/null 2>&1
  echo "  📸 $2.png"
}

for DEV in Tanji-13mini Tanji-13 Tanji-18Pro; do
  U=$(udid_of "$DEV")
  echo "── $DEV ($U)"
  xcrun simctl boot "$U" 2>/dev/null || true
  xcrun simctl bootstatus "$U" -b >/dev/null 2>&1 || true
  xcrun simctl install "$U" "$APP"
  # 首次安装后 App 要建库 + 灌种子数据，不等够会拍到「正在载入探记」。
  sleep 6

  # 浅色 + 默认字号：五个标签页
  xcrun simctl ui "$U" appearance light
  xcrun simctl ui "$U" content_size large
  for T in 0 1 2 3 4; do
    xcrun simctl terminate "$U" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$U" "$BUNDLE" -tanji-reset -tanji-tab "$T" >/dev/null
    shoot "$U" "${DEV}-light-tab${T}"
  done

  # 深色 + 默认字号：首页与订单页
  xcrun simctl ui "$U" appearance dark
  for T in 0 2; do
    xcrun simctl terminate "$U" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$U" "$BUNDLE" -tanji-reset -tanji-tab "$T" >/dev/null
    shoot "$U" "${DEV}-dark-tab${T}"
  done

  # 玻璃浮层：提示条（浅色 / 深色各一张）
  # 提示条只存活 2.4 秒，所以这里不等 2.2 秒，改 1.6 秒抓拍。
  for APPEAR in light dark; do
    xcrun simctl ui "$U" appearance "$APPEAR"
    xcrun simctl terminate "$U" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$U" "$BUNDLE" -tanji-reset -tanji-tab 0 -tanji-toast >/dev/null
    sleep 2.0
    xcrun simctl io "$U" screenshot --type=png "$OUT/${DEV}-${APPEAR}-toast.png" >/dev/null 2>&1
    echo "  📸 ${DEV}-${APPEAR}-toast.png"
  done

  # 玻璃对照：提示条不带品牌墨绿着色，露出系统玻璃原色。
  # 正式样式的墨绿 tint 不透明度 0.88，静态截图里看不出玻璃与实色胶囊的区别；
  # 这张用来确认 glassEffect 真的在渲染（透底 + 边缘折射）。
  for APPEAR in light dark; do
    xcrun simctl ui "$U" appearance "$APPEAR"
    xcrun simctl terminate "$U" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$U" "$BUNDLE" -tanji-reset -tanji-tab 0 -tanji-toast-clear >/dev/null
    sleep 2.0
    xcrun simctl io "$U" screenshot --type=png "$OUT/${DEV}-${APPEAR}-toast-clear.png" >/dev/null 2>&1
    echo "  📸 ${DEV}-${APPEAR}-toast-clear.png"
  done

  # 深色下的表单输入控件：原提交锁浅色就是为了躲「深色下白字看不见」，
  # 纸面翻转后必须实测输入框文字是否可读。
  xcrun simctl ui "$U" appearance dark
  xcrun simctl terminate "$U" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$U" "$BUNDLE" -tanji-reset -tanji-tab 0 -tanji-form >/dev/null
  sleep 3
  xcrun simctl io "$U" screenshot --type=png "$OUT/${DEV}-dark-form.png" >/dev/null 2>&1
  echo "  📸 ${DEV}-dark-form.png"

  # 浅色 + AX5 特大字号（HIG 要求的最高档，310%）：首页与订单页
  xcrun simctl ui "$U" appearance light
  xcrun simctl ui "$U" content_size accessibility-extra-extra-extra-large
  for T in 0 2; do
    xcrun simctl terminate "$U" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$U" "$BUNDLE" -tanji-reset -tanji-tab "$T" >/dev/null
    shoot "$U" "${DEV}-ax5-tab${T}"
  done
  xcrun simctl ui "$U" content_size large
done

echo "完成，截图在 $OUT"
