# Passes the program's error output through, and sends its first panic on the calls pipe
# as @error_raised. A panic stops the program (read program/worlds_errors.c), and Lean prints
# its message as "PANIC at <declaration> <module>:<line>:<column>: <message>", or
# "Error: index out of bounds" for an array.
# -v calls: the path of the calls pipe

function escape(text) {
    gsub(/\\/, "\\\\", text)
    gsub(/\t/, "\\t", text)
    gsub(/\r/, "\\r", text)
    return text
}

{
    print
    fflush()
}

!sent && /^PANIC at / {
    line = ""
    column = ""
    message = $0
    if (match($0, /^PANIC at [^ ]+ ([^ :]+):([0-9]+):([0-9]+): /, part)) {
        message = substr($0, RLENGTH + 1)
        if (part[1] == "Main") {
            line = part[2]
            column = part[3] + 1
        }
    }
    event = "@error_raised\truntime\t" line "\tpanic\t" escape(message)
    if (line != "") event = event "\tfile\tMain.lean\tstart_column\t" column
    print event "\traw\t" escape($0) >> calls
    close(calls)
    sent = 1
}

!sent && /^Error: index out of bounds$/ {
    print "@error_raised\truntime\t\tpanic\tindex out of bounds\traw\t" $0 >> calls
    close(calls)
    sent = 1
}
