///|
enum Database {
  SQLite(@moonsqlite.SqliteDriver)
  PostgreSQL(@postgres.Connection)
}

///|
fn Database::is_postgres(self : Database) -> Bool {
  self is PostgreSQL(_)
}

///|
fn Database::query(
  self : Database,
  sql : String,
  params : Array[@moondb.Value],
) -> Array[@moondb.Row] raise @moondb.DbError {
  match self {
    SQLite(db) => db.query(sql, params)
    PostgreSQL(db) => db.query(sql, params)
  }
}

///|
fn Database::execute(
  self : Database,
  sql : String,
  params : Array[@moondb.Value],
) -> @moondb.ExecResult raise @moondb.DbError {
  match self {
    SQLite(db) => db.execute(sql, params)
    PostgreSQL(db) => db.execute(sql, params)
  }
}

///|
fn Database::exec_script(
  self : Database,
  sql : String,
) -> Unit raise @moondb.DbError {
  match self {
    SQLite(db) => db.exec_script(sql)
    PostgreSQL(db) => db.exec_script(sql)
  }
}

///|
fn Database::begin(self : Database) -> Unit raise @moondb.DbError {
  match self {
    SQLite(db) => db.begin()
    PostgreSQL(db) => {
      db.begin()
      errdefer (db.rollback() catch { _ => () })
      // Store has a single connection per process. Serialize its compound
      // read-modify-write operations across the server and maintenance tools.
      db.query("SELECT pg_advisory_xact_lock(913660001)", []) |> ignore
    }
  }
}

///|
fn Database::begin_write(self : Database) -> Unit raise @moondb.DbError {
  match self {
    SQLite(db) => db.exec_script("BEGIN IMMEDIATE;")
    PostgreSQL(_) => self.begin()
  }
}

///|
fn Database::commit(self : Database) -> Unit raise @moondb.DbError {
  match self {
    SQLite(db) => db.commit()
    PostgreSQL(db) => db.commit()
  }
}

///|
fn Database::rollback(self : Database) -> Unit raise @moondb.DbError {
  match self {
    SQLite(db) => db.rollback()
    PostgreSQL(db) => db.rollback()
  }
}

///|
fn Database::close(self : Database) -> Unit {
  match self {
    SQLite(db) => db.close()
    PostgreSQL(db) => db.close()
  }
}

///|
/// Open the configured PostgreSQL database without schema checks.
pub fn Store::open_postgres(dsn : String) -> Store raise {
  let db = PostgreSQL(@postgres.Connection::open(dsn))
  { db, }
}

///|
/// Initialize a new PostgreSQL database and verify its schema before applying
/// explicit database migrations.
pub fn Store::open_postgres_for_migration(dsn : String) -> Store raise {
  let store = Store::open_postgres(dsn)
  let db = store.db
  db.begin()
  let mut committed = false
  defer (if !committed { db.rollback() catch { _ => () } })
  if db.query(
      "SELECT CASE WHEN to_regclass('ourdocs_schema') IS NULL THEN 1 ELSE 0 END",
      [],
    )[0].int(0) ==
    1 {
    db.exec_script(
      "CREATE TABLE ourdocs_schema (id integer PRIMARY KEY CHECK(id=1), version integer NOT NULL);",
    )
    db.exec_script(postgres_schema)
    db.exec_script(mcp_token_schema)
    store.install_document_search()
    store.record_database_migration()
    db.execute("INSERT INTO ourdocs_schema(id,version) VALUES(1,1)", [])
    |> ignore
  } else {
    guard db.query("SELECT version FROM ourdocs_schema WHERE id=1", []) is [row] &&
      row.int(0) == 1 else {
      fail("Unsupported OurDocs PostgreSQL schema version.")
    }
  }
  db.commit()
  committed = true
  store
}

///|
/// Keep local fixtures usable without a separate service. An explicitly
/// configured PostgreSQL connection always takes precedence.
pub fn Store::open_configured(sqlite_path : String) -> Store raise {
  match @env.get_env_var("OURDOCS_PG_DSN") {
    Some(dsn) => Store::open_postgres(dsn)
    None => Store::open(sqlite_path)
  }
}
