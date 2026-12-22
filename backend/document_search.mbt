///|
#derive(ToJson)
pub(all) struct SearchFragment {
  text : String
  matched : Bool
}

///|
#derive(ToJson)
pub(all) struct SearchBlockMatch {
  block_id : String
  snippet : Array[SearchFragment]
}

///|
#derive(ToJson)
pub(all) struct SearchCommentMatch {
  thread : String
  snippet : Array[SearchFragment]
}

///|
#derive(ToJson)
pub(all) struct DocumentSearchResult {
  id : String
  title : String
  updated_at : String
  title_match : Array[SearchFragment]
  snippet : Array[SearchFragment]
  comment_thread : String?
  blocks : Array[SearchBlockMatch]
  comment : SearchCommentMatch?
}

///|
let document_search_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_search (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  space_id TEXT NOT NULL,
  #|  title TEXT NOT NULL,
  #|  body TEXT NOT NULL,
  #|  revision BIGINT NOT NULL,
  #|  blocks_revision BIGINT
  #|);
  #|CREATE INDEX IF NOT EXISTS document_search_space ON document_search(space_id);
  #|CREATE TABLE IF NOT EXISTS document_search_blocks (
  #|  id TEXT PRIMARY KEY,
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #|  block_id TEXT NOT NULL,
  #|  position INTEGER NOT NULL,
  #|  body TEXT NOT NULL
  #|);
  #|CREATE INDEX IF NOT EXISTS document_search_blocks_document ON document_search_blocks(document_id);

///|
fn search_text(text : String) -> String {
  text
  .replace_all(old="\u0000", new=" ")
  .replace_all(old="\u0001", new=" ")
  .replace_all(old="\u0002", new=" ")
  .replace_all(old="\uFFFC", new=" ")
}

///|
fn Store::index_document_blocks(
  self : Store,
  id : String,
  blocks : Array[(String, String)],
  revision : Int32,
  reconcile~ : Bool = false,
) -> Unit raise {
  // A retained release will rebuild its flattened body after rollback.
  let updated = self.db.execute(
    (
      #|INSERT INTO document_search(document_id,space_id,title,body,revision,blocks_revision)
      #|SELECT id,space_id,title,'',-1,? FROM documents WHERE id=?
      #|ON CONFLICT(document_id) DO UPDATE SET space_id=excluded.space_id,
      #|title=excluded.title,body='',revision=-1,blocks_revision=excluded.blocks_revision
      #|WHERE COALESCE(document_search.blocks_revision,-1)<=excluded.blocks_revision OR CAST(? AS INTEGER)=1
    ),
    [Int(revision), Text(id), Int(if reconcile { 1 } else { 0 })],
  )
  guard updated.rows_affected == 1L else { return }
  self.db.execute("DELETE FROM document_search_blocks WHERE document_id=?", [
    Text(id),
  ])
  |> ignore
  let values : Array[String] = []
  let params : Array[@moondb.Value] = []
  for position, block in blocks {
    let body = search_text(block.1)
    guard !body.trim().is_empty() else { continue }
    values.push("(?,?,?,?,?)")
    params.push(Text(token_hash(Json([Json(id), Json(block.0)]).stringify())))
    params.push(Text(id))
    // IDs are opaque and can contain characters PostgreSQL text cannot store.
    params.push(Text(Json(block.0).stringify()))
    params.push(Int(position))
    params.push(Text(body))
    if values.length() == 100 {
      self.insert_search_blocks(values, params)
      values.clear()
      params.clear()
    }
  }
  if !values.is_empty() {
    self.insert_search_blocks(values, params)
  }
}

///|
fn Store::insert_search_blocks(
  self : Store,
  values : Array[String],
  params : Array[@moondb.Value],
) -> Unit raise {
  self.db.execute(
    "INSERT INTO document_search_blocks(id,document_id,block_id,position,body) VALUES " +
    values.join(","),
    params,
  )
  |> ignore
}

///|
fn document_search_blocks(document : @core.Document) -> Array[(String, String)] {
  document
  .leaves()
  .map(leaf => {
    (
      leaf.id,
      match leaf.kind {
        Attachment(attrs) => attrs.filename
        _ => leaf.text
      },
    )
  })
}

///|
fn Store::install_document_search(self : Store) -> Unit raise {
  self.db.exec_script(document_search_schema)
  self.install_document_search_bm25()
}

///|
fn Store::install_document_search_bm25(self : Store) -> Unit raise {
  if self.db.is_postgres() && self.has_paradedb() {
    self.db.exec_script(
      (
        #|CREATE INDEX IF NOT EXISTS document_search_bm25 ON document_search
        #|USING paradedb(document_id, (space_id::pdb.literal), (title::pdb.jieba), (body::pdb.jieba));
        #|CREATE INDEX IF NOT EXISTS document_search_blocks_bm25 ON document_search_blocks
        #|USING paradedb(id, (document_id::pdb.literal), (body::pdb.jieba));
        #|CREATE INDEX IF NOT EXISTS document_comment_search_bm25 ON document_comment_messages
        #|USING paradedb(id, (body::pdb.jieba));
      ),
    )
  }
}

///|
fn Store::upgrade_document_search(self : Store) -> Unit raise {
  self.db.exec_script(document_search_schema)
  if self.db.is_postgres() {
    self.db.exec_script(
      "ALTER TABLE document_search ADD COLUMN IF NOT EXISTS blocks_revision BIGINT;",
    )
  } else if self.db
    .query(
      "SELECT 1 FROM pragma_table_info('document_search') WHERE name='blocks_revision'",
      [],
    )
    .is_empty() {
    self.db.exec_script(
      "ALTER TABLE document_search ADD COLUMN blocks_revision BIGINT;",
    )
  }
}

///|
fn Store::index_missing_search_batch(self : Store) -> Int32 raise {
  let rows = self.db.query(
    (
      #|SELECT d.id,COALESCE(c.revision,0) AS revision,c.state
      #|FROM documents d LEFT JOIN document_states c ON c.document_id=d.id
      #|LEFT JOIN document_search s ON s.document_id=d.id
      #|WHERE s.blocks_revision IS NULL OR s.blocks_revision<>COALESCE(c.revision,0)
      #|ORDER BY d.id LIMIT 16
    ),
    [],
  )
  for row in rows {
    let id = row.text_by("id")
    let revision = row.int_by("revision")
    let blocks = if revision == 0 {
      self.legacy_blocks(id).map(block => (block.id, block.content))
    } else {
      match
        @collab.Session::join(
          client_id=fresh_client(),
          row.blob_by("state"),
          read_only=true,
        ) {
        Ok(session) => {
          defer session.destroy()
          document_search_blocks(session.view().snapshot.document)
        }
        Err(_) => {
          // Keep the title searchable and leave the saved state untouched.
          eprintln("Could not index the body of document \{id}.")
          []
        }
      }
    }
    self.index_document_blocks(id, blocks, revision, reconcile=true)
  }
  rows.length()
}

///|
fn Store::backfill_document_search(self : Store) -> Int32 raise {
  let mut count = 0
  while self.index_missing_search_batch() is batch && batch > 0 {
    count += batch
  }
  count
}

///|
fn Store::has_paradedb(self : Store) -> Bool raise {
  !self.db
  .query("SELECT 1 FROM pg_extension WHERE extname='pg_search'", [])
  .is_empty()
}

///|
fn search_fragments(snippet : String, escaped : Bool) -> Array[SearchFragment] {
  let fragments : Array[SearchFragment] = []
  fn add(value : String, matched : Bool) {
    // ParadeDB escapes snippets for HTML. The API returns plain text, which
    // the views render as text nodes independently of the highlight spans.
    let text = if escaped {
      value
      .replace_all(old="&lt;", new="<")
      .replace_all(old="&gt;", new=">")
      .replace_all(old="&quot;", new="\"")
      .replace_all(old="&#x27;", new="'")
      .replace_all(old="&#x2F;", new="/")
      .replace_all(old="&amp;", new="&")
    } else {
      value
    }
    fragments.push({ text, matched, })
  }
  let mut matched = false
  let mut current = StringBuilder()
  for ch in snippet {
    if ch == '\u0001' || ch == '\u0002' {
      if !current.is_empty() {
        add(current.to_string(), matched)
      }
      current = StringBuilder()
      matched = ch == '\u0001'
    } else {
      current.write_char(ch)
    }
  }
  if !current.is_empty() {
    add(current.to_string(), matched)
  }
  fragments
}

///|
let document_search_membership =
  #| JOIN space_members member ON member.space_id=d.space_id AND member.user_id=?1
  #| WHERE d.space_id=?2
  #| AND NOT EXISTS(SELECT 1 FROM document_trash trash WHERE trash.document_id=d.id)

///|
fn document_search_hits(
  source : String,
  field : String,
  key : String,
  priority : Int32,
  block : String,
  thread : String,
  order : String,
  indexed : Bool,
  character : String,
) -> String {
  let title = priority == 0
  let matched = if indexed {
    "array_remove(regexp_replace(CAST(?3 AS TEXT), '[[:space:]]+', ' ', 'g')::pdb.jieba::text[], ' ')"
  } else {
    "lower(?3)"
  }
  let position = "instr(lower(" + field + "),lower(?3))"
  let score = if indexed { "pdb.score(" + key + ")" } else { "0" }
  let context_start = "CASE WHEN " +
    position +
    ">49 THEN " +
    position +
    "-48 ELSE 1 END"
  let skip_partial_word = "CASE WHEN " +
    context_start +
    ">1 AND substr(" +
    field +
    "," +
    context_start +
    "-1,1)<>' ' THEN CASE WHEN instr(substr(" +
    field +
    "," +
    context_start +
    "," +
    position +
    "-" +
    context_start +
    "),' ')>0 THEN instr(substr(" +
    field +
    "," +
    context_start +
    "," +
    position +
    "-" +
    context_start +
    "),' ') ELSE " +
    position +
    "-" +
    context_start +
    " END ELSE 0 END"
  let start = context_start + "+" + skip_partial_word
  let prefix = if title {
    "''"
  } else {
    "CASE WHEN " + position + ">49 THEN '… ' ELSE '' END"
  }
  let left = if title {
    "substr(" + field + ",1," + position + "-1)"
  } else {
    "(" +
    prefix +
    " || substr(" +
    field +
    "," +
    start +
    ",CASE WHEN " +
    position +
    ">49 THEN 48-" +
    skip_partial_word +
    " ELSE " +
    position +
    "-1 END))"
  }
  let right_length = if title { "" } else { ",72" }
  let literal_snippet = left +
    " || " +
    character +
    "(1) || substr(" +
    field +
    "," +
    position +
    ",length(?3)) || " +
    character +
    "(2) || substr(" +
    field +
    "," +
    position +
    "+length(?3)" +
    right_length +
    ")"
  let snippet = if indexed {
    let length = if title { "200" } else { "160" }
    "COALESCE(pdb.snippet(" + field + ",chr(1),chr(2)," + length + "),'')"
  } else {
    literal_snippet
  }
  let predicate = if indexed {
    field + " &&& " + matched
  } else {
    position + ">0"
  }
  let title_match = if title { snippet } else { "''" }
  let excerpt = if title { "''" } else { snippet }
  "SELECT d.id,d.title,d.updated_at,\{priority} AS priority,\{score} AS score,\{title_match} AS title_match,\{excerpt} AS snippet,\{block} AS block_id,\{thread} AS thread,\{order} AS hit_order,\{key} AS hit_id" +
  source +
  " AND " +
  predicate
}

///|
/// Authorize using current membership and trash state in the same query that
/// returns matched content. A document shared from another space is excluded.
pub fn Store::search_documents(
  self : Store,
  user : User,
  space : String,
  query : String,
) -> Array[DocumentSearchResult] raise {
  let query = query.trim().to_owned()
  guard !query.is_empty() &&
    query.length() <= 160 &&
    search_text(query) == query else {
    return []
  }
  let document_source = (
      #| FROM document_search s JOIN documents d ON d.id=s.document_id
    ) +
    document_search_membership
  let block_source = (
      #| FROM document_search_blocks b JOIN documents d ON d.id=b.document_id
      #| JOIN document_search s ON s.document_id=d.id
      #| LEFT JOIN document_states state ON state.document_id=d.id
    ) +
    document_search_membership +
    " AND s.blocks_revision=COALESCE(state.revision,0)"
  let comment_source = (
      #| FROM document_comment_messages c
      #| JOIN document_comment_threads t ON t.id=c.thread_id
      #| JOIN documents d ON d.id=t.document_id
    ) +
    document_search_membership
  let indexed = self.db.is_postgres() &&
    !self.db
    .query(
      (
        #|SELECT 1 FROM pg_extension WHERE extname='pg_search'
        #|AND to_regclass('document_search_bm25') IS NOT NULL
        #|AND to_regclass('document_search_blocks_bm25') IS NOT NULL
        #|AND to_regclass('document_comment_search_bm25') IS NOT NULL
      ),
      [],
    )
    .is_empty()
  let character = if self.db.is_postgres() { "chr" } else { "char" }
  let hits = [
    document_search_hits(
      document_source, "s.title", "s.document_id", 0, "''", "''", "0", indexed, character,
    ),
    document_search_hits(
      block_source, "b.body", "b.id", 1, "b.block_id", "''", "b.position", indexed,
      character,
    ),
    document_search_hits(
      comment_source, "c.body", "c.id", 2, "''", "t.id", "0", indexed, character,
    ),
  ]
  let sql = "WITH hits AS (" +
    hits.join(" UNION ALL ") +
    (
      #|), top_documents AS (
      #| SELECT id,updated_at,MIN(priority) AS priority FROM hits
      #| GROUP BY id,updated_at
      #| ORDER BY priority,updated_at DESC,id LIMIT 20
      #|), ranked AS (
      #| SELECT hits.*,
      #|   ROW_NUMBER() OVER(PARTITION BY id,priority ORDER BY score DESC,hit_order,hit_id) AS source_rank
      #| FROM hits WHERE id IN (SELECT id FROM top_documents)
      #|)
      #|SELECT r.id,r.title,d.updated_at,r.title_match,r.snippet,r.block_id,r.thread,r.priority
      #|FROM top_documents d JOIN ranked r ON r.id=d.id
      #|WHERE r.priority=1 OR r.source_rank=1
      #|ORDER BY d.priority,d.updated_at DESC,d.id,r.priority,r.source_rank
    )
  let results : Array[DocumentSearchResult] = []
  for row in self.db.query(sql, [Text(user.id), Text(space), Text(query)]) {
    let id = row.text_by("id")
    let index = results.length() - 1
    let result = if index >= 0 && results[index].id == id {
      results[index]
    } else {
      let result = {
        id,
        title: row.text_by("title"),
        updated_at: row.text_by("updated_at"),
        title_match: [],
        snippet: [],
        comment_thread: None,
        blocks: [],
        comment: None,
      }
      results.push(result)
      result
    }
    let index = results.length() - 1
    match row.int_by("priority") {
      0 =>
        results[index] = {
          ..result,
          title_match: search_fragments(row.text_by("title_match"), indexed),
        }
      1 => {
        let block_id : String = @json.from_json(
          @json.parse(row.text_by("block_id")),
        )
        result.blocks.push({
          block_id,
          snippet: search_fragments(row.text_by("snippet"), indexed),
        })
      }
      _ =>
        results[index] = {
          ..result,
          comment: Some({
            thread: row.text_by("thread"),
            snippet: search_fragments(row.text_by("snippet"), indexed),
          }),
        }
    }
  }
  results.map(result => {
    if !result.title_match.is_empty() {
      result
    } else if result.blocks.get(0) is Some(block) {
      { ..result, snippet: block.snippet, }
    } else if result.comment is Some(comment) {
      {
        ..result,
        snippet: comment.snippet,
        comment_thread: Some(comment.thread),
      }
    } else {
      result
    }
  })
}
