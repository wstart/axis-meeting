#!/usr/bin/env bash
set -euo pipefail

REPO="wstart/axis-meeting"
TARGET_APP="/Applications/axis-meeting.app"
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
else
  SCRIPT_DIR="$PWD"
fi

TMP_DIR=""
cleanup() {
  if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

SOURCE_APP=""

# 模式 1：优先检测本地已有 .app（同目录、当前目录或项目 dist/ 目录）
for candidate in \
  "$SCRIPT_DIR/axis-meeting.app" \
  "$PWD/axis-meeting.app" \
  "$SCRIPT_DIR/../dist/axis-meeting.app" \
  "$PWD/dist/axis-meeting.app"; do
  if [[ -d "$candidate" ]]; then
    SOURCE_APP="$candidate"
    echo "[1/4] 检测到本地应用包，将直接本地安装：$SOURCE_APP"
    break
  fi
done

# 模式 2：未找到本地包，从 GitHub 最新 Release 下载
if [[ -z "$SOURCE_APP" ]]; then
  echo "[1/4] 未检测到本地 dist/axis-meeting.app，正在查询 GitHub 最新 Release (${REPO})..."
  RELEASE_JSON="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest")"
  DOWNLOAD_URL="$(printf '%s\n' "$RELEASE_JSON" | grep -Eo 'https://[^"]+axis-meeting-[^"]*-macOS-arm64\.zip' | head -n 1 || true)"

  if [[ -z "$DOWNLOAD_URL" ]]; then
    echo "错误：未在 GitHub 最新 Release 中找到 axis-meeting-*-macOS-arm64.zip 资产。" >&2
    exit 1
  fi

  TMP_DIR="$(mktemp -d)"
  ZIP_FILE="$TMP_DIR/axis-meeting.zip"
  EXTRACT_DIR="$TMP_DIR/extracted"
  mkdir -p "$EXTRACT_DIR"

  echo "[1/4] 正在下载：$DOWNLOAD_URL"
  curl -fL --progress-bar "$DOWNLOAD_URL" -o "$ZIP_FILE"

  echo "[1/4] 正在解压安装包..."
  ditto -x -k "$ZIP_FILE" "$EXTRACT_DIR"

  SOURCE_APP="$(find "$EXTRACT_DIR" -maxdepth 2 -name "axis-meeting.app" -type d | head -n 1 || true)"
  if [[ -z "$SOURCE_APP" || ! -d "$SOURCE_APP" ]]; then
    echo "错误：解压后未找到 axis-meeting.app。" >&2
    exit 1
  fi
fi

echo "[2/4] 拷贝到 ${TARGET_APP}..."
pkill -x axis-meeting 2>/dev/null || pkill -x MeetingAgent 2>/dev/null || true
if [[ -w "/Applications" ]]; then
  rm -rf "$TARGET_APP"
  ditto "$SOURCE_APP" "$TARGET_APP"
else
  echo "需要管理员权限写入 /Applications："
  sudo rm -rf "$TARGET_APP"
  sudo ditto "$SOURCE_APP" "$TARGET_APP"
fi

echo "[3/4] 移除 Gatekeeper 隔离标记并校验签名..."
if [[ -w "$TARGET_APP" ]]; then
  chmod -R u+w "$TARGET_APP" 2>/dev/null || true
  xattr -cr "$TARGET_APP"
  codesign --verify --deep --strict "$TARGET_APP" 2>/dev/null || codesign --force --deep --sign - "$TARGET_APP"
else
  sudo chmod -R u+w "$TARGET_APP" 2>/dev/null || true
  sudo xattr -cr "$TARGET_APP"
  sudo codesign --verify --deep --strict "$TARGET_APP" 2>/dev/null || sudo codesign --force --deep --sign - "$TARGET_APP"
fi

echo "[4/4] 启动 axis-meeting..."
open "$TARGET_APP"
echo "✅ axis-meeting 已安装并启动！"
