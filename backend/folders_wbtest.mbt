///|
test "folders organize active documents without changing their identity or access" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let before = store.document_state(alice, "welcome").unwrap()
  assert_true(store.folder_index(alice, "product").locations.is_empty())
  let parent = store.create_folder(
    alice,
    "product",
    None,
    "Project",
    "a".repeat(32),
  )
  let child = store.create_folder(
    alice,
    "product",
    Some(parent.id),
    "Notes",
    "b".repeat(32),
  )
  assert_eq(
    store.create_folder(alice, "product", None, "Project", "a".repeat(32)).id,
    parent.id,
  )
  try
    store.create_folder(charlie, "product", None, " project ", "c".repeat(32))
  catch {
    FolderError::DuplicateName => ()
    err => raise err
  } noraise {
    _ => fail("A duplicate sibling name should be rejected")
  }
  try
    store.update_folder(alice, "product", parent.id, MoveFolder(Some(child.id)))
  catch {
    FolderError::Cycle => ()
    err => raise err
  } noraise {
    _ => fail("A folder cannot move into its descendant")
  }
  let outsider = store.create_folder(
    bob,
    "engineering",
    None,
    "Private",
    "d".repeat(32),
  )
  try store.move_document_to_folder(alice, "welcome", Some(outsider.id)) catch {
    AccountError::Missing => ()
    err => raise err
  } noraise {
    _ => fail("A document must stay in its space")
  }
  let share = store.create_document_share(alice, "welcome", "editor")
  guard share is { "token": String(token), .. } else {
    fail("Missing share token")
  }
  ignore(store.claim_document_share(bob, token))
  try store.move_document_to_folder(bob, "welcome", Some(child.id)) catch {
    AccountError::Missing => ()
    err => raise err
  } noraise {
    _ => fail("A document share does not permit organizing the space")
  }
  assert_true(store.document_folder(bob, "welcome") is None)
  try store.folder_index(bob, "product") catch {
    AccountError::Missing => ()
    err => raise err
  } noraise {
    _ => fail("A document share does not disclose folders")
  }
  store.move_document_to_folder(charlie, "welcome", Some(child.id))
  assert_eq(
    store.folder_index(alice, "product").locations.get("welcome"),
    Some(child.id),
  )
  assert_eq(store.document_state(bob, "welcome").unwrap().state, before.state)
  let created = match
    store.create_document(
      alice,
      "product",
      "e".repeat(32),
      "Plan",
      folder=Some(child.id),
    ) {
    Created(document) => document
    _ => fail("Create the document inside its folder")
  }
  let root_order = store
    .documents(alice, "product")
    .map(doc => doc.id)
    .filter(id => id != created.id && id != "welcome")
  store.reorder_documents(
    charlie,
    "product",
    ["welcome", created.id],
    scope=FolderOrder(Some(child.id)),
  )
  let sorted = store.documents(alice, "product").map(doc => doc.id)
  assert_eq(
    sorted.filter(id => id != created.id && id != "welcome"),
    root_order,
  )
  assert_eq(sorted.filter(id => id == created.id || id == "welcome"), [
    "welcome",
    created.id,
  ])
  try store.delete_folder(alice, "product", parent.id) catch {
    FolderError::NotEmpty => ()
    err => raise err
  } noraise {
    _ => fail("A folder with children cannot be deleted")
  }
  try store.delete_folder(alice, "product", child.id) catch {
    FolderError::NotEmpty => ()
    err => raise err
  } noraise {
    _ => fail("A folder with documents cannot be deleted")
  }
  let child = store.update_folder(
    charlie,
    "product",
    child.id,
    MoveFolder(None),
  )
  assert_true(child.parent_id is None)
  assert_eq(
    store.update_folder(
      alice,
      "product",
      child.id,
      RenameFolder("Meeting notes"),
    ).name,
    "Meeting notes",
  )
  store.trash_document(alice, "welcome")
  assert_true(
    store.folder_index(alice, "product").locations.get("welcome") is None,
  )
  ignore(store.restore_document(charlie, "welcome"))
  assert_eq(store.document_folder(alice, "welcome"), Some(child.id))
  store.trash_document(alice, "welcome")
  store.move_document_to_folder(alice, created.id, None)
  store.delete_folder(alice, "product", child.id)
  store.delete_folder(alice, "product", child.id)
  ignore(store.restore_document(alice, "welcome"))
  assert_true(store.document_folder(alice, "welcome") is None)
  assert_eq(
    store.document_state(alice, "welcome").unwrap().revision,
    before.revision,
  )
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "folder placement persists sibling order and rejects invalid destinations atomically" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  fn add(name : String, parent : String?, key : String) -> String raise {
    store.create_folder(alice, "product", parent, name, key.repeat(32)).id
  }
  fn siblings(parent : String?) -> Array[String] raise {
    store.folder_index(charlie, "product").folders
    .filter(folder => folder.parent_id == parent)
    .map(folder => folder.id)
  }
  let archive = add("Archive", None, "a")
  let project = add("Project", None, "b")
  let agenda = add("Agenda", Some(archive), "c")
  let notes = add("Notes", Some(project), "d")
  store.move_document_to_folder(alice, "welcome", Some(notes))
  assert_eq(siblings(None), [archive, project])
  ignore(
    store.update_folder(
      alice,
      "product",
      project,
      PlaceFolder(None, Some(archive)),
    ),
  )
  ignore(
    store.update_folder(alice, "product", archive, RenameFolder("Aardvark")),
  )
  assert_eq(siblings(None), [project, archive])

  try
    store.update_folder(
      alice,
      "product",
      project,
      PlaceFolder(Some(archive), Some(notes)),
    )
  catch {
    AccountError::Invalid("folderOrder") => ()
    error => raise error
  } noraise {
    _ => fail("A stale sibling anchor should be rejected")
  }
  try
    store.update_folder(
      alice,
      "product",
      project,
      PlaceFolder(Some(notes), None),
    )
  catch {
    FolderError::Cycle => ()
    error => raise error
  } noraise {
    _ => fail("A descendant cannot become the new parent")
  }
  try
    store.update_folder(bob, "product", project, PlaceFolder(None, None))
  catch {
    AccountError::Missing => ()
    error => raise error
  } noraise {
    _ => fail("A nonmember cannot change the folder order")
  }
  assert_eq(siblings(None), [project, archive])
  assert_eq(siblings(Some(archive)), [agenda])

  let change = PlaceFolder(Some(archive), Some(agenda))
  ignore(store.update_folder(alice, "product", project, change))
  ignore(store.update_folder(alice, "product", project, change))
  assert_eq(siblings(None), [archive])
  assert_eq(siblings(Some(archive)), [project, agenda])
  assert_eq(siblings(Some(project)), [notes])
  assert_eq(store.document_folder(charlie, "welcome"), Some(notes))
  ignore(
    store.update_folder(alice, "product", project, PlaceFolder(None, None)),
  )
  assert_eq(siblings(None), [archive, project])
  assert_eq(siblings(Some(archive)), [agenda])
}
