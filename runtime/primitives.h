SR_DECL V sr_unreachable(void) SR_NORETURN;
SR_DECL void sr_keep_constant(V *slot);
SR_DECL void sr_constant_cycle(const char *name) SR_NORETURN;
SR_DECL int sr_valid_utf8(const unsigned char *s, size_t len);
SR_DECL int sr_main(int argc, char **argv, V (*entry)(V));

typedef struct {
  sr_header h;
  V f[1];
} sr_dictionary;

SR_DECL sr_closure sr_equal_closure;
SR_DECL sr_dictionary sr_eq_dictionary;

SR_DECL V sr_concat(int n, const V *parts) __attribute__((noinline));
SR_DECL V sr_text_append(V a, V b);
SR_DECL V sr_show_int(V v) __attribute__((noinline));
SR_DECL V sr_show_float(V v);
SR_DECL V sr_text_byte_length(V text);
SR_DECL V sr_text_byte_at(V offset, V text);
SR_DECL V sr_text_length(V text);
SR_DECL V sr_text_fold(V f, V total, V text);
SR_DECL V sr_text_from_scalar(V scalar);
SR_DECL V sr_text_slice(V start, V stop, V text);
SR_DECL V sr_text_byte_slice(V start, V stop, V text);
SR_DECL V sr_text_lines(V text);
SR_DECL V sr_text_split_once(V separator, V text);
SR_DECL V sr_text_trim(V text);
SR_DECL V sr_text_join(V separator, V parts);

SR_DECL V sr_list_map(V f, V items);
SR_DECL V sr_list_each(V f, V items);
SR_DECL V sr_list_fold(V f, V total, V items);
SR_DECL V sr_list_find(V f, V items);
SR_DECL V sr_list_drop(V count, V items);
SR_DECL V sr_list_append(V a, V b);
SR_DECL V sr_parse_int(V text);
SR_DECL V sr_parse_float(V text);

SR_DECL V sr_bytes_slice(V start, V stop, V bytes);
SR_DECL V sr_bytes_from_list(V values);
SR_DECL V sr_bytes_to_list(V bytes);
SR_DECL V sr_bytes_concat(V parts);
SR_DECL V sr_bytes_from_text(V text);
SR_DECL V sr_bytes_to_text(V bytes);
SR_DECL V sr_show_bytes(V bytes);

SR_DECL V sr_console_print(V text);
SR_DECL V sr_stdout_write(V text);
SR_DECL V sr_stdout_flush(V unit);
SR_DECL V sr_stderr_write(V text);
SR_DECL V sr_clock_now(V unit);
SR_DECL V sr_timer_elapsed(V unit);
SR_DECL V sr_timer_sleep(V span);
SR_DECL V sr_env_get(V name);
SR_DECL V sr_files_read(V path);
SR_DECL V sr_files_write(V path, V text);
SR_DECL V sr_blobs_read(V path);
SR_DECL V sr_blobs_fold(V path, V size, V state, V step);
SR_DECL V sr_blobs_replace(V path, V bytes);
SR_DECL V sr_dirs_current(V unit);
SR_DECL V sr_dirs_entries(V path);
SR_DECL V sr_dirs_kind(V path);
SR_DECL V sr_dirs_create(V path);
