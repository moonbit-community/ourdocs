///|
pub fn Store::seed(self : Store) -> Unit raise {
  // Import only into an empty database. Never reset passwords on a restart.
  guard self.db.query("SELECT id FROM users LIMIT 1", []).is_empty() else {
    return
  }
  let alice_hash = password_hash("Ourdocs123!")
  let bob_hash = password_hash("Ourdocs123!")
  let charlie_hash = password_hash("Ourdocs123!")
  self.db.begin()
  errdefer self.db.rollback()
  self.db.execute("INSERT INTO spaces VALUES (?, ?, ?)", [
    Text("product"),
    Text("Product & Design"),
    Text("A home for our ideas, decisions, and shared knowledge."),
  ])
  |> ignore
  self.db.execute("INSERT INTO spaces VALUES (?, ?, ?)", [
    Text("engineering"),
    Text("Engineering"),
    Text("Build thoughtfully. Record decisions. Move forward together."),
  ])
  |> ignore
  for
    (id, name, display, hash, space) in [
      ("alice", "alice", "Alice Lin", alice_hash, "product"),
      ("bob", "bob", "Bob Chen", bob_hash, "engineering"),
      ("charlie", "charlie", "Charlie Zhou", charlie_hash, "product"),
    ] {
    self.db.execute("INSERT INTO users VALUES (?, ?, ?, ?, ?)", [
      Text(id),
      Text(name),
      Text(display),
      Text(hash),
      Text(space),
    ])
    |> ignore
    self.db.execute("INSERT INTO space_members VALUES (?, ?)", [
      Text(space),
      Text(id),
    ])
    |> ignore
  }
  for
    (id, title, summary, paragraphs) in [
      (
        "welcome",
        "Welcome to our shared space",
        "Start here for the ideas and decisions that bring us together.",
        [
          "Welcome to Product & Design. This is our shared workspace: a home for early ideas, ongoing conversations, and the decisions we make together.",
          "A useful document is a starting point. It helps us frame a problem before we begin, capture our thinking along the way, and keep what we learn when the work is done.",
          "This space includes sample notes on product direction, design principles, and our weekly conversation. Return to your workspace to browse all documents and find a place to start.",
          "Every paragraph has a place of its own. As our documents grow, these small pieces of writing will carry more conversations and connect our shared knowledge.",
          "You are exploring a local preview. All accounts and documents are sample data. Edit this document to try automatic saving; real-time network collaboration will arrive in a later version.",
          "Here is to giving good ideas somewhere to grow.",
        ],
      ),
      (
        "product-notes",
        "Product direction and our first milestone",
        "A clear first step: make finding and reading documents feel effortless.",
        [
          "Ourdocs begins with an everyday team need: sign in, find your space, and read the documents that belong to your team in a calm, focused environment.",
          "The first milestone establishes the relationship between people, shared spaces, and documents. Members can read documents in their space; a direct link does not grant access to someone outside it.",
          "We start with simple paragraphs. Each paragraph is an independent block with its own identity and position, providing a foundation for editing and collaboration.",
          "Success means the complete path from signing in to reading a document works reliably.",
        ],
      ),
      (
        "design-principles",
        "Design principles: let the content lead",
        "Clear navigation, comfortable reading, and just enough interface.",
        [
          "The interface helps people find their content, then gives it room. Consistent space navigation provides orientation; a clear hierarchy of titles and paragraphs supports reading.",
          "Color communicates state. Blue marks actions and the current location, quieter tones organize supporting details, and body text stays easy to read.",
          "Every control should lead to a clear result. We introduce new actions when they are ready to use.",
        ],
      ),
      (
        "weekly-notes",
        "Team notes · from agreement to action",
        "This week’s conversation and the next step, in one place.",
        [
          "This week we focused on the first reading experience. The team agreed to begin with real sign-in, shared spaces, read-only documents, and a preview that runs locally.",
          "Preview data should feel realistic and be easy to verify. Two isolated spaces let different accounts enter their own main space and exercise the access rules.",
          "Next, we will gather feedback on reading: are documents easy to find, is the content clear, and can people find their way back when something goes wrong?",
        ],
      ),
    ] {
    self.seed_document(id, "product", "alice", title, summary, paragraphs)
  }
  self.seed_document(
    "architecture",
    "engineering",
    "bob",
    "Architecture and local development",
    "System boundaries, the data model, and development conventions.",
    [
      "The frontend uses MoonBit’s JavaScript target with Rabbita. The server uses the native target with MoonBack. Database access goes through moondb, with SQLite for local preview.",
      "Space membership grants document read access. Sessions live in the database; the browser holds a random token and the server stores its digest.",
      "Documents contain ordered paragraph blocks with independent IDs. This version exposes read operations. Collaborative editing will follow in a later milestone.",
    ],
  )
  self.db.commit()
}

///|
fn Store::seed_document(
  self : Store,
  id : String,
  space : String,
  author : String,
  title : String,
  summary : String,
  paragraphs : Array[String],
) -> Unit raise {
  self.db.execute(
    "INSERT INTO documents(id, space_id, title, summary, author_id) VALUES (?, ?, ?, ?, ?)",
    [Text(id), Text(space), Text(title), Text(summary), Text(author)],
  )
  |> ignore
  // Insert in reverse order so reading must use the explicit position.
  for i = paragraphs.length() - 1; i >= 0; i = i - 1 {
    self.db.execute("INSERT INTO blocks VALUES (?, ?, 'paragraph', ?, ?)", [
      Text("\{id}-p\{i}"),
      Text(id),
      Int(i),
      Text(paragraphs[i]),
    ])
    |> ignore
  }
}
