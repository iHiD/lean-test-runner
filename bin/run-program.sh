#!/usr/bin/env bash

# Synopsis:
# Run the program in a folder once. bin/build-program.sh builds it first.

# Arguments:
# $1: path to the folder that holds the built program

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if [[ -z "$1" ]]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/" >&2
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    # The build leaves build/untraced if Main.lean only compiled without the tracer.
    traced='\tprograms.executed_lines'
    [[ -f "${1%/}/build/untraced" ]] && traced=''
    printf "@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout${traced}\tprograms.structured_errors\tprograms.stdout_per_line\n" >&9
fi

runner_dir=$(dirname "$(dirname "$(realpath "$0")")")
cd "${1%/}" || exit 1

if [[ ! -x program ]]; then
    echo "The folder has no built program. Run bin/build-program.sh on it first." >&2
    exit 1
fi

if [ -z "${INTEROP_CALLS:-}" ]; then
    exec ./program
fi

# The program's error output goes through program/panics.awk, which sends a panic as an
# error. The script waits for it, so the error is on the pipe before the script ends.
./program 2> >(gawk -v calls="${INTEROP_CALLS}" -f "${runner_dir}/program/panics.awk" >&2)
exit_code=$?
wait $!
exit "${exit_code}"
