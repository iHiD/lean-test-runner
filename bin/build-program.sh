#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder, so that bin/run-program.sh can run it.

# Arguments:
# $1: path to the folder that holds the program, with Main.lean as its entry file

# Output:
# The compiler's output goes to the error output, and the exit code is the compiler's.
# The built program is left in the folder as "program", and the compiler's other files in "build/".

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [[ -z "$1" ]]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

# Find the toolchain from lean-toolchain directly, as bin/fast-run.sh does.
runner_dir=$(dirname "$(dirname "$(realpath "$0")")")

cd "${1%/}" || exit 1

toolchain_name=$(sed 's#/#--#; s#:#---#' "${runner_dir}/lean-toolchain")
toolchain="${ELAN_HOME:-/usr/local/elan}/toolchains/${toolchain_name}"

mkdir -p build
# The image holds the .olean of each file in program/. Read bin/precompile-program.sh.
export LEAN_PATH="build:${runner_dir}/program/build"

# Every file that uses a world imports Interop.lean, which now imports WorldsStdout.lean, so its
# macro sees each print in Main.lean. Read program/WorldsStdout.lean for how it works.
if [[ -f Interop.lean ]] && ! grep -qx 'import WorldsStdout' Interop.lean; then
    { echo 'import WorldsStdout'; cat Interop.lean; } > build/Interop.lean && mv build/Interop.lean Interop.lean
fi

# Lean runs an `#eval` while it compiles, and that code must not reach the caller.
unset INTEROP_CALLS INTEROP_REPLIES

# These are the flags lake passes to clang for each module.
cflags=(
    -I "${toolchain}/include" -fstack-clash-protection -fdata-sections -ffunction-sections
    -fPIC -fvisibility=hidden -Wno-unused-command-line-argument --sysroot "${toolchain}"
    -nostdinc -isystem "${toolchain}/include/clang" -O3 -DNDEBUG -DLEAN_EXPORTING
)

# The image holds an object file for each file in program/, so they are linked as they are.
objects=("${runner_dir}"/program/build/*.o)
pids=()
built=" "

# Builds a module after the modules it imports from the folder. Lean checks one file at a
# time and needs each import's .olean, and lake would take longer to start than the build takes.
# Each module's C file is compiled in the background while lean checks the next module.
# $1: module name, such as Main or Shapes.Square
build_module () {
    local module="$1" import
    local file="${module//.//}"
    [[ "${built}" == *" ${module} "* ]] && return 0
    built+="${module} "
    while read -r import; do
        if [[ -f "${import//.//}.lean" ]]; then
            build_module "${import}" || return
        fi
    done < <(sed -nE 's/^[[:space:]]*(public[[:space:]]+)?(meta[[:space:]]+)?import[[:space:]]+(all[[:space:]]+)?([^[:space:]]+).*/\4/p' "${file}.lean")
    mkdir -p "build/$(dirname "${file}")"
    # Lean prints its errors and warnings to the output. A file is named with "./" so that
    # `include_str` in it can find the folder.
    "${toolchain}/bin/lean" "./${file}.lean" -o "build/${file}.olean" -c "build/${file}.c" >&2 || return
    "${toolchain}/bin/clang" -c -o "build/${file}.o" "build/${file}.c" "${cflags[@]}" >&2 &
    pids+=($!)
    objects+=("build/${file}.o")
}

build_module Main
exit_code=$?
for pid in "${pids[@]}"; do
    wait "${pid}" || exit_code=1
done
(( exit_code == 0 )) || exit "${exit_code}"

# Link against libleanshared.so, as bin/fast-run.sh does.
exec "${toolchain}/bin/clang" -o program "${objects[@]}" \
    -L "${toolchain}/lib/lean" --sysroot "${toolchain}" -L "${toolchain}/lib" -L "${toolchain}/lib/glibc" \
    -lc -lc_nonshared -Wl,--as-needed -l:ld.so -Wl,--no-as-needed -lpthread_nonshared \
    -fuse-ld=lld -lleanshared -Wl,-rpath,"${toolchain}/lib/lean" -lm -ldl -pthread >&2
