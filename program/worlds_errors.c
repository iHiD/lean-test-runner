// Sends an uncaught exception on the calls pipe as `@error_raised`, then lets Lean print it.
//
// bin/build-program.sh links this file into the program. The program's generated `main`
// calls the runtime's functions defined below, so it calls these first, and each one calls
// the runtime's own function afterwards, found with dlsym. The Lean library's calls to its
// own functions don't come here, so a panic is read from the error output instead.
#include <lean/lean.h>

// The toolchain's clang has no C library headers, so the few functions used here are declared.
extern char *getenv(const char *name);
extern int open(const char *path, int flags, ...);
extern long write(int fd, const void *buffer, size_t size);
extern void *malloc(size_t size);
extern void free(void *pointer);
extern void *dlsym(void *handle, const char *name);
#define O_WRONLY 01
#define O_CLOEXEC 02000000
#define RTLD_NEXT ((void *)-1l)

// The line that is running, from the line tracer when the program has one.
extern long worlds_trace_current_line(void) __attribute__((weak));

extern lean_object *lean_io_error_to_string(lean_object *error);

typedef struct {
    char *text;
    size_t size;
    size_t capacity;
} buffer;

static void append(buffer *b, const char *text, size_t size) {
    if (b->size + size > b->capacity) {
        size_t capacity = (b->size + size) * 2 + 64;
        char *grown = malloc(capacity);
        if (!grown) return;
        for (size_t i = 0; i < b->size; i++) grown[i] = b->text[i];
        free(b->text);
        b->text = grown;
        b->capacity = capacity;
    }
    for (size_t i = 0; i < size; i++) b->text[b->size + i] = text[i];
    b->size += size;
}

static size_t length(const char *text) {
    size_t size = 0;
    while (text[size]) size++;
    return size;
}

static void append_text(buffer *b, const char *text) { append(b, text, length(text)); }

static void append_escaped(buffer *b, const char *text, size_t size) {
    for (size_t i = 0; i < size; i++) {
        switch (text[i]) {
        case '\\': append(b, "\\\\", 2); break;
        case '\t': append(b, "\\t", 2); break;
        case '\n': append(b, "\\n", 2); break;
        case '\r': append(b, "\\r", 2); break;
        default: append(b, text + i, 1);
        }
    }
}

static void append_number(buffer *b, long number) {
    char digits[24];
    int count = 0;
    do {
        digits[count++] = (char)('0' + number % 10);
        number /= 10;
    } while (number > 0 && count < 24);
    while (count > 0) append(b, &digits[--count], 1);
}

// An exception carries no line, so the line is the tracer's, when the program has one.
// The raw text is what Lean prints for it.
static void send_error(const char *type, const char *message, size_t message_size) {
    const char *path = getenv("INTEROP_CALLS");
    if (!path) return;
    long line = worlds_trace_current_line ? worlds_trace_current_line() : 0;
    buffer b = {0};
    append_text(&b, "@error_raised\truntime\t");
    if (line > 0) append_number(&b, line);
    append_text(&b, "\t");
    append_text(&b, type);
    append_text(&b, "\t");
    append_escaped(&b, message, message_size);
    if (line > 0) append_text(&b, "\tfile\tMain.lean");
    append_text(&b, "\traw\tuncaught exception: ");
    append_escaped(&b, message, message_size);
    append_text(&b, "\n");
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd >= 0 && b.text) {
        const char *text = b.text;
        size_t size = b.size;
        while (size > 0) {
            long written = write(fd, text, size);
            if (written <= 0) break;
            text += written;
            size -= (size_t)written;
        }
    }
    free(b.text);
}

static const char *constructors[] = {
    "alreadyExists", "otherError", "resourceBusy", "resourceVanished", "unsupportedOperation",
    "hardwareFault", "unsatisfiedConstraints", "illegalOperation", "protocolError", "timeExpired",
    "interrupted", "noFileOrDirectory", "invalidArgument", "permissionDenied", "resourceExhausted",
    "inappropriateType", "noSuchThing", "unexpectedEof", "userError",
};

// The generated `main` calls this when `main` throws.
LEAN_EXPORT void lean_io_result_show_error(b_lean_obj_arg result) {
    lean_object *error = lean_io_result_get_error(result);
    unsigned tag = lean_is_scalar(error) ? (unsigned)lean_unbox(error) : lean_ptr_tag(error);
    char type[64] = "IO.Error.";
    const char *name = tag < sizeof constructors / sizeof constructors[0] ? constructors[tag] : "";
    size_t at = length(type);
    for (size_t i = 0; name[i] && at < sizeof type - 1; i++) type[at++] = name[i];
    type[at] = 0;
    lean_inc(error);
    lean_object *message = lean_io_error_to_string(error);
    send_error(type, lean_string_cstr(message), lean_string_size(message) - 1);
    lean_dec(message);
    void (*original)(b_lean_obj_arg) = (void (*)(b_lean_obj_arg))dlsym(RTLD_NEXT, "lean_io_result_show_error");
    if (original) original(result);
}

// A panic prints a message and carries on with a default value in plain Lean. Here a panic
// after the program has started stops it with exit code 1, so the error is the last thing that
// happens. bin/run-program.sh reads the message from the error output and sends it.
LEAN_EXPORT void lean_io_mark_end_initialization(void) {
    void (*original)(void) = (void (*)(void))dlsym(RTLD_NEXT, "lean_io_mark_end_initialization");
    if (original) original();
    lean_set_exit_on_panic(true);
}
