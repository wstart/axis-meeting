#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED_DIR="$ROOT_DIR/DerivedData"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/axis-meeting.app"
CONFIG="${1:-Debug}"

BACKUP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$BACKUP_DIR"
}
trap cleanup EXIT

BACKED_UP_MLX_BUNDLE=""
if xcrun metal -v >/dev/null 2>&1; then
  echo "[1/3] 使用 xcodebuild 编译 axis-meeting (${CONFIG}，自动编译 MLX Metal Shaders)..."
  xcodebuild \
    -scheme axis-meeting \
    -destination 'platform=macOS,arch=arm64' \
    -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED_DIR" \
    -skipMacroValidation \
    build
  PRODUCTS_DIR="$DERIVED_DIR/Build/Products/$CONFIG"
else
  echo "[1/3] 未检测到 Metal Toolchain (xcrun metal)，使用 swift build --build-system native 降级编译 (${CONFIG}) 并复用预编译 MLX Metal Bundle..."
  for candidate in \
    "$APP_BUNDLE/Contents/Resources/mlx-swift_Cmlx.bundle" \
    "$DERIVED_DIR/Build/Products/$CONFIG/mlx-swift_Cmlx.bundle" \
    "$DERIVED_DIR/Build/Products/Release/mlx-swift_Cmlx.bundle"; do
    if [[ -f "$candidate/Contents/Resources/default.metallib" || -f "$candidate/default.metallib" ]]; then
      cp -R "$candidate" "$BACKUP_DIR/mlx-swift_Cmlx.bundle"
      BACKED_UP_MLX_BUNDLE="$BACKUP_DIR/mlx-swift_Cmlx.bundle"
      echo "已备份预编译 MLX Metal Bundle：$candidate"
      break
    fi
  done

  if [[ -z "$BACKED_UP_MLX_BUNDLE" ]]; then
    echo "警告：未找到可复用的 mlx-swift_Cmlx.bundle，MLX GPU 推理可能受影响。" >&2
  fi

  SWIFT_CONFIG="$(echo "$CONFIG" | tr '[:upper:]' '[:lower:]')"
  (
    cd "$ROOT_DIR"
    swift build --build-system native -c "$SWIFT_CONFIG"
  )
  PRODUCTS_DIR="$(cd "$ROOT_DIR" && swift build --build-system native -c "$SWIFT_CONFIG" --show-bin-path)"
fi

BIN_PATH="$PRODUCTS_DIR/axis-meeting"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "错误：未找到编译产物 $BIN_PATH" >&2
  exit 1
fi

echo "[2/3] 组装原生 macOS .app Bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Frameworks"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/axis-meeting"
cp "$ROOT_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Assets/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

install_bundle() {
  local src_bundle="$1"
  local dest_parent="$2"
  local bundle_name
  bundle_name="$(basename "$src_bundle")"
  local dest_bundle="$dest_parent/$bundle_name"
  rm -rf "$dest_bundle"

  if [[ -f "$src_bundle/Contents/Info.plist" ]]; then
    cp -R "$src_bundle" "$dest_bundle"
    return 0
  fi

  # swift build 产物为扁平 .bundle，需包装为包含 Contents/Info.plist 的标准 macOS Bundle 以通过 codesign --deep 校验
  local bundle_stem="${bundle_name%.bundle}"
  local bundle_id
  bundle_id="com.axis.meeting.resource.$(echo "$bundle_stem" | tr -cs 'A-Za-z0-9.-' '-' | sed 's/^-//;s/-$//')"
  mkdir -p "$dest_bundle/Contents/Resources"
  cp -R "$src_bundle"/. "$dest_bundle/Contents/Resources/"
  cat > "$dest_bundle/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleIdentifier</key>
	<string>${bundle_id}</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>${bundle_stem}</string>
	<key>CFBundlePackageType</key>
	<string>BNDL</string>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>MacOSX</string>
	</array>
</dict>
</plist>
EOF
}

# 拷贝所有 SwiftPM / MLX Metal Shader 资源 Bundle（包含 mlx-swift_Cmlx.bundle 的 default.metallib）
for bundle in "$PRODUCTS_DIR"/*.bundle; do
  if [[ -e "$bundle" ]]; then
    install_bundle "$bundle" "$APP_BUNDLE/Contents/Resources"
    # MLX 运行时同时支持从可执行文件同目录查找资源 bundle
    install_bundle "$bundle" "$APP_BUNDLE/Contents/MacOS"
  fi
done

if [[ -n "$BACKED_UP_MLX_BUNDLE" && -d "$BACKED_UP_MLX_BUNDLE" ]]; then
  install_bundle "$BACKED_UP_MLX_BUNDLE" "$APP_BUNDLE/Contents/Resources"
  install_bundle "$BACKED_UP_MLX_BUNDLE" "$APP_BUNDLE/Contents/MacOS"
fi

# 拷贝动态库或 xcframework（如 NemoTextProcessing）
for fw in "$PRODUCTS_DIR"/*.framework "$PRODUCTS_DIR"/*.dylib; do
  if [[ -e "$fw" ]]; then
    cp -R "$fw" "$APP_BUNDLE/Contents/Frameworks/"
  fi
done

echo "[3/3] 执行 Ad-Hoc 本地签名..."
chmod -R u+w "$APP_BUNDLE"
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✅ 已生成原生离线应用：$APP_BUNDLE"
echo "启动方式：open \"$APP_BUNDLE\""
