#!/bin/bash
set -euo pipefail

work=$(mktemp -d)
stage="$work/stage"
mkdir "$stage"
cp LICENSE "$stage/"
cp "$(find "$1/SourcePackages/artifacts" -path '*/Sparkle/LICENSE' -print -quit)" "$stage/Sparkle-LICENSE"
ditto "$1/Build/Products/Release/Wattch.app" "$stage/Wattch.app"
ln -s /Applications "$stage/Applications"
image=Wattch-test-universal.dmg
hdiutil create -srcfolder "$stage" -volname Wattch -fs HFS+ -format UDZO "$image"
hdiutil verify "$image"
mount="$work/check-volume"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$image"
trap 'hdiutil detach "$mount"' EXIT
test "$(readlink "$mount/Applications")" = /Applications
app="$mount/Wattch.app"
widget="$app/Contents/PlugIns/WattchWidget.appex"
for bundle in "$widget" "$app"; do
    codesign --verify --deep --strict --verbose=2 "$bundle"
    plist="$bundle/Contents/Info.plist"
    plutil -lint "$plist"
    plutil -extract CFBundleIdentifier raw "$plist"
    exe="$bundle/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
    archs=$(lipo -archs "$exe")
    [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
done
test "$(plutil -extract SUPublicEDKey raw "$plist")" = 'S224JOinIayk/jk5TO3klM0/zvyMNkw9+fOlLqEVoGQ='
test "$(plutil -extract SURequireSignedFeed raw "$plist")" = true
test "$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$plist")" = true
plutil -extract SUFeedURL raw "$plist"
plutil -extract WattchVersion raw "$plist"
ditto "$app" "$work/Wattch.app"
hdiutil detach "$mount"
trap - EXIT
"$work/Wattch.app/Contents/MacOS/Wattch" &
pid=$!
sleep 10
ps -p "$pid" -o pid,etime,rss,comm
lsof -p "$pid" | grep Sparkle.framework
kill "$pid"
shasum -a 256 "$image"
