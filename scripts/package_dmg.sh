#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/axis-meeting.app"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "[1/4] 未检测到 $APP_BUNDLE，正在自动执行 Release 打包..."
  "$ROOT_DIR/scripts/bundle_app.sh" Release
else
  echo "[1/4] 使用已构建应用：$APP_BUNDLE"
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT_DIR/Info.plist" 2>/dev/null || echo "1.0.0")"
DMG_PATH="$DIST_DIR/axis-meeting-v${VERSION}-macOS-arm64.dmg"
ZIP_PATH="$DIST_DIR/axis-meeting-v${VERSION}-macOS-arm64.zip"

STAGE_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

echo "[2/4] 准备 DMG 挂载目录..."
ditto "$APP_BUNDLE" "$STAGE_DIR/axis-meeting.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/安装说明.txt" <<'EOF'
axis-meeting 安装说明
=====================

1. 拖拽安装：
   将左侧的 axis-meeting.app 拖入右侧 Applications（应用程序）文件夹即可完成安装。

2. 首次打开若提示“已损坏”或“无法验证开发者”（Gatekeeper 拦截）：
   这是未公证开源原生应用的正常系统拦截，请在终端执行以下命令解除隔离属性：
   xattr -cr /Applications/axis-meeting.app

   或者直接运行项目一键安装脚本（自动清理隔离属性并校验签名）：
   ./scripts/install.sh

3. 从旧版 MeetingAgent 升级：
   首次启动 axis-meeting 时会自动无损迁移原有会议数据库、录音文件与 API 配置。
EOF

echo "[3/4] 生成标准拖拽安装 DMG：$DMG_PATH"
rm -f "$DMG_PATH"
hdiutil create \
  -volname "axis-meeting" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "[4/4] 生成免镜像压缩包 ZIP：$ZIP_PATH"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "✅ 打包完成："
echo "  - DMG: $DMG_PATH"
echo "  - ZIP: $ZIP_PATH"
