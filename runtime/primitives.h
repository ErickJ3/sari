VX_DECL V vx_unreachable(void) VX_NORETURN;
VX_DECL void vx_keep_constant(V *slot);
VX_DECL void vx_constant_cycle(const char *name) VX_NORETURN;
VX_DECL int vx_valid_utf8(const unsigned char *s, size_t len);
VX_DECL int vx_main(int argc, char **argv, V (*entry)(V));

typedef struct {
  vx_header h;
  V f[1];
} vx_dictionary;

VX_DECL vx_closure vx_equal_closure;
VX_DECL vx_dictionary vx_eq_dictionary;

VX_DECL V vx_concat(int n, const V *parts) __attribute__((noinline));
VX_DECL V vx_text_append(V a, V b);
VX_DECL V vx_show_int(V v) __attribute__((noinline));
VX_DECL V vx_show_float(V v);
VX_DECL V vx_text_byte_length(V text);
VX_DECL V vx_text_byte_at(V offset, V text);
VX_DECL V vx_text_length(V text);
VX_DECL V vx_text_fold(V f, V total, V text);
VX_DECL V vx_text_from_scalar(V scalar);
VX_DECL V vx_text_slice(V start, V stop, V text);
VX_DECL V vx_text_byte_slice(V start, V stop, V text);
VX_DECL V vx_text_lines(V text);
VX_DECL V vx_text_split_once(V separator, V text);
VX_DECL V vx_text_trim(V text);
VX_DECL V vx_text_join(V separator, V parts);

VX_DECL V vx_list_map(V f, V items);
VX_DECL V vx_list_each(V f, V items);
VX_DECL V vx_list_fold(V f, V total, V items);
VX_DECL V vx_list_find(V f, V items);
VX_DECL V vx_list_drop(V count, V items);
VX_DECL V vx_list_append(V a, V b);
VX_DECL V vx_parse_int(V text);
VX_DECL V vx_parse_float(V text);

VX_DECL V vx_bytes_slice(V start, V stop, V bytes);
VX_DECL V vx_bytes_from_list(V values);
VX_DECL V vx_bytes_to_list(V bytes);
VX_DECL V vx_bytes_concat(V parts);
VX_DECL V vx_bytes_from_text(V text);
VX_DECL V vx_bytes_to_text(V bytes);
VX_DECL V vx_show_bytes(V bytes);

VX_DECL V vx_console_print(V text);
VX_DECL V vx_stdout_write(V text);
VX_DECL V vx_stdout_flush(V unit);
VX_DECL V vx_stderr_write(V text);
VX_DECL V vx_clock_now(V unit);
VX_DECL V vx_timer_elapsed(V unit);
VX_DECL V vx_timer_sleep(V span);
VX_DECL V vx_env_get(V name);
VX_DECL V vx_files_read(V path);
VX_DECL V vx_files_write(V path, V text);
VX_DECL V vx_blobs_read(V path);
VX_DECL V vx_blobs_fold(V path, V size, V state, V step);
VX_DECL V vx_blobs_replace(V path, V bytes);
VX_DECL V vx_dirs_current(V unit);
VX_DECL V vx_dirs_entries(V path);
VX_DECL V vx_dirs_kind(V path);
VX_DECL V vx_dirs_create(V path);
VX_DECL V vx_process_run_command(V command);
VX_DECL V vx_stdin_line(V unit);

#ifdef VX_NET
VX_DECL V vx_net_get(V url);
VX_DECL V vx_fetch_get_all(V limit, V deadline, V requests);
#endif

/* Every unit refers to a symbol whose name spells its configuration, and
   only the owner defines it: units built with another VX_MAX_ARGS,
   VX_CONSTANTS, tag, debug, pool or Net setting fail to link instead of
   sharing state of another shape. */
#ifndef VX_SINGLE_UNIT
#define VX_JOIN_(a, b) a##_##b
#define VX_JOIN(a, b) VX_JOIN_(a, b)
#ifdef VX_DEBUG
#define VX_CONFIG_DEBUG 1
#else
#define VX_CONFIG_DEBUG 0
#endif
#ifdef VX_POOL_WORDS
#define VX_CONFIG_POOL VX_POOL_WORDS
#else
#define VX_CONFIG_POOL 0
#endif
#ifdef VX_NET
#define VX_CONFIG_NET 1
#else
#define VX_CONFIG_NET 0
#endif
#define VX_CONFIG_SYMBOL                                                       \
  VX_JOIN(VX_JOIN(VX_JOIN(VX_CONFIG, VX_CONFIG_DEBUG), VX_CONFIG_POOL),        \
          VX_CONFIG_NET)
extern const char VX_CONFIG_SYMBOL;
__attribute__((used)) static const char *const vx_config_check =
    &VX_CONFIG_SYMBOL;
#endif
