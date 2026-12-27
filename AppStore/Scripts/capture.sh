#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# != 2 || "$1" == "$2" ]]; then
    echo "Usage: $0 IPHONE_UDID IPAD_UDID (two booted, dedicated simulators)" >&2
    exit 2
fi
app=${DEMO_APP:-$(AppStore/Scripts/build-demo.sh)}
bid=it.brancatelli.openbook.mobile.storeproofs
[[ $(plutil -extract CFBundleIdentifier raw "$app/Info.plist") == "$bid" ]]
mkdir -p .build/appstore
run=$(mktemp -d .build/appstore/run-XXXXXXXX)
python3 -m http.server 46873 --bind 127.0.0.1 --directory AppStore/Demo/Assets >"$run/server.log" 2>&1 &
server=$!
device=
cleanup() {
    if [[ -n "$device" ]]; then
        xcrun simctl status_bar "$device" clear || true
        xcrun simctl uninstall "$device" "$bid" || true
    fi
    kill "$server" 2>/dev/null || true
}
trap cleanup EXIT
sleep 1
kill -0 "$server"
capture() {
    local id=$1 kind=$2 locale lang scene folder
    shift 2
    xcrun simctl install "$id" "$app"
    device=$id
    xcrun simctl status_bar "$id" override --time 09:41 --wifiBars 3 --cellularMode active \
        --cellularBars 4 --batteryState discharging --batteryLevel 100
    for locale in it_IT en_US fi_FI; do
        lang=${locale%_*}
        folder="$run/Captures/$kind/$lang"
        mkdir -p "$folder"
        for scene in "$@"; do
            local mode=-day
            if [[ "$scene" == thread || "$scene" == chat ]]; then mode=-night; fi
            xcrun simctl launch --terminate-running-process "$id" "$bid" \
                -AppleLanguages "($lang)" -AppleLocale "$locale" "-$lang" "-$scene" "$mode"
            sleep 4
            xcrun simctl io "$id" screenshot "$folder/$scene.png"
        done
    done
    xcrun simctl status_bar "$id" clear
    xcrun simctl uninstall "$id" "$bid"
    device=
}
capture "$1" iPhone feed thread compose profile chat saved
capture "$2" iPad compose
AppStore/Scripts/render.sh "$run/Captures" "$run/Screenshots"
echo "Inspect captures and screenshots in $run"
