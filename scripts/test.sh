#!/bin/bash
# Build once, then run each module's tests in its own process.
#
#   scripts/test.sh                 every module
#   scripts/test.sh NotchCore Jobs  only the named modules (a module's test target is <Module>Tests)
#
# Needs only the Command Line Tools: Swift Testing's macros are loaded from the toolchain.
set -uo pipefail
cd "$(dirname "$0")/.."
PLUGIN=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
FLAGS=(--jobs "${SWIFT_JOBS:-6}")
[ -f "$PLUGIN" ] && FLAGS+=(-Xswiftc -load-plugin-library -Xswiftc "$PLUGIN")
LOG_DIR=.build/test-logs
mkdir -p "$LOG_DIR"

if [ "$#" -gt 0 ]; then
  TARGETS=()
  for name in "$@"; do TARGETS+=("${name%Tests}Tests"); done
else
  TARGETS=()
  while IFS= read -r line; do TARGETS+=("$line"); done < <(find Tests -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort)
fi

printf 'Building…\n'
if ! swift build --build-tests "${FLAGS[@]}" > "$LOG_DIR/build.log" 2>&1; then
  grep -E "error:" "$LOG_DIR/build.log" | sort -u | head -40
  printf 'Build failed. Full log: %s\n' "$LOG_DIR/build.log"
  exit 1
fi

failed=0
total=0
for target in "${TARGETS[@]}"; do
  log="$LOG_DIR/$target.log"
  swift test --skip-build --disable-xctest --enable-swift-testing "${FLAGS[@]}" --filter "^${target}\." > "$log" 2>&1
  status=$?
  count=$(grep -E "Test run with [0-9]+ tests?" "$log" | sed -E 's/.*Test run with ([0-9]+) tests?.*/\1/' | paste -sd+ - | bc 2>/dev/null)
  issues=$(grep -cE "^✘ Test .* (recorded an issue|failed)" "$log")
  total=$((total + ${count:-0}))
  if [ "$status" -eq 0 ] && [ "${count:-0}" -gt 0 ]; then
    printf '  ok    %-28s %5s tests\n' "$target" "$count"
  else
    failed=$((failed + 1))
    printf '  FAIL  %-28s %5s tests, exit %s, %s failing lines (%s)\n' "$target" "${count:-0}" "$status" "$issues" "$log"
  fi
done
scripts/clean-test-defaults.sh > /dev/null 2>&1 || true
printf '%s tests in %s modules, %s modules failed\n' "$total" "${#TARGETS[@]}" "$failed"
[ "$failed" -eq 0 ]
