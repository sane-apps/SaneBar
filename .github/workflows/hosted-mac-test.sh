#!/bin/bash
# Times one hosted unit-test run. No signing, no secrets.
set -eo pipefail

: "${PROJECT:?}" "${SCHEME:?}" "${TEST_TARGET:?}" "${TEST_DIR:?}"
CACHE="${CACHE:-off}"
SHARD="${SHARD:-all}"
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode_27.3.app/Contents/Developer}"
export DEVELOPER_DIR

if [[ ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]]; then
  echo "Xcode 27.3 is not on this image. Looked in $DEVELOPER_DIR"
  ls -d /Applications/Xcode*.app || true
  exit 1
fi

xcode_ver="$("$DEVELOPER_DIR/usr/bin/xcodebuild" -version | paste -sd ' ' -)"
echo "XCODE $xcode_ver"
echo "COMMIT $(git rev-parse HEAD)"
echo "MACHINE cores=$(sysctl -n hw.ncpu) mem_bytes=$(sysctl -n hw.memsize)"

signing=(
  CODE_SIGNING_ALLOWED=NO
  CODE_SIGNING_REQUIRED=NO
  "CODE_SIGN_IDENTITY="
  "DEVELOPMENT_TEAM="
  "PROVISIONING_PROFILE_SPECIFIER="
  "PROVISIONING_PROFILE="
)

cache_args=()
if [[ "$CACHE" == "on" ]]; then
  mkdir -p /Users/runner/Library/Developer/Xcode/CompilationCache.noindex
  cache_args=(
    COMPILATION_CACHE_ENABLE_CACHING=YES
    COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES
  )
fi

only=()
if [[ "$SHARD" != "all" ]]; then
  shard_file="${RUNNER_TEMP:-/tmp}/only-testing.txt"
  TEST_DIR="$TEST_DIR" TEST_TARGET="$TEST_TARGET" SHARD="$SHARD" python3 - "$shard_file" <<'PY'
import os, pathlib, re, sys
root = pathlib.Path(os.environ["TEST_DIR"])
target = os.environ["TEST_TARGET"]
shard = os.environ["SHARD"]
kind = re.compile(
    r"^(?:@\w+\s+)*(?:public |internal |private |open |final )*(?:class|struct|actor)\s+([A-Za-z_][A-Za-z0-9_]*)",
    re.M,
)
names = []
for path in sorted(root.rglob("*.swift")):
    text = path.read_text(errors="replace")
    if "@Test" not in text and "XCTestCase" not in text and "func test" not in text:
        continue
    found = kind.findall(text)
    stem = path.stem
    names.append(stem if stem in found else (found[0] if found else stem))
seen = []
for name in names:
    if name not in seen:
        seen.append(name)
half = (len(seen) + 1) // 2
picked = seen[:half]
# b skips exactly what a runs, so a type this list misses still runs in b.
flag = "-only-testing" if shard == "a" else "-skip-testing"
out = pathlib.Path(sys.argv[1])
out.write_text("".join(f"{flag}:{target}/{name}\n" for name in picked))
print(f"shard {shard}: {flag} for {len(picked)} of {len(seen)} types")
PY
  while IFS= read -r line; do
    [[ -n "$line" ]] && only+=("$line")
  done < "$shard_file"
  if [[ ${#only[@]} -eq 0 ]]; then
    echo "Shard $SHARD selected no tests"
    exit 1
  fi
fi

# UNIT_ONLY=yes leaves out a scheme's UI tests. Half a already names its own unit test types.
if [[ "${UNIT_ONLY:-}" == "yes" && "$SHARD" != "a" ]]; then
  only+=("-only-testing:$TEST_TARGET")
fi

# LEFT_OUT names the tests that only the Mini can run, one per line. github_mac.rb checks them against its exception list.
while IFS= read -r name; do
  [[ -n "$name" ]] || continue
  echo "LEFT_OUT $name"
  only+=("-skip-testing:$name")
done <<< "${LEFT_OUT:-}"

# SIMULATORS lists device models, one per line. Each run makes fresh ones and tests them one at a time.
# Without it the tests run on the Mac itself.
targets=(-destination "platform=macOS,arch=arm64")
if [[ -n "${SIMULATORS:-}" ]]; then
  runtime="$(xcrun simctl list runtimes available | awk '/^iOS/ {print $NF}' | tail -1)"
  targets=()
  only+=(-parallel-testing-enabled NO -disable-concurrent-destination-testing)
  while IFS= read -r model; do
    [[ -n "$model" ]] || continue
    udid="$(xcrun simctl create "Hosted $model" "$model" "$runtime")"
    echo "SIMULATOR model=\"$model\" runtime=$runtime udid=$udid"
    targets+=(-destination "platform=iOS Simulator,id=$udid")
    # A new simulator's first start takes minutes, so start it now and build meanwhile.
    ( rc=0; xcrun simctl bootstatus "$udid" -b > /dev/null 2>&1 || rc=$?; echo "SIMULATOR_READY model=\"$model\" status=$rc after_s=$SECONDS" ) &
  done <<< "$SIMULATORS"
fi

# Outside the checkout: some tests scan the repo's own source files.
derived="${RUNNER_TEMP:-/tmp}/derived"
container=-project
[[ "$PROJECT" == *.xcworkspace ]] && container=-workspace
common=(
  "$container" "$PROJECT"
  -scheme "$SCHEME"
  -configuration Debug
  "${targets[@]}"
  -derivedDataPath "$derived"
)

build_start=$(date +%s)
set +e
xcodebuild "${common[@]}" build-for-testing "${signing[@]}" "${cache_args[@]}"
build_status=$?
set -e
build_s=$(( $(date +%s) - build_start ))

results="${RUNNER_TEMP:-/tmp}/test-results"
mkdir -p "$results"
test_status="skipped"
test_s=0
if [[ "$build_status" -eq 0 ]]; then
  boot_start=$(date +%s)
  wait
  echo "SIMULATOR_WAIT_AFTER_BUILD_S $(( $(date +%s) - boot_start ))"
  test_start=$(date +%s)
  set +e
  xcodebuild "${common[@]}" test-without-building -resultBundlePath "$results/unit.xcresult" "${only[@]}" "${signing[@]}" "${cache_args[@]}"
  test_status=$?
  set -e
  test_s=$(( $(date +%s) - test_start ))
fi

# Every test Xcode knows at this commit, with nothing left out. The caller compares it with the tests that passed.
if [[ "$build_status" -eq 0 ]]; then
  list_start=$(date +%s)
  xcodebuild "${common[@]}" test-without-building -enumerate-tests -test-enumeration-style flat \
    -test-enumeration-format json -test-enumeration-output-path "$results/known-tests.json" "${signing[@]}" ||
    rm -f "$results/known-tests.json"
  echo "KNOWN_TESTS_LIST_S $(( $(date +%s) - list_start ))"
fi

# The caller reads test names and counts from this file, as the Mini does. No file means no result.
if [[ -d "$results/unit.xcresult" ]]; then
  xcrun xcresulttool get test-results tests --path "$results/unit.xcresult" > "$results/unit.tests.json" ||
    rm -f "$results/unit.tests.json"
fi

cache_bytes=0
if [[ -d /Users/runner/Library/Developer/Xcode/CompilationCache.noindex ]]; then
  cache_bytes=$(du -sk /Users/runner/Library/Developer/Xcode/CompilationCache.noindex | awk '{print $1}')
fi

commit="$(git rev-parse HEAD)"
echo "GITHUB_MAC_TIMING commit=${commit} xcode=\"${xcode_ver}\" cache=${CACHE} shard=${SHARD} build_s=${build_s} test_s=${test_s} cache_kb=${cache_bytes} build_status=${build_status} test_status=${test_status}"
{
  echo "### Hosted Mac timing"
  echo ""
  echo "- Xcode: ${xcode_ver}"
  echo "- cache: ${CACHE}"
  echo "- shard: ${SHARD}"
  echo "- build_s: ${build_s}"
  echo "- test_s: ${test_s}"
  echo "- compilation cache KiB: ${cache_bytes}"
  echo "- build_status: ${build_status}"
  echo "- test_status: ${test_status}"
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

if [[ "$build_status" -ne 0 ]]; then
  exit "$build_status"
fi
exit "$test_status"
