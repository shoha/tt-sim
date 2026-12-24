#!/usr/bin/env bash
# Parity of the native scatter library with GDScript on this platform: runs
# tests/unit/test_scatter_native.gd and the landform files (about 2 minutes), then the terraforming
# derive's golden digests (test_terra_golden.gd, seconds), and on Windows the frozen new-map
# digests (test_new_map_digest.gd), under the given Godot command, with the template_debug library
# the editor loads and with the template_release library exports ship, the latter by pointing the
# extension's debug entries at the release files for that run.
# PARITY_TARGETS picks the libraries (default both). Fails if a run fails or the test is pending
# (the library did not load). The project must already be imported with native/ in place. Run
# from the repository root; the arguments are the Godot command:
#   bash .github/native/parity.sh <godot>
#   PARITY_TARGETS=template_release bash .github/native/parity.sh arch -x86_64 <godot>
set -euo pipefail

godot=("$@")
targets=${PARITY_TARGETS:-template_debug template_release}
extension=native/tt_scatter.gdextension
saved=$(mktemp)
cp "$extension" "$saved"
trap 'cp "$saved" "$extension"' EXIT

run() {
  local log
  log=$(mktemp)
  "${godot[@]}" --headless --path . --script res://addons/gut/gut_cmdln.gd -- \
    -gconfig=tests/.gutconfig.json -gselect=test_scatter_native 2>&1 | tee "$log"
  if grep -q 'the native library is not built' "$log" \
    || ! grep -qE 'noise: [1-9][0-9]* values over settings' "$log"; then
    echo "::error::$1: the native library did not load, so test_scatter_native was pending"
    exit 1
  fi
  echo "parity with the $1 library: passed"
}

# The terraforming derive's golden digests (tests/unit/test_terra_golden.gd): the same bits on
# every platform, so a platform whose maths disagrees fails here (fix native/src/terra_math.h,
# never the fixture). Fails if the test is pending or did not report its matched digests.
golden() {
  local log
  log=$(mktemp)
  "${godot[@]}" --headless --path . --script res://addons/gut/gut_cmdln.gd -- \
    -gconfig=tests/.gutconfig.json -gselect=test_terra_golden 2>&1 | tee "$log"
  if grep -q 'the native library is not built' "$log" \
    || ! grep -qE 'terra golden: [1-9][0-9]* digests matched' "$log"; then
    echo "::error::$1: test_terra_golden was pending or did not match the fixture"
    exit 1
  fi
  echo "terra golden with the $1 library: passed"
}

is_windows() {
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) return 0 ;;
    *) return 1 ;;
  esac
}

# Frozen new-map document digests (tests/unit/test_new_map_digest.gd): Windows float bytes, so
# run in Windows parity and fail if any test is pending or any digest disagrees.
new_map_digest() {
  local log
  log=$(mktemp)
  "${godot[@]}" --headless --path . --script res://addons/gut/gut_cmdln.gd -- \
    -gconfig=tests/.gutconfig.json -gselect=test_new_map_digest 2>&1 | tee "$log"
  if grep -qE '(Risky/)?Pending[[:space:]]+[1-9]|no terraforming library|Windows'\'' float bytes' "$log" \
    || ! grep -qE 'new map digest: [1-9][0-9]* digests matched' "$log"; then
    echo "::error::$1: test_new_map_digest was pending or did not match the frozen digests"
    exit 1
  fi
  echo "new map digest with the $1 library: passed"
}

for target in $targets; do
  sed "s/template_debug/$target/g" "$saved" > "$extension"
  run "$target"
  golden "$target"
  if is_windows; then
    new_map_digest "$target"
  fi
done
