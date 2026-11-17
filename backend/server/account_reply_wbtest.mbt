///|
suberror AccountWriteFailure

///|
struct AccountFailingWriter {}

///|
impl @io.Writer for AccountFailingWriter with fn write_once(
  _self,
  _buf,
  offset~,
  len~,
) {
  let _ = (offset, len)
  raise AccountWriteFailure
}

///|
impl @moonback.Flusher for AccountFailingWriter with fn flush(_self) -> Unit {
  ()
}

///|
impl @moonback.WriteFlusher for AccountFailingWriter

///|
async test "account responses never retry committed headers after a body write fails" {
  for operation_fails in [false, true] {
    let statuses : Array[Int32] = []
    let res = @moonback.Responder((status, _) => {
      statuses.push(status)
      AccountFailingWriter::{ }
    })
    let failed = try {
      account_reply(res, () => {
        if operation_fails {
          raise @store.AccountError::Limited
        }
        ({ "sent": true }, 202, private_headers())
      })
      false
    } catch {
      AccountWriteFailure => true
      error => raise error
    }
    assert_true(failed)
    assert_eq(statuses, [if operation_fails { 429 } else { 202 }])
  }
}
