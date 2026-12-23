///|
fn sql_identifier(value : String) -> String {
  "\"" + value.replace_all(old="\"", new="\"\"") + "\""
}

///|
let migration_rowids : Array[String] = [
  "documents", "attachment_upload_attempts", "document_share_links", "document_space_join_links",
  "document_comment_threads", "document_comment_messages",
]

///|
let migration_ids : Array[String] = [
  "document_mentions", "document_comment_notifications", "comment_import_authors",
]

///|
fn copy_sqlite_table(
  target : Database,
  source : @moonsqlite.SqliteDriver,
  table : String,
  has_rowid : Bool,
) -> Int64 raise {
  let quoted_table = sql_identifier(table)
  let prefix = if has_rowid { "rowid, " } else { "" }
  let cursor = source.query_stream(
    "SELECT " + prefix + "* FROM " + quoted_table,
    [],
  )
  defer cursor.close()
  let mut count = 0L
  let mut statement = ""
  while cursor.next() is Some(row) {
    if statement == "" {
      let columns = row.columns.map(sql_identifier).join(", ")
      let parameters = Array::make(row.width(), "?").join(", ")
      statement = "INSERT INTO " +
        quoted_table +
        " (" +
        columns +
        ") VALUES (" +
        parameters +
        ")"
    }
    let affected = target.execute(statement, row.values) catch {
      error => fail("Could not import row \{count + 1L} of \{table}: \{error}")
    }
    guard affected.rows_affected == 1L else {
      fail("Unexpected row count while importing \{table}.")
    }
    count += 1L
  }
  count
}

///|
fn restart_migrated_identity(
  target : Database,
  source : @moonsqlite.SqliteDriver,
  has_sqlite_sequences : Bool,
  table : String,
  column : String,
) -> Unit raise {
  let quoted = sql_identifier(table)
  let maximum = target.query(
    "SELECT COALESCE(MAX(" + column + "),0) FROM " + quoted,
    [],
  )[0].int64(0)
  // SQLite AUTOINCREMENT remembers deleted IDs. Keep the sequence above that
  // high-water mark so a previously delivered notification ID is never reused.
  let high_water = if column == "id" && has_sqlite_sequences {
    source.query(
      "SELECT COALESCE(MAX(seq),0) FROM sqlite_sequence WHERE name=?",
      [Text(table)],
    )[0].int64(0)
  } else {
    0L
  }
  let next = maximum.max(high_water) + 1L
  guard next > 0L else { fail("Identity exhausted for \{table}.") }
  target.exec_script(
    "ALTER TABLE " +
    quoted +
    " ALTER COLUMN " +
    column +
    " RESTART WITH " +
    next.to_string(),
  )
}

///|
/// Copy a backed-up SQLite database into an empty PostgreSQL database. The
/// source is queried in a single read transaction. A trial import also checks
/// deferred constraints and rolls back all copied data and identity changes.
pub fn Store::import_sqlite_snapshot(
  self : Store,
  path : String,
  apply~ : Bool = false,
) -> Map[String, Int64] raise {
  guard self.db.is_postgres() else {
    fail("Set OURDOCS_PG_DSN to the PostgreSQL destination.")
  }
  let source = @moonsqlite.SqliteDriver::open(path)
  defer source.close()
  source.exec_script("PRAGMA query_only = ON; PRAGMA trusted_schema = OFF;")
  source.begin()
  defer (source.rollback() catch { _ => () })
  let version = source.query("PRAGMA user_version", [])[0].int(0)
  guard version <= 17 else { fail("The SQLite backup uses a newer schema.") }
  let source_tables = source
    .query("SELECT name FROM sqlite_schema WHERE type='table' ORDER BY name", [])
    .map(row => row.text(0))
  guard source_tables.contains("spaces") &&
    source_tables.contains("users") &&
    source_tables.contains("documents") else {
    fail("The source is not an OurDocs SQLite backup.")
  }
  guard source.query("PRAGMA integrity_check", []) is [row] &&
    row.text(0) == "ok" else {
    fail("The SQLite backup failed its integrity check.")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let tables = self.db
    .query(
      "SELECT tablename FROM pg_tables WHERE schemaname=current_schema() AND tablename NOT IN ('ourdocs_schema','database_migrations','document_search','document_search_blocks') ORDER BY tablename",
      [],
    )
    .map(row => row.text(0))
  for table in source_tables {
    guard table.has_prefix("sqlite_") ||
      table == "document_search" ||
      table == "document_search_blocks" ||
      table == "database_migrations" ||
      tables.contains(table) else {
      fail("Unexpected SQLite table: \{table}.")
    }
  }
  // Check emptiness while holding write locks, including against single
  // statement writes that do not use the Store transaction lock.
  guard !tables.is_empty() else {
    fail("PostgreSQL application schema is missing.")
  }
  self.db.exec_script(
    "LOCK TABLE " +
    tables.map(sql_identifier).join(", ") +
    " IN SHARE ROW EXCLUSIVE MODE;",
  )
  // Refuse overlay imports. An otherwise empty server may already have
  // registered its attachment stores, which are checked against the backup.
  for table in tables {
    if table != "attachment_stores" &&
      !self.db
      .query("SELECT 1 FROM " + sql_identifier(table) + " LIMIT 1", [])
      .is_empty() {
      fail("The PostgreSQL destination is not empty (\{table}).")
    }
  }
  let configured_stores = self.db.query(
    "SELECT id,identity FROM attachment_stores",
    [],
  )
  self.db.exec_script(
    "SET CONSTRAINTS ALL DEFERRED; ALTER TABLE account_profiles DISABLE TRIGGER account_profiles_record_email; DELETE FROM attachment_stores;",
  )
  let counts = Map([])
  for table in tables {
    if source_tables.contains(table) {
      counts[table] = copy_sqlite_table(
        self.db,
        source,
        table,
        migration_rowids.contains(table),
      )
    }
  }
  for store in configured_stores {
    self.register_attachment_store(store.text(0), store.text(1))
  }
  self.db.exec_script(
    "SET CONSTRAINTS ALL IMMEDIATE; ALTER TABLE account_profiles ENABLE TRIGGER account_profiles_record_email;",
  )
  self.db.execute(
    "INSERT INTO account_emails(email,user_id,verified_at) SELECT email,user_id,verified_at FROM account_profiles WHERE verified_at>0 ON CONFLICT(email) DO NOTHING",
    [],
  )
  |> ignore
  self.initialize_document_order()
  self.ensure_demo_space_owners()
  self.backfill_document_search() |> ignore
  let has_sqlite_sequences = source_tables.contains("sqlite_sequence")
  for table in migration_rowids {
    restart_migrated_identity(
      self.db,
      source,
      has_sqlite_sequences,
      table,
      "rowid",
    )
  }
  for table in migration_ids {
    restart_migrated_identity(
      self.db,
      source,
      has_sqlite_sequences,
      table,
      "id",
    )
  }
  if apply {
    self.db.commit()
    committed = true
  }
  counts
}
