#!/bin/sh
# Builds and signs Sunup for a real iPhone or iPad, and prints where the app is. See .github/README.md.
#
#   IDENTITY    the codesigning identity (its SHA-1 or name)      required
#   PROFILE     the path of the .mobileprovision                  required
#   BUNDLE_ID   the app's ID, which the profile must cover        required
#   CLIENT_ID   your own Azure app's client ID, for sign-in
#   FACTS       the tables for the Install game button (default: target/sunup-facts.zip, if it is there)
#   UPDATE_FEED the https address of this build's own update file, if iOS may install its updates
#   OUT_DIR     where the app goes, instead of ~/Library/Caches/Sunup
#   SKIP_ENGINE=1  reuses the engine built last time
set -eu
: "${IDENTITY:?the signing identity}" "${PROFILE:?the provisioning profile}" "${BUNDLE_ID:?the bundle ID}"

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
# Not in the repo: iCloud and Finder tag files in synced folders, and codesign refuses the tags.
out=${OUT_DIR:-"$HOME/Library/Caches/Sunup"}
app="$out/Sunup.app"

if [ -z "${SKIP_ENGINE:-}" ]; then
    (
        cd "$root"
        export IPHONEOS_DEPLOYMENT_TARGET=17.0 CARGO_INCREMENTAL=0
        cargo "+$(cat tools/ci/rust-version)" build --locked --profile fast -p horizon-ios \
            --target aarch64-apple-ios --target-dir "$root/target"
        # The mod converter, apart from the engine: the app uses it before the game loads.
        cargo "+$(cat tools/ci/rust-version)" build --locked --profile fast -p sunup-tools \
            --target aarch64-apple-ios --target-dir "$root/target/tools"
    )
fi

rm -rf "$app"
mkdir -p "$app/Frameworks"
cp "$here/app/Info.plist" "$app/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$app/Info.plist"
plutil -replace MicrosoftClientID -string "${CLIENT_ID:-}" "$app/Info.plist"
plutil -replace UpdateFeed -string "${UPDATE_FEED:-}" "$app/Info.plist"
[ -n "${CLIENT_ID:-}" ] || echo "warning: no CLIENT_ID, so this build can't sign in or start the game" >&2
cp "$PROFILE" "$app/embedded.mobileprovision"
# The font's licence has to travel with it.
cp "$here"/app/fonts/* "$app/"
facts=${FACTS:-"$root/target/sunup-facts.zip"}
if [ -f "$facts" ] || [ -n "${FACTS:-}" ]; then
    cp "$facts" "$app/facts.zip"
else
    echo "note: no $facts, so this build has no Install game button" >&2
fi

# The icon: actool compiles the one drawing into every size and adds its keys to the Info.plist.
icons="$out/Assets.xcassets"
mkdir -p "$icons/AppIcon.appiconset"
cp "$here/app/icon/AppIcon.png" "$icons/AppIcon.appiconset/"
echo '{"info":{"author":"xcode","version":1}}' >"$icons/Contents.json"
echo '{"images":[{"filename":"AppIcon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' \
    >"$icons/AppIcon.appiconset/Contents.json"
xcrun actool "$icons" --compile "$app" --platform iphoneos --minimum-deployment-target 17.0 \
    --app-icon AppIcon --target-device iphone --target-device ipad \
    --output-partial-info-plist "$out/icon.plist" >"$out/actool.log"
/usr/libexec/PlistBuddy -c "Merge $out/icon.plist" "$app/Info.plist"

cp -c "$root/target/aarch64-apple-ios/fast/libhorizon_ios.dylib" \
    "$root/target/tools/aarch64-apple-ios/fast/libsunup_tools.dylib" "$app/Frameworks/"
for library in libhorizon_ios libsunup_tools; do
    install_name_tool -id "@rpath/$library.dylib" "$app/Frameworks/$library.dylib"
done
# The game runs on the main thread, whose stack iOS makes 1 MiB unless the app asks for more.
xcrun --sdk iphoneos swiftc -parse-as-library -O -target arm64-apple-ios17.0 \
    "$here"/app/*.swift "$app"/Frameworks/*.dylib -o "$app/Sunup" \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks -Xlinker -stack_size -Xlinker 0x4000000

# The profile's entitlements, with a wildcard narrowed to this app.
security cms -D -i "$PROFILE" -o "$out/profile.plist"
plutil -extract Entitlements xml1 -o "$out/entitlements.plist" "$out/profile.plist"
team=$(plutil -extract TeamIdentifier.0 raw "$out/profile.plist")
plutil -replace application-identifier -string "$team.$BUNDLE_ID" "$out/entitlements.plist"
plutil -replace keychain-access-groups -json "[\"$team.$BUNDLE_ID\"]" "$out/entitlements.plist"
codesign --force --sign "$IDENTITY" "$app"/Frameworks/*.dylib
codesign --force --sign "$IDENTITY" --entitlements "$out/entitlements.plist" "$app"
codesign --verify --strict "$app"
echo "$app"
