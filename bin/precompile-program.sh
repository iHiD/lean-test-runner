#!/usr/bin/env bash

# Synopsis:
# Compile the Lean and C files in program/ that bin/build-program.sh adds to every program.
# The Dockerfile runs this once, so that each build links these files and doesn't compile them again.

# Output:
# program/build/ holds each Lean file's .olean, and an object file for each Lean and C file.

# Example:
# ./bin/precompile-program.sh

set -euo pipefail

runner_dir=$(dirname "$(dirname "$(realpath "$0")")")
toolchain_name=$(sed 's#/#--#; s#:#---#' "${runner_dir}/lean-toolchain")
toolchain="${ELAN_HOME:-/usr/local/elan}/toolchains/${toolchain_name}"

# These are the flags bin/build-program.sh passes to clang.
cflags=(
    -I "${toolchain}/include" -fstack-clash-protection -fdata-sections -ffunction-sections
    -fPIC -fvisibility=hidden -Wno-unused-command-line-argument --sysroot "${toolchain}"
    -nostdinc -isystem "${toolchain}/include/clang" -O3 -DNDEBUG -DLEAN_EXPORTING
)

cd "${runner_dir}/program"
rm -rf build
mkdir build
export LEAN_PATH=build
shopt -s nullglob

for file in *.lean; do
    module="${file%.lean}"
    "${toolchain}/bin/lean" "${file}" -o "build/${module}.olean" -c "build/${module}.c"
    "${toolchain}/bin/clang" -c -o "build/${module}.o" "build/${module}.c" "${cflags[@]}"
done

for file in *.c; do
    "${toolchain}/bin/clang" -c -o "build/${file%.c}.o" "${file}" "${cflags[@]}"
done
