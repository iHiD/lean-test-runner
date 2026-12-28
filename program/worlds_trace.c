// Receives the trace messages that WorldsTrace.lean puts in Main.lean, and writes each one
// to the calls pipe as an event.
//
// bin/build-program.sh compiles Main.c with -Dlean_dbg_trace=worlds_dbg_trace, so every
// `dbg_trace` in Main.lean comes here. The runtime is linked into the program, so defining
// lean_dbg_trace itself would clash with the runtime's own.
#include <lean/lean.h>

// The toolchain's clang has no C library headers, so the few functions used here are declared.
extern char *getenv(const char *name);
extern int open(const char *path, int flags, ...);
extern long write(int fd, const void *buffer, size_t size);
extern int fflush(void *stream);
extern void *malloc(size_t size);
extern void free(void *pointer);
extern void *memcpy(void *to, const void *from, size_t size);
extern int memcmp(const void *a, const void *b, size_t size);
#define O_WRONLY 01
#define O_CLOEXEC 02000000

// After this many lines, the program carries on and sends no more lines or variables.
#define WORLDS_LINE_LIMIT 10000

static int calls_fd = -2;
static long lines_sent = 0;
static int stopped = 0;
static long current_line = 0;

// The line that is running, for other parts of the runner, such as an error that has no line.
LEAN_EXPORT long worlds_trace_current_line(void) { return current_line; }

static void write_all(int fd, const char *text, size_t size) {
    while (size > 0) {
        long written = write(fd, text, size);
        if (written <= 0) return;
        text += written;
        size -= (size_t)written;
    }
}

// Each event goes out in one write, so it never mixes with a world call from Interop.lean.
static void send(const char *text, size_t size) {
    if (calls_fd == -2) {
        const char *path = getenv("INTEROP_CALLS");
        calls_fd = path ? open(path, O_WRONLY | O_CLOEXEC) : -1;
    }
    if (calls_fd < 0) return;
    char stack_buffer[4096];
    char *line = size + 1 <= sizeof stack_buffer ? stack_buffer : malloc(size + 1);
    if (!line) return;
    memcpy(line, text, size);
    line[size] = '\n';
    write_all(calls_fd, line, size + 1);
    if (line != stack_buffer) free(line);
}

static void trace(const char *text, size_t size) {
    static const char line_started[] = "@line_started\t";
    int is_line = size >= sizeof line_started - 1 && memcmp(text, line_started, sizeof line_started - 1) == 0;
    // The current line stays right after the limit, for an error on a later line.
    if (is_line) {
        current_line = 0;
        for (size_t i = sizeof line_started - 1; i < size && text[i] >= '0' && text[i] <= '9'; i++)
            current_line = current_line * 10 + (text[i] - '0');
    }
    if (stopped || size == 0) return;
    if (is_line) {
        if (++lines_sent > WORLDS_LINE_LIMIT) {
            static const char lines_stopped[] = "@lines_stopped\t";
            size_t line_size = size - (sizeof line_started - 1);
            char stop[64];
            if (line_size > sizeof stop - sizeof lines_stopped) line_size = sizeof stop - sizeof lines_stopped;
            memcpy(stop, lines_stopped, sizeof lines_stopped - 1);
            memcpy(stop + sizeof lines_stopped - 1, text + sizeof line_started - 1, line_size);
            send(stop, sizeof lines_stopped - 1 + line_size);
            stopped = 1;
            return;
        }
    }
    send(text, size);
}

LEAN_EXPORT uint8_t worlds_trace_stopped(b_lean_obj_arg offset) {
    (void)offset;
    return stopped;
}

LEAN_EXPORT lean_object *worlds_dbg_trace(lean_obj_arg message, lean_obj_arg rest) {
    const char *text = lean_string_cstr(message);
    size_t size = lean_string_size(message) - 1;
    if (size > 0 && text[0] == '\x01') {
        trace(text + 1, size - 1);
    } else {
        // A student's own dbg_trace prints to the error output, as Lean's does.
        fflush(0);
        write_all(2, text, size);
        write_all(2, "\n", 1);
    }
    lean_dec(message);
    return lean_apply_1(rest, lean_box(0));
}
