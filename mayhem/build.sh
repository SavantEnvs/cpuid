#!/usr/bin/env bash
#
# mayhem/build.sh — build the cpuid file-parse fuzz target + a clean oracle binary.
#
#   build/cpuid          sanitized + DWARF<4   -> target `cpuid` (parses a raw CPUID dump via --parse)
#   build-oracle/cpuid   NORMAL flags          -> known-answer oracle binary run by mayhem/test.sh
#
# cpuid is a single C program (GNUmakefile / meson). The fuzz target reuses the original integration's
# `cpuid --parse @@` code path: cpuid_load_from_file() + the whole decode/print pipeline (stubs replace
# the native CPUID instruction when a file is supplied), so ASan/UBSan instrument the real parser+decoder.
# No network, no upstream edits. The build tree is shared (objects at the repo root), so build the clean
# oracle FIRST, stash it, `make clean`, then the sanitized target.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC MAYHEM_JOBS COVERAGE_FLAGS

cd "${SRC:-/mayhem}"

mkdir -p build build-oracle

# 1) Clean oracle build — project's NORMAL flags (no sanitizer/fuzzer). This is what mayhem/test.sh
#    runs as the behavioral known-answer oracle, so it must be an honest, un-instrumented build.
#    $COVERAGE_FLAGS (empty by default) instruments only this build when a coverage measurement is asked.
make clean >/dev/null 2>&1 || true
make -j"$MAYHEM_JOBS" CC="$CC" EXTRA_CFLAGS="$COVERAGE_FLAGS"
cp -f cpuid build-oracle/cpuid

# 2) Sanitized fuzz target — instrument the WHOLE program (parser + decoder), DWARF<4 for triage.
#    EXTRA_CFLAGS flows into both CFLAGS and LDFLAGS in the GNUmakefile, so the sanitizer runtime links.
make clean >/dev/null 2>&1 || true
make -j"$MAYHEM_JOBS" CC="$CC" EXTRA_CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS"
cp -f cpuid build/cpuid

echo "build.sh: built build/cpuid (sanitized) and build-oracle/cpuid (oracle)"
