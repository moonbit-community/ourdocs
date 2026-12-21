///|
test "reply and resolve replays preserve a reopened discussion" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let document = "welcome"
  let thread = store.post_document_comment(
    alice,
    document,
    "1".repeat(32),
    "Review this",
  )
  let request_id = "2".repeat(32)
  let text = "Reviewed"
  let reply = store.post_document_comment(
    charlie,
    document,
    request_id,
    text,
    thread=Some(thread),
  )
  assert_eq(
    store.document_comment(
      charlie,
      document,
      thread,
      0L,
      reply_request=Some(request_id),
    ).saved_reply_request,
    None,
  )
  assert_eq(
    store.reply_and_resolve_document_comment(
      charlie, document, thread, request_id, text,
    ),
    (reply, true),
  )
  assert_true(
    store.document_comment(alice, document, thread, 0L).thread.resolved,
  )
  store.resolve_document_comment(alice, document, thread, false)
  assert_eq(
    store.reply_and_resolve_document_comment(
      charlie, document, thread, request_id, text,
    ),
    (reply, false),
  )
  assert_eq(
    store.post_document_comment(
      charlie,
      document,
      request_id,
      text,
      thread=Some(thread),
    ),
    reply,
  )
  let detail = store.document_comment(alice, document, thread, 0L)
  assert_false(detail.thread.resolved)
  assert_eq(detail.replies.map(message => message.id), [reply])
  assert_eq(
    store.document_comment(
      charlie,
      document,
      thread,
      0L,
      reply_request=Some(request_id),
    ).saved_reply_request,
    Some(request_id),
  )
  assert_eq(
    store.document_comment(
      alice,
      document,
      thread,
      0L,
      reply_request=Some(request_id),
    ).saved_reply_request,
    None,
  )
  assert_eq(
    store.notifications(alice, 0L, false, include_comments=true).items.map(item => {
      (item.thread_id, item.comment_kind)
    }),
    [(Some(thread), Some("reply"))],
  )
}
