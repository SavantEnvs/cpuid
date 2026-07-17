#!/usr/bin/env bash
#
# mayhem/build.sh — build the cpuid dump-parser fuzz target + a clean oracle binary.
#
#   build/cpuid            in-process libFuzzer harness (sanitized + DWARF<4) -> Mayhem target `cpuid`
#   build/cpuid-standalone run-once reproducer (same harness, StandaloneFuzzTargetMain)
#   build-oracle/cpuid     NORMAL flags -> known-answer oracle binary run by mayhem/test.sh
#
# tycho/cpuid is a single C program (GNUmakefile / meson). The Mayhem target fuzzes the RAW-DUMP
# PARSER: mayhem/fuzz_cpuid.c drives cpuid_load_from_file() + the decode/print pipeline (the exact
# `cpuid --parse @@` code path) IN-PROCESS. The old raw-CLI target (`cpuid --parse @@`) carried no
# coverage instrumentation, so Mayhem measured 0 edges; an -fsanitize=fuzzer harness over the same
# code makes the parser+decoder instrumented and fuzzable while preserving the target NAME `cpuid`.
#
# The project objects are compiled with $SANITIZER_FLAGS + -fsanitize=fuzzer-no-link (so the fuzzed
# code is instrumented), then linked — minus main.o (its own main()/run_cpuid) — against the harness.
# No network, no upstream edits. The build tree is shared (objects at the repo root), so build the
# clean oracle FIRST, stash it, `make clean`, then the instrumented objects.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}"
: "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC LIB_FUZZING_ENGINE STANDALONE_FUZZ_MAIN MAYHEM_JOBS COVERAGE_FLAGS

cd "${SRC:-/mayhem}"

mkdir -p build build-oracle

# All project objects EXCEPT main.o — main.o carries the CLI main() and a static run_cpuid() that
# the harness reproduces, so it must be excluded from the harness link.
OBJS="cache.o clock.o cpuid.o feature.o handlers.o sanity.o threads.o util.o version.o"

# 1) Clean oracle build — project's NORMAL flags (no sanitizer/fuzzer). mayhem/test.sh runs this as
#    the behavioral known-answer oracle, so it must be an honest, un-instrumented build.
make clean >/dev/null 2>&1 || true
make -j"$MAYHEM_JOBS" CC="$CC" EXTRA_CFLAGS="$COVERAGE_FLAGS"
cp -f cpuid build-oracle/cpuid

# 2) Instrumented objects — build the WHOLE program with $SANITIZER_FLAGS + coverage
#    (-fsanitize=fuzzer-no-link), DWARF<4 for triage. EXTRA_CFLAGS flows into both CFLAGS and LDFLAGS
#    in the GNUmakefile, so the makefile still links its own `cpuid` binary (discarded) and leaves the
#    instrumented .o files behind for us to relink.
make clean >/dev/null 2>&1 || true
make -j"$MAYHEM_JOBS" CC="$CC" \
    EXTRA_CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link"

# 3) Compile the in-process harness with matching instrumentation.
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link -I. \
    -c mayhem/fuzz_cpuid.c -o mayhem/fuzz_cpuid.o

# 4) Link the libFuzzer target (target NAME preserved: `cpuid`).
$CC $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE \
    mayhem/fuzz_cpuid.o $OBJS -lm -lpthread -lrt \
    -o build/cpuid

# 5) Link the standalone run-once reproducer (same harness, StandaloneFuzzTargetMain — no libFuzzer
#    runtime; takes one input file, natural crash). Respects $SANITIZER_FLAGS/$DEBUG_FLAGS.
$CC $SANITIZER_FLAGS $DEBUG_FLAGS "$STANDALONE_FUZZ_MAIN" \
    mayhem/fuzz_cpuid.o $OBJS -lm -lpthread -lrt \
    -o build/cpuid-standalone

echo "build.sh: built build/cpuid (libFuzzer), build/cpuid-standalone, build-oracle/cpuid (oracle)"
