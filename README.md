# Exercism Lean Test Runner

The Docker image to automatically run tests on Lean solutions submitted to [Exercism].

## Getting started

Build the test runner, conforming to the [Test Runner interface specification](https://github.com/exercism/docs/blob/main/building/tooling/test-runners/interface.md).
Update the files to match your track's needs. At the very least, you'll need to update `bin/run.sh`, `Dockerfile` and the test solutions in the `tests` directory

- Tip: look for `TODO:` comments to point you towards code that need updating
- Tip: look for `OPTIONAL:` comments to point you towards code that _could_ be useful
- Tip: if it proves impossible for the Docker image to work on a read-only filesystem, remove the `--read-only` flag from the `bin/run-in-docker.sh` and `bin/run-tests-in-docker.sh` files.
  We don't yet enforce a read-only file system in production, but we might in the future!

## Run the test runner

To run the tests of a single solution, do the following:

1. Open a terminal in the project's root
2. Run `./bin/run.sh <exercise-slug> <solution-dir> <output-dir>`

Once the test runner has finished, its results will be written to `<output-dir>/results.json`.

## Unfinished solutions

A solution in which some declarations still use `sorry` is built and tested all the same, as long as that is its only problem.
The compiler decides what uses `sorry`, so `admit` and `stop`, which are other ways to write it, count as well.
This is what lets a student of a concept exercise finish task 1, see its tests pass, and go on to task 2: `results.json` gives each test its `task_id`.

- A test that uses a declaration that depends on `sorry` fails with a message that names the declaration.
  This also catches a theorem whose proof is `sorry`, which no test could notice by running.
  `LeanTest` asks Lean for these declarations with `#print axioms`, and it does the same under `lake test` on a student's machine, so both report the same results.
- A test that reaches a `sorry` in another way, or that crashes, stops only the worker process it runs in. It is reported as failed, and the tests after it still run.
- A solution that uses `sorry` never passes. If all its tests pass, the `sorry` is reported as an error.
- A constant that is still `sorry` stops the test program as it starts, before any test runs. The `sorry` is reported as an error, as `lake test` would.
  In both cases `LeanTest` reports the compiler's `declaration uses sorry` lines as errors, and prints the same lines under `lake test` on a student's machine. The runner hands it the errors of its first compile, so it does not run `lake test` for them.
- Any other warning is still an error.

`bin/fast-run.sh`, and the sections "Declarations that depend on `sorry`" and "Worker processes" of `vendor/LeanTest/Test.lean`, explain how this works.

## Output

Each test's `output` in `results.json` holds what the student's code printed, as a student working in Lean sees it:

- What the code printed while the test ran, such as `dbg_trace` or `IO.println`.
- The output of `#eval` (and `#print`, `#check`) commands in the solution, which Lean prints while it compiles the solution.
  Each command is shown, with its output under it as comments.
  It goes with the tests that use the declarations the command names, and among those only with the tests of the earliest task.
  A command that names no tested declaration goes with the tests of the declaration above it, and else with the first test.

Output longer than 500 characters is cut, as the interface asks.
A `#guard_msgs` that passes prints nothing, and one that fails is a compile error, as it is for `lake test`.
An `#eval` of a declaration that still depends on `sorry` is also a compile error, as it is in Lean.
The section "Output" of `vendor/LeanTest/Test.lean` explains how this works.

## Test code

Each test's `test_code`, which Exercism shows under "Code Run", is written the way the instructions show examples, without the exercise's namespace:

```lean
#eval totalMinutes 2 30
-- expected: 150
```

A test of a proof is shown as `example : statement := proof`, and a test of any other form as it is written.

## Time limits

The platform stops a run after 20 seconds. Before that:

- A test that has not finished after 3 seconds is stopped and reported as an error that asks about a loop that never ends.
  The tests after it still run.
- The tests together get the time left until 18 seconds into the run, and at least 3 seconds.
  Tests that are left when it runs out are reported as not run.
- A solution that is still compiling after 14 seconds (an `#eval` that never ends) is reported as an error that says so.
  A big solution can take 9 seconds to compile on a slow machine, so the limit is generous.

The section "Time limits" of `vendor/LeanTest/Test.lean` explains how this works.

## Run the test runner on a solution using Docker

_This script is provided for testing purposes, as it mimics how test runners run in Exercism's production environment._

To run the tests of a single solution using the Docker image, do the following:

1. Open a terminal in the project's root
2. Run `./bin/run-in-docker.sh <exercise-slug> <solution-dir> <output-dir>`

Once the test runner has finished, its results will be written to `<output-dir>/results.json`.

## Run the tests

To run the tests to verify the behavior of the test runner, do the following:

1. Open a terminal in the project's root
2. Run `./bin/run-tests.sh`

These are [golden tests][golden] that compare the `results.json` generated by running the current state of the code against the "known good" `tests/<test-name>/expected_results.json`. All files created during the test run itself are discarded.

When you've made modifications to the code that will result in a new "golden" state, you'll need to update the affected `tests/<test-name>/expected_results.json` file(s).

## Run the tests using Docker

_This script is provided for testing purposes, as it mimics how test runners run in Exercism's production environment._

To run the tests to verify the behavior of the test runner using the Docker image, do the following:

1. Open a terminal in the project's root
2. Run `./bin/run-tests-in-docker.sh`

These are [golden tests][golden] that compare the `results.json` generated by running the current state of the code against the "known good" `tests/<test-name>/expected_results.json`. All files created during the test run itself are discarded.

When you've made modifications to the code that will result in a new "golden" state, you'll need to update the affected `tests/<test-name>/expected_results.json` file(s).

## Run a program

A caller that runs one program several times builds it once, so building and running are two scripts.

`./bin/build-program.sh <program-dir>` builds the `Main.lean` in that folder, with the modules it imports from the folder, and leaves the program in the folder as `program`.
The compiler's errors and warnings go to the error output, and the exit code is the compiler's.

`./bin/run-program.sh <program-dir>` runs that program once.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script.
The program inherits them, and its library uses them to send each call to the caller and read the reply.
The program's output, error output and exit code are its own.

`bin/build-program.sh` and `bin/run-program.sh` each start by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `tests.task_ids`, `programs.stdout`, `programs.executed_lines`, `programs.structured_errors` and `programs.stdout_per_line`, separated by tabs.

### Errors as data

The runner also sends each error on the calls pipe as `@error_raised`, and `@launched` lists `programs.structured_errors`.

`bin/build-program.sh` checks each file with `lean --json` and prints the messages as Lean prints them without `--json`.
If a file doesn't compile, it sends each of its errors, with the kind `compile`, the line, the error's name where Lean has one (such as `lean.unknownIdentifier`), the message, the file, the columns and the text Lean prints.
Columns count from 1.
After a syntax error, Lean still checks what it parsed, so the errors that follow from it would only confuse.
If a file has a syntax error, the build sends only the first one, with the kind `syntax`.
Lean marks a syntax error with `keepFullRange` in its JSON.

The image compiles `program/worlds_errors.c` once, with `bin/precompile-program.sh`, and the build links it into the program.
At run time it does this:

- An exception that nothing catches is sent with the kind `runtime`, the constructor of the `IO.Error` as its type (such as `IO.Error.userError`) and its message.
  An exception carries no line, so the error has the line that was running, from the line tracer.
- A panic, such as `panic!` or `xs[5]!` on a shorter array, stops the program with exit code 1.
  In plain Lean the program carries on with a default value.
  `bin/run-program.sh` passes the error output through `program/panics.awk`, which sends the panic with the type `panic`.
  A `panic!` in `Main.lean` gives its line and column.
  A panic in Lean's library, such as `Option.get!`, gives no line.

### Executed lines

The runner also sends each line of `Main.lean` that runs, as `@line_started` and the line, and each variable that a line sets, as `@variable_changed`, the line, the name and the value.
`@launched` then lists `programs.executed_lines` too.

The image compiles `program/WorldsTrace.lean` once, with `bin/precompile-program.sh`, and `bin/build-program.sh` imports it at the top of the folder's `Interop.lean`.
It holds a macro on `do` blocks, which runs while `Main.lean` compiles.
Before each step of a `do` block it adds a `dbg_trace` with the step's line, and after each `let`, reassignment and `for` it adds one that reports the variable.
A value is shown with `Repr`, or as `<value>` if its type has no `Repr`.
Main.c is compiled with `-Dlean_dbg_trace=worlds_dbg_trace`, so each message goes to `program/worlds_trace.c`, which writes it to the calls pipe.
After 10,000 lines it sends `@lines_stopped` and the line, and the program carries on with no more lines.

If `Main.lean` doesn't compile with the macro, the build compiles it again without it, so the compiler's errors describe the student's own code.
If that build works, the program runs untraced and `@launched` leaves out `programs.executed_lines`.

Code outside a `do` block, such as a function defined by pattern matching, sends no lines, and nor do the student's other files.

### Prints with their lines

The runner also sends each print in `Main.lean` on the calls pipe as `@stdout_written`, with the line of the print and the text, and `@launched` lists `programs.stdout_per_line`.
The print then doesn't reach the program's output.

The image compiles `program/WorldsStdout.lean` once, with `bin/precompile-program.sh`, and `bin/build-program.sh` imports it at the top of the folder's `Interop.lean`.
Its macro turns each `IO.println x` and `IO.print x` in `Main.lean` into a print that knows its place in the file, so `IO.println (← greet "Bob")` names its own line after `greet` has printed on another.
Other prints, such as `(← IO.getStdout).putStrLn`, a print after `open IO`, and prints in the student's other files, go to the output as before.

`./bin/run-tests-in-docker.sh` also runs `bin/run-program-tests.sh`, which builds and runs the programs in `program-tests/` with a stand-in for the caller.

## Benchmarking

There are two scripts you can use to benchmark the test runner:

1. `./bin/benchmark.sh`: benchmark the test runner code
2. `./bin/benchmark-in-docker.sh`: benchmark the Docker image

These scripts can give a rough estimation of the test runner's performance.
Bear in mind though that the performance on Exercism's production servers is often lower.

[test-runners]: https://github.com/exercism/docs/tree/main/building/tooling/test-runners
[golden]: https://ro-che.info/articles/2017-12-04-golden-tests
[exercism]: https://exercism.org
