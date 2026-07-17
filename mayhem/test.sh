#!/usr/bin/env bash
#
# mayhem/test.sh — behavioral known-answer oracle for the cpuid decoder. RUNS the prebuilt clean
# binary build-oracle/cpuid (from mayhem/build.sh); never compiles.
#
# AUTHORED ORACLE (tests_found = 0). tycho/cpuid ships NO runnable functional/unit test suite: there
# is no `make check`/ctest/unit-test target, and the only test-ish artifact — upstream's CI
# .github/script.sh — just builds the tool and runs it for exit-0 (it asserts no decoded values, so a
# no-op `exit(0)` would pass it → it is NOT a valid behavioral oracle). We therefore author a
# known-answer test: decode a FIXED, committed CPUID dump (mayhem/cpuid/golden.txt, a synthetic
# Haswell-class Intel dump) via `cpuid --parse` and assert the deterministic decoded output — vendor
# string, family/model/stepping, and specific decoded feature flags. This exercises the exact code
# path the `cpuid` fuzz target hits (cpuid_load_from_file + the decode/print pipeline). A sabotage
# patch that neuters the program to exit(0) prints nothing and FAILS every assertion below.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "${SRC:-/mayhem}"

emit_ctrf() {
  local tool="$1" p="$2" f="$3" s="${4:-0}"; local tests=$(( p + f + s ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": { "tests": $tests, "passed": $p, "failed": $f, "pending": 0, "skipped": $s, "other": 0 }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":0,"skipped":%d,"other":0}}}\n' \
    "$tool" "$tests" "$p" "$f" "$s"
  [ "$f" -eq 0 ]
}

BIN=build-oracle/cpuid
GOLD=mayhem/cpuid/golden.txt
if [ ! -x "$BIN" ] || [ ! -f "$GOLD" ]; then
  echo "test.sh: oracle binary or golden input missing — build.sh must produce $BIN" >&2
  emit_ctrf cpuid-kat 0 1; exit 1
fi

out="$("$BIN" --parse "$GOLD" 2>&1)"; echo "$out"

passed=0; failed=0
check() {
  local desc="$1" pat="$2"
  if grep -qF -- "$pat" <<<"$out"; then echo "  ok   - $desc"; passed=$((passed+1));
  else echo "  FAIL - $desc (expected: $pat)"; failed=$((failed+1)); fi
}

check "decodes Intel vendor string"       "CPU vendor string: 'GenuineIntel'"
check "decodes family from signature"      "Family:   0x06 (6)"
check "decodes model from signature"       "Model:    0x3c (60)"
check "decodes stepping from signature"    "Stepping: 0x03 (3)"
check "decodes SSE4.2 feature flag"        "SSE4.2 instructions"
check "decodes AVX feature flag"           "AVX instructions"
check "decodes AES feature flag"           "AES instructions"

echo "test.sh: passed=$passed failed=$failed"
emit_ctrf cpuid-kat "$passed" "$failed"
