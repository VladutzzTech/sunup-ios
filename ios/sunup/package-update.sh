#!/bin/sh
# Packs a Sunup.app signed for its devices, so that iOS can install it as an update from inside Sunup.
#
#   package-update.sh <Sunup.app> <https address of the folder> <output folder>
#
# Upload what it writes to that address: the IPA, manifest.plist (for iOS) and source.json (for Sunup). The app
# has to be built with UPDATE_FEED=<address>/source.json. The IPA names its developer and devices, so keep the
# address private.
set -eu
[ $# = 3 ] || { sed -n '2,9p' "$0" >&2; exit 2; }
app=$1 base=${2%/} out=$3
case $base in https://*) ;; *) echo "error: iOS needs an https address" >&2; exit 1 ;; esac
info() { plutil -extract "$1" raw "$app/Info.plist"; }

codesign --verify --strict "$app"
[ -f "$app/embedded.mobileprovision" ] || { echo "error: $app isn't signed for any device" >&2; exit 1; }
[ "$(info UpdateFeed)" = "$base/source.json" ] || {
    echo "error: this app looks for updates at '$(info UpdateFeed)', not $base/source.json" >&2; exit 1; }
id=$(info CFBundleIdentifier) version=$(info CFBundleShortVersionString) build=$(info CFBundleVersion)

mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/Payload"
cp -cR "$app" "$work/Payload/"
ipa="Sunup-$build.ipa"
(cd "$work" && zip -qry "$ipa" Payload)
mv "$work/$ipa" "$out/$ipa"

cat >"$out/manifest.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>items</key><array><dict>
<key>assets</key><array><dict>
<key>kind</key><string>software-package</string><key>url</key><string>$base/$ipa</string>
</dict></array>
<key>metadata</key><dict>
<key>bundle-identifier</key><string>$id</string><key>bundle-version</key><string>$build</string>
<key>kind</key><string>software</string><key>title</key><string>Sunup</string>
</dict></dict></array></dict></plist>
EOF
plutil -lint -s "$out/manifest.plist"

cat >"$out/source.json" <<EOF
{ "name": "Sunup", "apps": [{ "name": "Sunup", "bundleIdentifier": "$id", "versions": [{
  "version": "$version", "buildVersion": "$build", "minOSVersion": "$(info MinimumOSVersion)",
  "downloadURL": "$base/$ipa", "manifestURL": "$base/manifest.plist" }] }] }
EOF
echo "$out"
