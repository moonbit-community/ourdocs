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
/// Use a dedicated PostgreSQL database. Schema setup is transactional and
/// protected by the same lock as Store maintenance commands.
pub fn Store::open_postgres(dsn : String) -> Store raise {
  let db = PostgreSQL(@postgres.Connection::open(dsn))
  errdefer db.close()
  db.begin()
  let mut committed = false
  defer (if !committed { db.rollback() catch { _ => () } })
  db.exec_script(
    "CREATE TABLE IF NOT EXISTS ourdocs_schema (id integer PRIMARY KEY CHECK(id=1), version integer NOT NULL);",
  )
  match db.query("SELECT version FROM ourdocs_schema WHERE id=1", []) {
    [] => {
      db.exec_script(postgres_schema)
      db.execute("INSERT INTO ourdocs_schema(id,version) VALUES(1,2)", [])
      |> ignore
    }
    [row] if row.int(0) == 1 =>
      db.exec_script(
        (
          #|ALTER TABLE document_comment_notifications
          #|  DROP CONSTRAINT document_comment_notifications_kind_check,
          #|  ADD CONSTRAINT document_comment_notifications_kind_check CHECK(kind IN ('comment', 'reply', 'mention'));
          #|UPDATE ourdocs_schema SET version = 2 WHERE id = 1;
        ),
      )
    [row] if row.int(0) == 2 => ()
    _ => fail("Unsupported OurDocs PostgreSQL schema version.")
  }
  db.exec_script(mcp_token_schema)
  let store = { db, }
  store.refresh_document_search()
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
