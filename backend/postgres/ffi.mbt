///|
extern "c" fn ffi_load() -> Int32 = "ourdocs_pq_load"

///|
#borrow(dsn)
extern "c" fn ffi_open(dsn : Bytes) -> Int64 = "ourdocs_pq_open"

///|
extern "c" fn ffi_connected(db : Int64) -> Int32 = "ourdocs_pq_connected"

///|
extern "c" fn ffi_close(db : Int64) -> Unit = "ourdocs_pq_close"

///|
extern "c" fn ffi_params(size : Int32) -> Int64 = "ourdocs_pq_params"

///|
#borrow(value)
extern "c" fn ffi_bind(params : Int64, index : Int32, value : Bytes) -> Int32 = "ourdocs_pq_bind"

///|
extern "c" fn ffi_free_params(params : Int64, size : Int32) -> Unit = "ourdocs_pq_free_params"

///|
#borrow(sql)
extern "c" fn ffi_exec(
  db : Int64,
  sql : Bytes,
  params : Int64,
  size : Int32,
) -> Int64 = "ourdocs_pq_exec"

///|
extern "c" fn ffi_status(result : Int64) -> Int32 = "ourdocs_pq_status"

///|
extern "c" fn ffi_clear(result : Int64) -> Unit = "ourdocs_pq_clear"

///|
extern "c" fn ffi_state(result : Int64) -> Bytes = "ourdocs_pq_state"

///|
extern "c" fn ffi_command(result : Int64) -> Bytes = "ourdocs_pq_command"

///|
extern "c" fn ffi_affected(result : Int64) -> Bytes = "ourdocs_pq_affected"

///|
extern "c" fn ffi_rows(result : Int64) -> Int32 = "ourdocs_pq_rows"

///|
extern "c" fn ffi_columns(result : Int64) -> Int32 = "ourdocs_pq_columns"

///|
extern "c" fn ffi_name(result : Int64, col : Int32) -> Bytes = "ourdocs_pq_name"

///|
extern "c" fn ffi_type(result : Int64, col : Int32) -> Int32 = "ourdocs_pq_type"

///|
extern "c" fn ffi_null(result : Int64, row : Int32, col : Int32) -> Int32 = "ourdocs_pq_null"

///|
extern "c" fn ffi_value(result : Int64, row : Int32, col : Int32) -> Bytes = "ourdocs_pq_value"
