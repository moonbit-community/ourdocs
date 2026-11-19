///|
test "missed mention mail is opt-in and sends one digest for unread reminders" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let origin = "https://docs.example.test"
  let opt_in = () => {
    store.save_account_settings(
      charlie,
      charlie.display_name,
      "en",
      "system",
      "system",
      "",
      email_missed_mentions=true,
    )
  }
  assert_true(
    try {
      ignore(opt_in())
      false
    } catch {
      AccountError::Invalid(_) => true
      _ => false
    },
  )
  store.db.execute(
    "INSERT INTO account_profiles(user_id,email,verified_at) VALUES (?,'charlie@example.test',unixepoch())",
    [Text(charlie.id)],
  )
  |> ignore
  assert_false(store.account_settings(charlie).email_missed_mentions)
  let fixtures =
    #|INSERT INTO document_mentions(document_id,mention_id,recipient_id,deliver_at,read_at) VALUES
    #| ('welcome','old','charlie',unixepoch()-9000,NULL),
    #| ('welcome','unread-1','charlie',unixepoch()-4000,NULL),
    #| ('welcome','unread-2','charlie',unixepoch()-4000,NULL),
    #| ('welcome','already-read','charlie',unixepoch()-4000,'read'),
    #| ('welcome','too-recent','charlie',unixepoch()-2000,NULL),
    #| ('welcome','canceled',NULL,unixepoch()-4000,NULL);
    #|UPDATE document_mentions SET actor_id='alice', todo_preview='@Charlie Zhou Review release notes' WHERE mention_id='unread-2';
  store.db.exec_script(fixtures)
  store.queue_missed_mention_mail()
  assert_true(store.next_account_mail(origin~) is None)
  assert_true(opt_in().email_missed_mentions)
  // Move the preference start back while keeping an older inbox item excluded.
  store.db.exec_script(
    "UPDATE mention_email_preferences SET enabled_at=unixepoch()-8000;",
  )
  assert_true(opt_in().email_missed_mentions)
  store.queue_missed_mention_mail()
  store.queue_missed_mention_mail()
  assert_eq(
    store.db
    .query(
      "SELECT n.mention_id FROM mention_email_items i JOIN document_mentions n ON n.id=i.notification_id ORDER BY n.id",
      [],
    )
    .map(row => row.text(0)),
    ["unread-1", "unread-2"],
  )
  let mail = store.next_account_mail(origin~).unwrap()
  assert_eq(mail.recipient, "charlie@example.test")
  assert_eq(mail.subject, "Unread mentions in Ourdocs")
  assert_true(mail.body.contains("Alice"))
  assert_true(
    mail.body.contains(
      store.document_metadata(charlie, "welcome").unwrap().title,
    ),
  )
  assert_true(mail.body.contains("To-do: @Charlie Zhou Review release notes"))
  assert_true(
    mail.body.contains(origin + "/documents/welcome#mention-unread-1"),
  )
  assert_true(
    mail.body.contains(origin + "/documents/welcome#mention-unread-2"),
  )
  assert_false(mail.body.contains("already-read"))
  assert_false(mail.body.contains("too-recent"))
  store.complete_account_mail(mail.id, true)
  store.db.exec_script(
    "UPDATE account_email_outbox SET created_at=unixepoch()-4000; UPDATE document_mentions SET deliver_at=unixepoch()-4000 WHERE mention_id='too-recent';",
  )
  store.queue_missed_mention_mail()
  assert_true(store.next_account_mail(origin~) is None)
  store.db.exec_script(
    "UPDATE account_email_outbox SET sent_at=unixepoch()-4000;",
  )
  store.queue_missed_mention_mail()
  let followup = store.next_account_mail(origin~).unwrap()
  assert_eq(
    store.db
    .query(
      "SELECT n.mention_id FROM mention_email_items i JOIN document_mentions n ON n.id=i.notification_id WHERE i.mail_id=?",
      [Text(followup.id)],
    )
    .map(row => row.text(0)),
    ["too-recent"],
  )
  assert_eq(store.notifications(charlie, 0L, false).unread, 4)
}

///|
test "a queued digest is dropped if its only reminder is read, inaccessible, or opted out" {
  let origin = "https://docs.example.test"
  for reason in ["read", "revoked", "disabled"] {
    let store = Store::open(":memory:")
    defer store.close()
    store.seed_for_test()
    let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
    store.db.exec_script(
      (
        #|INSERT INTO account_profiles(user_id,email,verified_at) VALUES ('charlie','charlie@example.test',unixepoch());
        #|INSERT INTO mention_email_preferences(user_id,enabled_at) VALUES ('charlie',unixepoch()-8000);
        #|INSERT INTO document_mentions(document_id,mention_id,recipient_id,deliver_at) VALUES ('welcome','pending','charlie',unixepoch()-4000);
      ),
    )
    store.queue_missed_mention_mail()
    match reason {
      "read" => store.read_notifications(charlie, None)
      "revoked" => {
        let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
        store.remove_space_member(alice, "product", charlie.id)
      }
      _ => {
        let settings = store.save_account_settings(
          charlie,
          charlie.display_name,
          "en",
          "system",
          "system",
          "",
          email_missed_mentions=false,
        )
        assert_false(settings.email_missed_mentions)
      }
    }
    assert_true(store.next_account_mail(origin~) is None)
    let row = store.db.query("SELECT status,body FROM account_email_outbox", [])[0]
    assert_eq(row.text(0), "cancelled")
    assert_eq(row.text(1), "")
  }
}

///|
test "mail retries exclude individual reminders that lost access or were read" {
  let origin = "https://docs.example.test/"
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  guard store.create_document(
      alice, "product", "00000000000000000000000000000011", "Private plan",
    )
    is Created(first) else {
    fail("create first document")
  }
  guard store.create_document(
      alice, "product", "00000000000000000000000000000012", "Public plan",
    )
    is Created(second) else {
    fail("create second document")
  }
  for id in [first.id, second.id] {
    let share = store.create_document_share(alice, id, "viewer")
    guard share is { "token": String(token), .. } else { fail("create share") }
    assert_eq(store.claim_document_share(bob, token), id)
  }
  store.db.exec_script(
    (
      #|INSERT INTO account_profiles(user_id,email,verified_at) VALUES ('bob','bob@example.test',unixepoch());
      #|INSERT INTO mention_email_preferences(user_id,enabled_at) VALUES ('bob',unixepoch()-8000);
      #|INSERT INTO user_settings(user_id,language,timezone,appearance,bio) VALUES ('bob','zh','system','system','');
    ),
  )
  for
    (document, occurrence, preview) in [
      (first.id, "revoked", "Secret preview"),
      (second.id, "read", "Already read"),
      (second.id, "retained", "Review the release"),
    ] {
    store.db.execute(
      "INSERT INTO document_mentions(document_id,mention_id,recipient_id,actor_id,deliver_at,todo_preview) VALUES (?,?,'bob','alice',unixepoch()-4000,?)",
      [Text(document), Text(occurrence), Text(preview)],
    )
    |> ignore
  }
  store.queue_missed_mention_mail()
  let first_attempt = store.next_account_mail(origin~).unwrap()
  assert_true(first_attempt.body.contains("Secret preview"))
  store.complete_account_mail(first_attempt.id, false)
  store.remove_document_share(alice, first.id, bob.id)
  let read_id = store.db.query(
    "SELECT id FROM document_mentions WHERE mention_id='read'",
    [],
  )[0].int64(0)
  store.read_notifications(bob, Some(read_id))
  store.db.exec_script("UPDATE account_email_outbox SET next_attempt=0;")
  let retry = store.next_account_mail(origin~).unwrap()
  assert_eq(retry.id, first_attempt.id)
  assert_eq(retry.subject, "Ourdocs 有未读提及")
  assert_true(retry.body.contains("《Public plan》"))
  assert_true(retry.body.contains("待办：Review the release"))
  assert_true(
    retry.body.contains(origin + "documents/" + second.id + "#mention-retained"),
  )
  assert_false(retry.body.contains(first.id))
  assert_false(retry.body.contains("Private plan"))
  assert_false(retry.body.contains("Secret preview"))
  assert_false(retry.body.contains("Already read"))
}
