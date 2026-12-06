#!/usr/bin/env bash
# Build an UNSIGNED iPhoneOS .ipa on a headless macOS host (e.g. GitHub Actions).
#
# Same engine seam, data staging and Info.plist work as build-ios-device.sh, but
# without a provisioning profile or an identity: the bundle is stripped of any
# signature and packaged by package-ios-ipa.sh, exactly like the public unsigned
# preview. The installer (Sideloadly/ESign/LiveContainer/SideStore) signs it with
# its own certificate.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENGINE_DIR="$ROOT_DIR/engines/akhenaten"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/build/ios-unsigned}"
BUILD_CONFIG="${IOS_BUILD_CONFIG:-RelWithDebInfo}"
DEPLOYMENT_TARGET="${IOS_DEPLOYMENT_TARGET:-15.0}"
ARCHS="${IOS_ARCHS:-arm64}"
BUNDLE_ID="${IOS_BUNDLE_ID:-com.chrissotraidis.emeraldtablet}"
DISPLAY_NAME="${IOS_DISPLAY_NAME:-Emerald Tablet}"
LOG_PATH="${BUILD_LOG:-$BUILD_DIR/build.log}"
ICON_SOURCE="$ROOT_DIR/assets/ios/AppIcon.png"
ICON_DEST="$ENGINE_DIR/res/ios/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

if [[ ! -f "$ENGINE_DIR/CMakeLists.txt" ]]; then
    echo "Akhenaten submodule is missing. Run: git submodule update --init engines/akhenaten" >&2
    exit 1
fi

"$ROOT_DIR/scripts/apply-patches.sh"

if [[ ! -f "$ICON_SOURCE" ]]; then
    echo "Missing iOS app icon: $ICON_SOURCE" >&2
    exit 1
fi
if [[ "$(sips -g pixelWidth -g pixelHeight "$ICON_SOURCE" 2>/dev/null | awk '/pixelWidth:/{w=$2} /pixelHeight:/{h=$2} END{print w "x" h}')" != "1024x1024" ]]; then
    echo "iOS app icon must be 1024x1024." >&2
    exit 1
fi
if sips -g hasAlpha "$ICON_SOURCE" 2>/dev/null | grep -q 'yes'; then
    echo "iOS app icon must be opaque." >&2
    exit 1
fi
mkdir -p "$(dirname "$ICON_DEST")"
cp -f "$ICON_SOURCE" "$ICON_DEST"

if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    echo "iPhoneOS SDK is not available. Install Xcode and its iOS platform." >&2
    exit 1
fi

mkdir -p "$BUILD_DIR"
: > "$LOG_PATH"
SDL_SOURCE_DIR="$("$ROOT_DIR/scripts/fetch-scene-sdl.sh")"

{
    cmake -S "$ENGINE_DIR" -B "$BUILD_DIR" \
        -G Xcode \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_SYSROOT=iphoneos \
        -DFETCHCONTENT_SOURCE_DIR_SDL2="$SDL_SOURCE_DIR" \
        -DCMAKE_OSX_ARCHITECTURES="$ARCHS" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
        -DCMAKE_BUILD_TYPE="$BUILD_CONFIG" \
        -DOPTION_ENABLE_TRACY=OFF \
        -DOPTION_ENABLE_VIDEO_RECORDING=OFF \
        -DOPTION_ENABLE_INNOEXTRACT=OFF

    cmake --build "$BUILD_DIR" --config "$BUILD_CONFIG" \
        --target akhenaten --parallel
} 2>&1 | tee -a "$LOG_PATH"

APP_DIR="$BUILD_DIR/${BUILD_CONFIG}-iphoneos/akhenaten.app"
if [[ ! -d "$APP_DIR" ]]; then
    echo "Expected device app bundle was not produced: $APP_DIR" >&2
    exit 1
fi

# Engine-owned data ships in the app. Original Pharaoh/Cleopatra data is never
# copied here; users import their own folder at runtime.
ENGINE_DATA_DIR="$ENGINE_DIR/data"
mkdir -p "$APP_DIR/Data/maps"
cp -f "$ENGINE_DATA_DIR"/pharaoh_custom_pack.sgx \
      "$ENGINE_DATA_DIR"/pharaoh_fonts_pack.sgx \
      "$ENGINE_DATA_DIR"/pharaoh_houses_pack.sgx \
      "$ENGINE_DATA_DIR"/neucha.ttf \
      "$ENGINE_DATA_DIR"/default.map "$APP_DIR/Data/"
cp -R "$ENGINE_DATA_DIR/maps/." "$APP_DIR/Data/maps/"

plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$APP_DIR/Info.plist"
plutil -replace CFBundleDisplayName -string "$DISPLAY_NAME" "$APP_DIR/Info.plist"
plutil -replace UIFileSharingEnabled -bool true "$APP_DIR/Info.plist"
plutil -replace LSSupportsOpeningDocumentsInPlace -bool true "$APP_DIR/Info.plist"

# No profile, no identity: strip whatever the toolchain embedded so the
# installer signs a clean bundle.
codesign --remove-signature "$APP_DIR" 2>/dev/null || true
rm -rf "$APP_DIR/_CodeSignature"
rm -f "$APP_DIR/embedded.mobileprovision"

if grep -E "was built for newer iOS version|built for newer iOS version|was built for newer 'iOS'" "$LOG_PATH" >/dev/null; then
    echo "iOS build failed: dependency objects were built for a newer iOS than $DEPLOYMENT_TARGET" >&2
    exit 1
fi
if ! vtool -show-build "$APP_DIR/akhenaten" | grep -Eq '^[[:space:]]*platform IOS$'; then
    echo "Device build failed: executable is not an iPhoneOS binary." >&2
    exit 1
fi

echo "Built unsigned $APP_DIR"

# package-ios-ipa.sh runs the bundle audit, strips version/profile leftovers and
# writes build/release/EmeraldTablet-iOS-<sha>.ipa
"$ROOT_DIR/scripts/package-ios-ipa.sh" "$APP_DIR"