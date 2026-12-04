#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
BUILD_CONFIGURATION=debug
PACKAGE_SIGNER=${HEYHELPII_SIGNING_IDENTITY:-}
ALLOW_ADHOC=false
for argument in "$@"; do
  case "$argument" in
    debug|release) BUILD_CONFIGURATION=$argument ;;
    --adhoc-development) ALLOW_ADHOC=true ;;
    *) printf 'Unknown packaging argument: %s\n' "$argument" >&2; exit 2 ;;
  esac
done
if [ "$ALLOW_ADHOC" = true ]; then
  PACKAGE_SIGNER=-
elif [ -z "$PACKAGE_SIGNER" ] || [ "$PACKAGE_SIGNER" = - ]; then
  printf '%s\n' 'Packaging requires HEYHELPII_SIGNING_IDENTITY set to a stable code-signing identity.' 'See README.md, "Build the app". No app bundle was changed. Use scripts/test.sh for tests.' >&2
  exit 2
fi
swift build -c "$BUILD_CONFIGURATION" --jobs 4
BIN_PATH=$(swift build -c "$BUILD_CONFIGURATION" --show-bin-path)
mkdir -p "$PWD/build"
PACKAGE_ROOT=$(mktemp -d "$PWD/build/.HeyHelpii-package.XXXXXX")
trap 'rm -rf "$PACKAGE_ROOT"' EXIT
APP="$PACKAGE_ROOT/HeyHelpii.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH/HeyHelpii" "$APP/Contents/MacOS/HeyHelpii"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Bundled skills, when there are any. With none the folder is left empty.
mkdir -p "$APP/Contents/Resources/Skills"
for skill in Resources/BundledSkills/*/; do
  if [ -d "$skill" ]; then cp -R "$skill" "$APP/Contents/Resources/Skills/$(basename "$skill")"; fi
done
# The drawing fonts and their licence texts.
for asset in Resources/Fonts/*; do
  if [ ! -f "$asset" ]; then continue; fi
  case "$asset" in
    *.ttf|*.txt) cp "$asset" "$APP/Contents/Resources/" ;;
  esac
done
# Sound effects are optional: put .wav files in Resources/Sounds and they are bundled. Without them the app is silent.
if [ -d Resources/Sounds ]; then
  for asset in Resources/Sounds/*; do
    if [ ! -f "$asset" ]; then continue; fi
    case "$asset" in
      *.wav) cp "$asset" "$APP/Contents/Resources/" ;;
    esac
  done
fi
cp Resources/Brand/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign "$PACKAGE_SIGNER" --identifier com.devfamz.helpii "$APP"
codesign --verify --deep --strict "$APP"
PACKAGE_REQUIREMENT=$(codesign -d -r- "$APP" 2>&1)
if [ "$ALLOW_ADHOC" = false ]; then
  case "$PACKAGE_REQUIREMENT" in
    *'cdhash H'*) printf '%s\n' 'Candidate has a hash-only identity; refusing to replace the existing app.' >&2; exit 2 ;;
  esac
fi
DESTINATION="$PWD/build/HeyHelpii.app"
PREVIOUS="$PWD/build/HeyHelpii-previous-$(date +%Y%m%d-%H%M%S)-$$.app"
if [ -d "$DESTINATION" ]; then mv "$DESTINATION" "$PREVIOUS"; fi
if ! mv "$APP" "$DESTINATION"; then
  if [ -d "$PREVIOUS" ]; then mv "$PREVIOUS" "$DESTINATION"; fi
  exit 1
fi
printf '%s\n' "$PACKAGE_REQUIREMENT" > "$PWD/build/signing-requirement.txt"
printf '%s\n' "$DESTINATION"
