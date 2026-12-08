/* The native adapter only marshals MoonBit bytes to libpq. Load libpq on demand
   so the SQLite preview and unit tests do not require a PostgreSQL installation. */
#include <dlfcn.h>
#include <moonbit.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct pg_conn PGconn;
typedef struct pg_result PGresult;
#define LIBPQ_SYMBOLS(X) \
  X(PGconn *, PQconnectdbParams, (const char *const *, const char *const *, int)) \
  X(int, PQstatus, (const PGconn *)) \
  X(void, PQfinish, (PGconn *)) \
  X(PGresult *, PQexec, (PGconn *, const char *)) \
  X(PGresult *, PQexecParams, (PGconn *, const char *, int, const unsigned int *, const char *const *, const int *, const int *, int)) \
  X(int, PQresultStatus, (const PGresult *)) \
  X(void, PQclear, (PGresult *)) \
  X(char *, PQresultErrorField, (const PGresult *, int)) \
  X(char *, PQcmdTuples, (PGresult *)) \
  X(char *, PQcmdStatus, (PGresult *)) \
  X(int, PQntuples, (const PGresult *)) \
  X(int, PQnfields, (const PGresult *)) \
  X(char *, PQfname, (const PGresult *, int)) \
  X(unsigned int, PQftype, (const PGresult *, int)) \
  X(int, PQgetisnull, (const PGresult *, int, int)) \
  X(int, PQgetlength, (const PGresult *, int, int)) \
  X(char *, PQgetvalue, (const PGresult *, int, int))

#define DECLARE(ret, name, args) static ret (*name) args;
LIBPQ_SYMBOLS(DECLARE)
#undef DECLARE

static int load_libpq(void) {
  static void *library = NULL;
  if (library) return 1;
#ifdef __APPLE__
  const char *names[] = {
    "libpq.5.dylib",
    "/opt/homebrew/opt/libpq/lib/libpq.5.dylib",
    "/usr/local/opt/libpq/lib/libpq.5.dylib",
    NULL
  };
#else
  const char *names[] = {"libpq.so.5", NULL};
#endif
  const char *override = getenv("OURDOCS_LIBPQ_PATH");
  if (override && *override) {
    library = dlopen(override, RTLD_NOW | RTLD_LOCAL);
  } else {
    for (int i = 0; names[i] && !library; i++) {
      library = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    }
  }
  if (!library) return 0;
#define LOAD(ret, name, args) \
  name = (ret (*) args)dlsym(library, #name); \
  if (!name) { dlclose(library); library = NULL; return 0; }
  LIBPQ_SYMBOLS(LOAD)
#undef LOAD
  return 1;
}

static char *c_string(moonbit_bytes_t input) {
  size_t size = Moonbit_array_length(input);
  char *output = malloc(size + 1);
  if (!output) return NULL;
  memcpy(output, input, size);
  output[size] = '\0';
  return output;
}

static moonbit_bytes_t copy_bytes(const char *input, int size) {
  moonbit_bytes_t result = moonbit_make_bytes(size, 0);
  if (size) memcpy(result, input, size);
  return result;
}

static moonbit_bytes_t copy_string(const char *input) {
  return copy_bytes(input, input ? (int)strlen(input) : 0);
}

int32_t ourdocs_pq_load(void) { return load_libpq(); }

int64_t ourdocs_pq_open(moonbit_bytes_t dsn) {
  char *text = c_string(dsn);
  if (!text) return 0;
  const char *keys[] = {"connect_timeout", "dbname", NULL};
  const char *values[] = {"5", text, NULL};
  PGconn *db = PQconnectdbParams(keys, values, 1);
  free(text);
  if (db && PQstatus(db) != 0) {
    PQfinish(db);
    return 0;
  }
  return (int64_t)(intptr_t)db;
}

int32_t ourdocs_pq_connected(int64_t db) {
  return PQstatus((PGconn *)(intptr_t)db) == 0;
}

void ourdocs_pq_close(int64_t db) { PQfinish((PGconn *)(intptr_t)db); }

int64_t ourdocs_pq_params(int32_t size) {
  return (int64_t)(intptr_t)calloc((size_t)size, sizeof(char *));
}

int32_t ourdocs_pq_bind(int64_t params, int32_t index, moonbit_bytes_t value) {
  char **values = (char **)(intptr_t)params;
  values[index] = c_string(value);
  return values[index] != NULL;
}

void ourdocs_pq_free_params(int64_t params, int32_t size) {
  char **values = (char **)(intptr_t)params;
  for (int32_t i = 0; i < size; i++) free(values[i]);
  free(values);
}

int64_t ourdocs_pq_exec(int64_t db, moonbit_bytes_t sql, int64_t params, int32_t size) {
  char *text = c_string(sql);
  if (!text) return 0;
  PGconn *conn = (PGconn *)(intptr_t)db;
  PGresult *result = size < 0
    ? PQexec(conn, text)
    : PQexecParams(conn, text, size, NULL, (const char *const *)(intptr_t)params, NULL, NULL, 0);
  free(text);
  return (int64_t)(intptr_t)result;
}

#define RESULT ((PGresult *)(intptr_t)result)
int32_t ourdocs_pq_status(int64_t result) { return PQresultStatus(RESULT); }
void ourdocs_pq_clear(int64_t result) { PQclear(RESULT); }
moonbit_bytes_t ourdocs_pq_state(int64_t result) { return copy_string(PQresultErrorField(RESULT, 'C')); }
moonbit_bytes_t ourdocs_pq_command(int64_t result) { return copy_string(PQcmdStatus(RESULT)); }
moonbit_bytes_t ourdocs_pq_affected(int64_t result) { return copy_string(PQcmdTuples(RESULT)); }
int32_t ourdocs_pq_rows(int64_t result) { return PQntuples(RESULT); }
int32_t ourdocs_pq_columns(int64_t result) { return PQnfields(RESULT); }
moonbit_bytes_t ourdocs_pq_name(int64_t result, int32_t col) { return copy_string(PQfname(RESULT, col)); }
int32_t ourdocs_pq_type(int64_t result, int32_t col) { return (int32_t)PQftype(RESULT, col); }
int32_t ourdocs_pq_null(int64_t result, int32_t row, int32_t col) { return PQgetisnull(RESULT, row, col); }
moonbit_bytes_t ourdocs_pq_value(int64_t result, int32_t row, int32_t col) {
  return copy_bytes(PQgetvalue(RESULT, row, col), PQgetlength(RESULT, row, col));
}
