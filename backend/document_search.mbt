///|
#derive(ToJson)
pub(all) struct SearchFragment {
  text : String
  matched : Bool
}

///|
#derive(ToJson)
pub(all) struct DocumentSearchResult {
  id : String
  title : String
  title_match : Array[SearchFragment]
  snippet : Array[SearchFragment]
  comment_thread : String?
}

///|
let document_search_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_search (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  space_id TEXT NOT NULL,
  #|  title TEXT NOT NULL,
  #|  body TEXT NOT NULL,
  #|  revision BIGINT NOT NULL
  #|);
  #|CREATE INDEX IF NOT EXISTS document_search_space ON document_search(space_id);

///|
fn search_text(text : String) -> String {
  text
  .replace_all(old="\u0000", new=" ")
  .replace_all(old="\u0001", new=" ")
  .replace_all(old="\u0002", new=" ")
  .replace_all(old="\uFFFC", new=" ")
}

///|
fn Store::index_document_text(
  self : Store,
  id : String,
  body : String,
  revision : Int32,
  reconcile~ : Bool = false,
) -> Unit raise {
  self.db.execute(
    (
      #|INSERT INTO document_search(document_id,space_id,title,body,revision)
      #|SELECT id,space_id,title,?,? FROM documents WHERE id=?
      #|ON CONFLICT(document_id) DO UPDATE SET space_id=excluded.space_id,
      #|title=excluded.title,body=excluded.body,revision=excluded.revision
      #|WHERE document_search.revision<=excluded.revision OR CAST(? AS INTEGER)=1
    ),
    [
      Text(search_text(body)),
      Int(revision),
      Text(id),
      Int(if reconcile { 1 } else { 0 }),
    ],
  )
  |> ignore
}

///|
/// Reconcile existing documents and edits made by older releases on rollback.
fn Store::refresh_document_search(self : Store) -> Unit raise {
  self.db.exec_script(document_search_schema)
  while true {
    let rows = self.db.query(
      (
        #|SELECT d.id,COALESCE(c.revision,0) AS revision,c.state
        #|FROM documents d LEFT JOIN document_states c ON c.document_id=d.id
        #|LEFT JOIN document_search s ON s.document_id=d.id
        #|WHERE s.document_id IS NULL OR s.revision<>COALESCE(c.revision,0)
        #|ORDER BY d.id LIMIT 16
      ),
      [],
    )
    if rows.is_empty() {
      break
    }
    for row in rows {
      let id = row.text_by("id")
      let revision = row.int_by("revision")
      let body = if revision == 0 {
        self.legacy_blocks(id).map(block => block.content).join("\n")
      } else {
        match
          @collab.Session::join(
            client_id=fresh_client(),
            row.blob_by("state"),
            read_only=true,
          ) {
          Ok(session) => {
            defer session.destroy()
            session.view().snapshot.document.plain_text()
          }
          Err(_) => {
            // Keep the title searchable and leave the saved state untouched.
            eprintln("Could not index the body of document \{id}.")
            ""
          }
        }
      }
      self.index_document_text(id, body, revision, reconcile=true)
    }
  }
  // Only text edits require decoding the snapshot.
  self.db.execute(
    (
      #|UPDATE document_search SET title=d.title,space_id=d.space_id FROM documents d
      #|WHERE document_search.document_id=d.id AND
      #|(document_search.title<>d.title OR document_search.space_id<>d.space_id)
    ),
    [],
  )
  |> ignore
  if self.db.is_postgres() && self.has_paradedb() {
    self.db.exec_script(
      (
        #|CREATE INDEX IF NOT EXISTS document_search_bm25 ON document_search
        #|USING paradedb(document_id, (space_id::pdb.literal), (title::pdb.jieba), (body::pdb.jieba));
        #|CREATE INDEX IF NOT EXISTS document_comment_search_bm25 ON document_comment_messages
        #|USING paradedb(id, (body::pdb.jieba));
      ),
    )
  }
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
  thread : String,
  indexed : Bool,
  character : String,
) -> String {
  let title = priority == 0
  let matched = if indexed {
    "array_remove(regexp_replace(CAST(?3 AS TEXT), '[[:space:]]+', ' ', 'g')::pdb.jieba::text[], ' ')"
  } else {
    "lower(?3)"
  }
  let position = "instr(lower(" + field + ")," + matched + ")"
  let score = if indexed { "pdb.score(" + key + ")" } else { "0" }
  let snippet = if indexed {
    let length = if title { "200" } else { "160" }
    "COALESCE(pdb.snippet(" + field + ",chr(1),chr(2)," + length + "),'')"
  } else {
    let left = if title {
      "substr(" + field + ",1," + position + "-1)"
    } else {
      "substr(" +
      field +
      ",CASE WHEN " +
      position +
      ">48 THEN " +
      position +
      "-48 ELSE 1 END,CASE WHEN " +
      position +
      ">48 THEN 48 ELSE " +
      position +
      "-1 END)"
    }
    let right_length = if title { "" } else { ",72" }
    "\{left} || \{character}(1) || substr(\{field},\{position},length(?3)) || \{character}(2) || substr(\{field},\{position}+length(?3)\{right_length})"
  }
  let predicate = if indexed {
    field + " &&& " + matched
  } else {
    position + ">0"
  }
  let title_match = if title { snippet } else { "''" }
  let excerpt = if title { "''" } else { snippet }
  "SELECT d.id,d.title,d.updated_at,\{priority} AS priority,\{score} AS score,\{title_match} AS title_match,\{excerpt} AS snippet,\{thread} AS thread,\{key} AS hit_id" +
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
    document_search_membership +
    " AND s.space_id=?2"
  let comment_source = (
      #| FROM document_comment_messages c
      #| JOIN document_comment_threads t ON t.id=c.thread_id
      #| JOIN documents d ON d.id=t.document_id
    ) +
    document_search_membership
  let indexed = self.db.is_postgres() && self.has_paradedb()
  let character = if self.db.is_postgres() { "chr" } else { "char" }
  let hits = [
    document_search_hits(
      document_source, "s.title", "s.document_id", 0, "''", indexed, character,
    ),
    document_search_hits(
      document_source, "s.body", "s.document_id", 1, "''", indexed, character,
    ),
    document_search_hits(
      comment_source, "c.body", "c.id", 2, "t.id", indexed, character,
    ),
  ]
  let sql = "WITH hits AS (" +
    hits.join(" UNION ALL ") +
    (
      #|), ranked AS (
      #| SELECT hits.*,ROW_NUMBER() OVER(PARTITION BY id ORDER BY priority,score DESC,hit_id) AS position FROM hits
      #|)
      #|SELECT id,title,title_match,snippet,thread FROM ranked WHERE position=1
      #|ORDER BY priority,score DESC,updated_at DESC,id LIMIT 20
    )
  self.db
  .query(sql, [Text(user.id), Text(space), Text(query)])
  .map(row => {
    id: row.text_by("id"),
    title: row.text_by("title"),
    title_match: search_fragments(row.text_by("title_match"), indexed),
    snippet: search_fragments(row.text_by("snippet"), indexed),
    comment_thread: match row.text_by("thread") {
      "" => None
      thread => Some(thread)
    },
  })
}
