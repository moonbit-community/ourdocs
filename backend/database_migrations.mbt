///|
let database_migration_schema : String =
  #|CREATE TABLE IF NOT EXISTS database_migrations (version INTEGER PRIMARY KEY);

///|
fn Store::record_database_migration(self : Store) -> Unit raise {
  self.db.exec_script(database_migration_schema)
  self.db.execute("INSERT INTO database_migrations(version) VALUES(1)", [])
  |> ignore
}

///|
/// Upgrade existing databases explicitly, outside the HTTP server lifecycle.
pub fn Store::migrate_database(self : Store) -> Int32 raise {
  self.db.begin_write()
  errdefer (self.db.rollback() catch { _ => () })
  self.db.exec_script(database_migration_schema)
  let pending = self.db
    .query("SELECT 1 FROM database_migrations WHERE version=1", [])
    .is_empty()
  if pending {
    if self.db.is_postgres() {
      self.db.exec_script(mcp_token_schema)
      self.upgrade_postgres_comment_notifications()
    } else {
      self.install_sqlite_schema()
      self.upgrade_sqlite_notifications()
      if self.db.query("PRAGMA user_version", [])[0].int(0) < 2 {
        self.db.exec_script("PRAGMA user_version = 2;")
      }
    }
    self.initialize_document_order()
    self.ensure_demo_space_owners()
    self.upgrade_document_search()
  }
  if self.db.is_postgres() &&
    self.db
    .query("SELECT 1 FROM database_migrations WHERE version=2", [])
    .is_empty() {
    self.db.exec_script(
      "ALTER TABLE document_states DROP CONSTRAINT IF EXISTS document_states_schema_version_check; " +
      "ALTER TABLE document_states ADD CONSTRAINT document_states_schema_version_check CHECK (schema_version BETWEEN 1 AND 14);",
    )
    self.db.execute("INSERT INTO database_migrations(version) VALUES(2)", [])
    |> ignore
  }
  if self.db.is_postgres() &&
    self.db
    .query("SELECT 1 FROM database_migrations WHERE version=3", [])
    .is_empty() {
    self.db.exec_script(
      "ALTER TABLE document_states DROP CONSTRAINT IF EXISTS document_states_schema_version_check; " +
      "ALTER TABLE document_states ADD CONSTRAINT document_states_schema_version_check CHECK (schema_version BETWEEN 1 AND 15);",
    )
    self.db.execute("INSERT INTO database_migrations(version) VALUES(3)", [])
    |> ignore
  }
  if self.db.is_postgres() &&
    self.db
    .query("SELECT 1 FROM database_migrations WHERE version=4", [])
    .is_empty() {
    self.db.exec_script(
      "ALTER TABLE document_states DROP CONSTRAINT IF EXISTS document_states_schema_version_check; " +
      "ALTER TABLE document_states ADD CONSTRAINT document_states_schema_version_check CHECK (schema_version BETWEEN 1 AND 16);",
    )
    self.db.execute("INSERT INTO database_migrations(version) VALUES(4)", [])
    |> ignore
  }
  self.install_document_search_bm25()
  // An older binary can run after a health rollback and rewrite the flattened
  // index. Rebuild only when that compatibility path has run.
  let rebuild_search = pending ||
    !self.db
    .query("SELECT 1 FROM document_search WHERE revision<>-1 LIMIT 1", [])
    .is_empty()
  let indexed = if rebuild_search { self.backfill_document_search() } else { 0 }
  if pending {
    self.record_database_migration()
  }
  self.db.commit()
  indexed
}
