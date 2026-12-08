///|
/// Synchronous moondb connection for Store transactions, which never suspend
/// between begin and commit. Parameters are sent separately through libpq.
pub struct Connection {
  dsn : String
  mut handle : Int64
  mut transaction : Bool
}

///|
pub fn Connection::open(dsn : String) -> Connection raise @moondb.DbError {
  guard !dsn.trim().is_empty() && !dsn.contains("\u0000") else {
    raise @moondb.ConnectError("Invalid PostgreSQL connection string.")
  }
  guard ffi_load() != 0 else {
    raise @moondb.ConnectError("Install the libpq runtime to use PostgreSQL.")
  }
  let handle = ffi_open(@utf8.encode(dsn))
  guard handle != 0L else {
    raise @moondb.ConnectError("Could not connect to PostgreSQL.")
  }
  let connection = { dsn, handle, transaction: false, }
  errdefer ffi_close(handle)
  connection.configure()
  connection
}

///|
fn Connection::configure(self : Connection) -> Unit raise @moondb.DbError {
  self.exec_script(
    "SET client_encoding = 'UTF8'; SET standard_conforming_strings = on; SET bytea_output = 'hex'; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SET search_path = public;",
  )
}

///|
fn Connection::ensure_connected(
  self : Connection,
) -> Unit raise @moondb.DbError {
  guard self.handle != 0L else { raise @moondb.Closed }
  if ffi_connected(self.handle) == 0 {
    guard !self.transaction else {
      raise @moondb.ConnectError(
        "PostgreSQL connection lost during a transaction.",
      )
    }
    let handle = ffi_open(@utf8.encode(self.dsn))
    guard handle != 0L else {
      raise @moondb.ConnectError("Could not reconnect to PostgreSQL.")
    }
    ffi_close(self.handle)
    self.handle = handle
    self.configure()
  }
}

///|
/// Rewrite Store's SQLite-style positional placeholders outside SQL literals.
/// Statements are repository-owned; request input is only passed as parameters.
fn placeholders(sql : String) -> String {
  let chars = sql.to_array()
  let output = StringBuilder()
  let mut quote = None
  let mut next = 1
  let mut i = 0
  while i < chars.length() {
    let ch = chars[i]
    i += 1
    if quote is Some(end) {
      output.write_char(ch)
      if ch == end && chars.get(i) == Some(end) {
        output.write_char(end)
        i += 1
      } else if ch == end {
        quote = None
      }
    } else if ch == '\'' || ch == '"' {
      quote = Some(ch)
      output.write_char(ch)
    } else if ch == '?' {
      let mut index = 0
      while chars.get(i) is Some(digit) && digit.is_ascii_digit() {
        index = index * 10 + digit.to_int() - '0'.to_int()
        i += 1
      }
      let index = if index == 0 { next } else { index }
      next = next.max(index + 1)
      output.write_char('$')
      output.write_string(index.to_string())
    } else {
      output.write_char(ch)
    }
  }
  output.to_string()
}

///|
fn parameter(value : @moondb.Value) -> String? raise @moondb.DbError {
  match value {
    Null => None
    Bool(value) => Some(if value { "true" } else { "false" })
    Int(value) => Some(value.to_string())
    Int64(value) => Some(value.to_string())
    Double(value) => Some(value.to_string())
    Text(value) | Time(value) | Numeric(value) | Json(value) => Some(value)
    Blob(value) => Some("\\x" + @hex.encode(value[:]))
    _ => raise @moondb.TypeError("Unsupported PostgreSQL parameter type.")
  }
}

///|
fn Connection::run(
  self : Connection,
  sql : String,
  params : Array[@moondb.Value],
  script~ : Bool = false,
) -> Int64 raise @moondb.DbError {
  if !script {
    self.ensure_connected()
  }
  let size = params.length()
  let buffer = if size == 0 { 0L } else { ffi_params(size) }
  guard size == 0 || buffer != 0L else {
    raise @moondb.QueryError("Could not allocate PostgreSQL parameters.")
  }
  defer (if buffer != 0L { ffi_free_params(buffer, size) })
  for index, value in params {
    if parameter(value) is Some(value) {
      guard !value.contains("\u0000") else {
        raise @moondb.TypeError("PostgreSQL text cannot contain NUL.")
      }
      guard ffi_bind(buffer, index, @utf8.encode(value)) != 0 else {
        raise @moondb.QueryError("Could not allocate PostgreSQL parameter.")
      }
    }
  }
  let result = ffi_exec(
    self.handle,
    @utf8.encode(if script { sql } else { placeholders(sql) }),
    buffer,
    if script {
      -1
    } else {
      size
    },
  )
  guard result != 0L else {
    raise @moondb.QueryError("PostgreSQL returned no result.")
  }
  let status = ffi_status(result)
  if status != 1 && status != 2 {
    let state = @utf8.decode_lossy(ffi_state(result)[:])
    ffi_clear(result)
    raise @moondb.Server({
      kind: @moondb.classify_sqlstate(state),
      sqlstate: Some(state),
      code: None,
      message: "PostgreSQL statement failed (SQLSTATE " + state + ").",
      detail: None,
      hint: None,
      severity: None,
    })
  }
  result
}

///|
pub fn Connection::exec_script(
  self : Connection,
  sql : String,
) -> Unit raise @moondb.DbError {
  guard self.handle != 0L else { raise @moondb.Closed }
  ffi_clear(self.run(sql, [], script=true))
}

///|
fn read_value(
  result : Int64,
  row : Int32,
  col : Int32,
  oid : Int32,
) -> @moondb.Value raise @moondb.DbError {
  if ffi_null(result, row, col) != 0 {
    return Null
  }
  let value = @utf8.decode_lossy(ffi_value(result, row, col)[:])
  try {
    match oid {
      // SQLite exposes Boolean expressions as integers. Keep the Store's
      // existing row contract so both databases decode the same projections.
      16 => Int(if value == "t" { 1 } else { 0 })
      17 => Blob(@hex.decode(value[2:]))
      20 | 21 | 23 => Int64(@string.parse_int64(value))
      700 | 701 => Double(@string.parse_double(value))
      1700 => Int64(@string.parse_int64(value)) catch { _ => Numeric(value) }
      _ => Text(value)
    }
  } catch {
    _ => raise @moondb.TypeError("Invalid PostgreSQL result value.")
  }
}

///|
pub impl @moondb.Driver for Connection with fn query(self, sql, params) {
  let result = self.run(sql, params)
  defer ffi_clear(result)
  let width = ffi_columns(result)
  let columns = Array::makei(width, index => {
    @utf8.decode_lossy(ffi_name(result, index)[:])
  })
  let types = Array::makei(width, index => ffi_type(result, index))
  let rows : Array[@moondb.Row] = []
  for row in 0..<ffi_rows(result) {
    let values = []
    for col in 0..<width {
      values.push(read_value(result, row, col, types[col]))
    }
    rows.push({ columns, values, })
  }
  rows
}

///|
pub impl @moondb.Driver for Connection with fn execute(self, sql, params) {
  let result = self.run(sql, params)
  defer ffi_clear(result)
  let affected = @utf8.decode_lossy(ffi_affected(result)[:])
  {
    rows_affected: if affected.is_empty() {
      0L
    } else {
      @string.parse_int64(affected) catch {
        _ => raise @moondb.TypeError("Invalid PostgreSQL row count.")
      }
    },
    last_insert_id: 0L,
  }
}

///|
pub impl @moondb.Driver for Connection with fn begin(self) {
  self.ensure_connected()
  self.exec_script("BEGIN;")
  self.transaction = true
}

///|
pub impl @moondb.Driver for Connection with fn commit(self) {
  let result = self.run("COMMIT", [])
  defer ffi_clear(result)
  self.transaction = false
  guard @utf8.decode_lossy(ffi_command(result)[:]) == "COMMIT" else {
    raise @moondb.QueryError("PostgreSQL rolled back the transaction.")
  }
}

///|
pub impl @moondb.Driver for Connection with fn rollback(self) {
  self.transaction = false
  if self.handle != 0L && ffi_connected(self.handle) != 0 {
    self.exec_script("ROLLBACK;")
  }
}

///|
pub impl @moondb.Driver for Connection with fn close(self) {
  if self.handle != 0L {
    ffi_close(self.handle)
    self.handle = 0L
  }
}

///|
pub impl @moondb.Driver for Connection with fn dialect(_) {
  Postgres
}

///|
pub extend Connection with @moondb.Driver::{
  query,
  execute,
  begin,
  commit,
  rollback,
  close,
}
