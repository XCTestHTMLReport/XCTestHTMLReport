#!/bin/bash
# Runs the demo shop's tests and leaves DemoApp/DemoResults.xcresult, which the
# Demo Site workflow renders. Separate from prepareTestResults.sh on purpose:
# nothing in `swift test` reads this bundle, so the demo can change without
# moving a fixture or a count.
#
# Uses the simulator prepareTestResults.sh would. To use another one, for
# example because something else is testing on this Mac, name it:
#
#   DEMO_SIMULATOR_UDID=<udid> ./scripts/prepare_demo.sh
set -euo pipefail

cd "$(dirname "$0")/.."

UDID="${DEMO_SIMULATOR_UDID:-}"
if [[ -z "$UDID" ]]; then
    UDID="$(python3 scripts/select_simulator.py | cut -f3)"
fi
echo "Using simulator $UDID"

RESULT='DemoApp/DemoResults.xcresult'
# Under .build, which git and the linters already leave alone.
XCODEBUILD=(
    xcodebuild
    -project DemoApp/Shop.xcodeproj
    -scheme Shop
    -testPlan Demo
    -destination "id=${UDID}"
    -derivedDataPath .build/demo
)

# Booting takes minutes on a CI runner and the build does not need it, so do
# both at once. `-b` boots the simulator if it is not running yet.
xcrun simctl bootstatus "$UDID" -b &
boot=$!
"${XCODEBUILD[@]}" -quiet build-for-testing
wait "$boot"

# A shop left over from an earlier run remembers whether its last order was
# slow, and the retry in the report depends on starting afresh.
xcrun simctl uninstall "$UDID" com.example.shop

# Tests fail here on purpose, so the exit status says nothing. verify_demo.py
# decides whether the bundle is usable. Without `never`, each failing run ends
# with a `simctl diagnose` that may take ten minutes and that nobody reads.
rm -rf "$RESULT"
"${XCODEBUILD[@]}" \
    -resultBundlePath "$RESULT" \
    -collect-test-diagnostics never \
    test-without-building || true

python3 scripts/verify_demo.py "$RESULT"
