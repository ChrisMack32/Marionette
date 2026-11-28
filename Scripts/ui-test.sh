#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Runs the UI tests on simulators that belong to this script and are made afresh for every run, so
# that no state from an earlier run, another test or someone's own use of a simulator decides the
# result. Only one run at a time: the simulators are this script's, and two runs load the Mac enough
# for tests to time out.
#
#   Scripts/ui-test.sh                          builds, then runs the suite on the iPhone and the iPad
#   Scripts/ui-test.sh iphone                   only the iPhone ("ipad" only the iPad)
#   Scripts/ui-test.sh --repeat 5               the whole matrix five times; any failure fails the run
#   Scripts/ui-test.sh --no-build ipad -only-testing:MarionetteUITests/SessionFlowTests
#   Scripts/ui-test.sh --pause-vms              stops UTM's running virtual machines for the run
#
#   Scripts/ui-test.sh iphone -- -only-testing:MarionetteUITests/SupportTests -test-iterations 5
#
# Arguments that start with "-" and are not the script's own go to xcodebuild, and so does all that
# follows "--". Results are kept in
# Artifacts/ui-tests/<device>/<time>.xcresult; open one in Xcode to see a failure's screenshots.
set -euo pipefail
cd "$(dirname "$0")/.."

# key | simulator this script creates | device type | runtime
MATRIX=(
    "iphone|Marionette UI Tests iPhone|com.apple.CoreSimulator.SimDeviceType.iPhone-17|com.apple.CoreSimulator.SimRuntime.iOS-27-0"
    "ipad|Marionette UI Tests iPad|com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB|com.apple.CoreSimulator.SimRuntime.iOS-27-0"
)
DERIVED="DerivedData"
RESULTS="Artifacts/ui-tests"

build=1
pause_vms=0
repeat=1
devices=()
passthrough=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-build) build=0 ;;
        --pause-vms) pause_vms=1 ;;
        --repeat) repeat="$2"; shift ;;
        iphone|ipad) devices+=("$1") ;;
        --) shift; passthrough+=("$@"); break ;;
        -*) passthrough+=("$1") ;;
        *) echo "error: unknown argument $1" >&2; exit 2 ;;
    esac
    shift
done
if [[ ${#devices[@]} -eq 0 ]]; then devices=(iphone ipad); fi

udid_named() {
    xcrun simctl list devices -j | /usr/bin/python3 -c '
import json, sys
for devices in json.load(sys.stdin)["devices"].values():
    for device in devices:
        if device["name"] == sys.argv[1] and device.get("isAvailable", True):
            print(device["udid"]); sys.exit(0)
sys.exit(1)' "$1"
}

# Waits, up to the given number of seconds, until this Mac's one-minute load is below one and a half
# times its number of cores. A simulator's first boot keeps it far above that for minutes, and UI
# tests then time out.
wait_until_quiet() {
    local limit="$1" cores load waited=0
    cores="$(sysctl -n hw.activecpu)"
    while :; do
        load="$(sysctl -n vm.loadavg | awk '{ print int($2) }')"
        if [[ "$load" -lt $((cores * 3 / 2)) ]]; then return 0; fi
        if [[ "$waited" -ge "$limit" ]]; then
            echo "warning: the load is still $load on $cores cores; running anyway" >&2
            return 0
        fi
        sleep 10
        waited=$((waited + 10))
    done
}

# The simulator a run uses is a clone of a template that has been through its first boot, so every
# run starts from the same state without paying for that boot. A freshly erased simulator spends its
# first minutes indexing and setting itself up.
fresh_simulator() {
    local name="$1" type="$2" runtime="$3" template="$1 (template)" udid
    if ! udid="$(udid_named "$template")"; then
        echo "    preparing $template" >&2
        udid="$(xcrun simctl create "$template" "$type" "$runtime")"
        xcrun simctl boot "$udid"
        xcrun simctl bootstatus "$udid" -b >/dev/null
        # A new simulator covers the keyboard with a one-time tip about slide typing.
        xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
        wait_until_quiet 900
        xcrun simctl shutdown "$udid"
    fi
    if udid="$(udid_named "$name")"; then
        xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        xcrun simctl delete "$udid"
    fi
    udid="$(xcrun simctl clone "$(udid_named "$template")" "$name")"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" -b >/dev/null
    wait_until_quiet 300
    echo "$udid"
}

lock="${TMPDIR:-/tmp}/marionette-ui-test.lock"
if ! mkdir "$lock" 2>/dev/null; then
    echo "error: another UI test run holds $lock; remove it if no run is going" >&2
    exit 1
fi
UTMCTL="/Applications/UTM.app/Contents/MacOS/utmctl"
paused_vms=()
DEVICEHUB="$(xcode-select -p)/../Applications/DeviceHub.app"
devicehub_was_running=0
pasteboard_sync=""
cleanup() {
    if [[ -n "$pasteboard_sync" ]]; then
        if [[ "$pasteboard_sync" == "unset" ]]; then
            defaults delete com.apple.dt.Devices pasteboardSyncEnabled 2>/dev/null || true
        else
            defaults write com.apple.dt.Devices pasteboardSyncEnabled -bool "$pasteboard_sync"
        fi
        if [[ "$devicehub_was_running" -eq 1 ]]; then
            echo "==> Opening DeviceHub again"
            open -g "$DEVICEHUB" || echo "warning: could not open DeviceHub" >&2
        fi
    fi
    for vm in ${paused_vms[@]+"${paused_vms[@]}"}; do
        echo "==> Starting $vm again"
        "$UTMCTL" start "$vm" >/dev/null 2>&1 || echo "warning: could not start $vm" >&2
    done
    rmdir "$lock"
}
trap cleanup EXIT

# A virtual machine keeps all of its memory while it runs. One that can save its state (an Apple
# virtual machine) is saved and stopped, and resumes where it was; one that cannot (QEMU with GPU
# acceleration) is asked to shut down.
if [[ "$pause_vms" -eq 1 && -x "$UTMCTL" ]]; then
    while IFS= read -r vm; do
        [[ -n "$vm" ]] || continue
        echo "==> Stopping $vm for the run"
        if "$UTMCTL" suspend --save-state "$vm" >/dev/null 2>&1; then
            "$UTMCTL" stop "$vm" >/dev/null
        else
            "$UTMCTL" stop --request "$vm" >/dev/null
            for _ in $(seq 60); do
                [[ "$("$UTMCTL" status "$vm" 2>/dev/null)" == "stopped" ]] && break
                sleep 5
            done
        fi
        paused_vms+=("$vm")
    done < <("$UTMCTL" list | awk 'NR > 1 && $2 == "started" { $1 = ""; $2 = ""; sub(/^  /, ""); print }')
fi

# DeviceHub, Xcode's device window, copies every booted simulator's clipboard to this Mac's and
# back. The copy coming back moves the simulator's change count after the app's own write, which
# the app rightly takes for a copy of the user's, and the tests put their text on this Mac's
# clipboard. A running DeviceHub reads its setting only at launch, so it is quit for the run with
# its sync turned off, and opened again with the setting restored afterwards. Quitting it shuts
# down the simulators it was showing.
pasteboard_sync="$(defaults read com.apple.dt.Devices pasteboardSyncEnabled 2>/dev/null || echo unset)"
if pgrep -xq DeviceHub; then
    echo "==> Quitting DeviceHub for the run: it syncs simulators' clipboards with this Mac's"
    devicehub_was_running=1
    osascript -e 'tell application id "com.apple.dt.Devices" to quit' >/dev/null
    for _ in $(seq 30); do pgrep -xq DeviceHub || break; sleep 1; done
    if pgrep -xq DeviceHub; then
        echo "error: DeviceHub did not quit" >&2
        exit 1
    fi
fi
defaults write com.apple.dt.Devices pasteboardSyncEnabled -bool false
if pgrep -xq Simulator && [[ "$(defaults read com.apple.iphonesimulator PasteboardAutomaticSync 2>/dev/null || echo 1)" == "1" ]]; then
    echo "warning: Simulator is open and syncs simulators' clipboards with this Mac's; quit it for a reliable run" >&2
fi

# Other simulators, and virtual machines, take memory a simulator needs: once this Mac swaps, a
# test's taps and waits stretch past its timeouts. They are someone's, so they are only named here.
booted="$(xcrun simctl list devices booted | grep "(Booted)" | grep -vc "Marionette UI Tests" || true)"
if [[ "$booted" -gt 0 ]]; then
    echo "warning: $booted simulator(s) already booted; UI tests are reliable only with none" >&2
fi
free_memory="$(memory_pressure 2>/dev/null | awk -F': ' '/free percentage/ { print int($2) }')"
if [[ "${free_memory:-100}" -lt 30 ]]; then
    echo "warning: only ${free_memory}% of memory is free; quit other heavy apps (--pause-vms stops UTM's virtual machines) for a reliable run" >&2
fi

if [[ "$build" -eq 1 ]]; then
    if command -v xcodegen >/dev/null 2>&1; then xcodegen generate --quiet; fi
    echo "==> Building"
    xcodebuild build-for-testing -project Marionette.xcodeproj -scheme Marionette \
        -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED" -quiet
fi

status=0
for ((run = 1; run <= repeat; run++)); do
    for key in "${devices[@]}"; do
        for row in "${MATRIX[@]}"; do
            IFS='|' read -r rowkey name type runtime <<<"$row"
            [[ "$rowkey" == "$key" ]] || continue
            udid="$(fresh_simulator "$name" "$type" "$runtime")"
            mkdir -p "$RESULTS/$key"
            bundle="$RESULTS/$key/$(date +%Y%m%d-%H%M%S).xcresult"
            echo "==> $name, run $run of $repeat ($bundle)"
            xcodebuild test-without-building -project Marionette.xcodeproj -scheme Marionette \
                -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$DERIVED" \
                -resultBundlePath "$bundle" -parallel-testing-enabled NO -collect-test-diagnostics never \
                ${passthrough[@]+"${passthrough[@]}"} 2>&1 \
                | grep --line-buffered -E "Test Case .* (passed|failed)|error:|\*\* TEST|Executed [0-9]+ tests" \
                | grep --line-buffered -vE "Test Case .* passed" | sed 's/^/    /' || status=1
            xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        done
    done
done
exit $status
