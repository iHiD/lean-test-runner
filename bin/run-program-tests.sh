#!/usr/bin/env bash

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by running the programs in
# program-tests/ with a stand-in for the caller on the other end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a folder that can be written to, and builds it there.
# $1: program folder
build_program() {
    program_dir="${work_dir}/$(basename "$1")"
    cp -R "$1" "${program_dir}"
    bin/build-program.sh "${program_dir}" > "${work_dir}/build_output" 2>&1
    build_exit_code=$?
}

# Builds the program with a reader on the calls pipe, and records what the build sends there.
# This script holds the pipe open, as the caller does, so the reader reads until the build ends.
# $1: program folder
build_program_with_pipe() {
    program_dir="${work_dir}/with-pipe-$(basename "$1")"
    cp -R "$1" "${program_dir}"
    rm -f "${work_dir}/calls"
    mkfifo "${work_dir}/calls"
    (exec 3< "${work_dir}/calls"; cat <&3 > "${work_dir}/received") &
    reader=$!
    exec 5> "${work_dir}/calls"
    INTEROP_CALLS="${work_dir}/calls" bin/build-program.sh "${program_dir}" > "${work_dir}/build_output" 2>&1
    build_exit_code=$?
    exec 5>&-
    wait "${reader}"
}

# Runs the built program, records each line it sends, and answers each one with the given reply.
# $1: reply to each call
run_program() {
    rm -f "${work_dir}/calls" "${work_dir}/replies"
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${program_dir}" > "${work_dir}/output" 2>&1 &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            echo "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                *) printf '%b\n' "$1" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    kill "${caller}" 2> /dev/null
    wait "${caller}" 2> /dev/null
}

check() {
    if [[ "$2" != "$3" ]]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

echo "maze: the program builds"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build_output")" ""

echo "maze: comparing the calls to expected_calls.txt"
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/maze/expected_calls.txt || exit_code=1
check "maze: exit code" "${program_exit_code}" 0
# The print goes to the calls pipe with its line, so nothing is left for the output.
check "maze: output" "$(cat "${work_dir}/output")" ""

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test tests.task_ids programs.stdout programs.executed_lines programs.structured_errors programs.stdout_per_line,@line_started 4,program_started 0,move 4,"
check "maze, failed call: exit code" "${program_exit_code}" 1

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test tests.task_ids programs.stdout programs.executed_lines programs.structured_errors programs.stdout_per_line,@line_started 4,program_started 0,move 4,"
check "maze, done: exit code" "${program_exit_code}" 0

echo "variables: each line and each variable it sets, in pure code too"
build_program program-tests/variables
check "variables: build exit code" "${build_exit_code}" 0
check "variables: build output" "$(cat "${work_dir}/build_output")" ""
run_program 'ok'
diff "${work_dir}/received" program-tests/variables/expected_calls.txt || exit_code=1
check "variables: output" "$(cat "${work_dir}/output")" ""

echo "prints: each print is sent with its own line"
build_program program-tests/prints
check "prints: build exit code" "${build_exit_code}" 0
run_program 'ok'
diff "${work_dir}/received" program-tests/prints/expected_calls.txt || exit_code=1
check "prints: output" "$(cat "${work_dir}/output")" "direct"

echo "does-not-compile: the compiler's error and exit code come back"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q "Main.lean:2:[0-9]*: error" "${work_dir}/build_output" || {
    echo "does-not-compile: the build output has no compile error for line 2"
    cat "${work_dir}/build_output"
    exit_code=1
}

echo "does-not-compile: the build sends the error as data"
build_program_with_pipe program-tests/does-not-compile
check "does-not-compile, as data: build exit code" "${build_exit_code}" 1
check "does-not-compile, as data: error" "$(sed -n 2p "${work_dir}/received" | cut -f 1-5,7,8,9)" \
    "$(printf '@error_raised\tcompile\t2\tlean.unknownIdentifier\tUnknown identifier `missing`\tMain.lean\tstart_column\t14')"

echo "syntax-error: the build sends only the first syntax error"
build_program_with_pipe program-tests/syntax-error
check "syntax-error: build exit code" "${build_exit_code}" 1
check "syntax-error: errors" "$(grep -c '^@error_raised' "${work_dir}/received")" 1
check "syntax-error: error" "$(grep '^@error_raised' "${work_dir}/received" | cut -f 1-5)" \
    "$(printf "@error_raised\tsyntax\t5\t\tunexpected token ')'; expected term")"

echo "crashes: a panic in Main.lean is sent with its line, and stops the program"
build_program program-tests/crashes
check "crashes: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "crashes: error" "$(grep '^@error_raised' "${work_dir}/received")" \
    "$(printf '@error_raised\truntime\t4\tpanic\ttoo far\tfile\tMain.lean\tstart_column\t21\traw\tPANIC at check Main:4:20: too far')"
check "crashes: exit code" "${program_exit_code}" 1

echo "throws: an uncaught exception is sent, with the line from the tracer"
build_program program-tests/throws
run_program 'ok'
check "throws: error" "$(grep '^@error_raised' "${work_dir}/received")" \
    "$(printf '@error_raised\truntime\t5\tIO.Error.userError\tboom\tfile\tMain.lean\traw\tuncaught exception: boom')"
check "throws: exit code" "${program_exit_code}" 1

echo "does-not-compile: a program that was never built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1

rm -r "${work_dir}"
exit ${exit_code}
