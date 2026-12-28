#!/bin/bash
# Build a signed APK with the Android SDK and JDK. Keep the same external key for updates.
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
if [[ -z "${ANDROID_HOME:-}${ANDROID_SDK_ROOT:-}" && ! -d "$sdk" ]]; then sdk="$HOME/Library/Android"; fi
tools="$sdk/build-tools/${BUILD_TOOLS:-36.1.0}"
platform="$sdk/platforms/android-37.0/android.jar"
if [[ ! -f "$platform" ]]; then platform="$sdk/platforms/android-37/android.jar"; fi
keys="${DEEPAL_KEYS:-$HOME/.config/my-deepal}"
for required in "$tools/aapt2" "$tools/d8" "$tools/zipalign" "$tools/apksigner" "$platform" "$keys/release.jks" "$keys/password"; do
  [[ -r "$required" ]] || { echo "Missing $required. See docs/COMMUNITY.md." >&2; exit 1; }
done
out="$PWD/build"
mkdir -p "$out"
temp=$(mktemp -d "$out/work.XXXXXX")
trap 'rm -rf "$temp"' EXIT
mkdir -p "$temp/classes" "$temp/res/drawable-nodpi"
cp -R res/. "$temp/res/"
cp ../service/public/icon.png "$temp/res/drawable-nodpi/icon.png"
"$tools/aapt2" compile --dir "$temp/res" -o "$temp/res.zip"
mkdir "$temp/assets"
cp -R ../service/public/{car-top.png,s05} "$temp/assets/"
"$tools/aapt2" link -I "$platform" --java "$temp" --manifest AndroidManifest.xml -A "$temp/assets" -o "$temp/app.apk" "$temp/res.zip"
javac --release 11 -classpath "$platform" -d "$temp/classes" src/*.java "$temp"/com/acefina/mydeepal/community/R.java
"$tools/d8" --lib "$platform" --release --min-api 29 --output "$temp" "$temp"/classes/com/acefina/mydeepal/community/*.class
(cd "$temp" && zip -q app.apk classes.dex)
"$tools/zipalign" -f 4 "$temp/app.apk" "$temp/aligned.apk"
apk="$out/MyDeepal.apk"
"$tools/apksigner" sign --ks "$keys/release.jks" --ks-key-alias deepal --ks-pass "file:$keys/password" --out "$apk" "$temp/aligned.apk"
"$tools/apksigner" verify --verbose "$apk"
(cd "$out" && shasum -a 256 MyDeepal.apk | tee SHA256SUMS)
