///|
suberror AccountWriteFailure

///|
struct AccountFailingWriter {
  controller : @io.BinaryWriterController
}

///|
impl @io.BinaryWriterImpl for AccountFailingWriter with fn name(_self) {
  "account response test"
}

///|
impl @io.BinaryWriterImpl for AccountFailingWriter with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryWriterImpl for AccountFailingWriter with fn raw_write_impl(
  _self,
  _buf,
  offset~,
  len~,
) {
  let _ = (offset, len)
  raise AccountWriteFailure
}

///|
impl @io.BinaryWriterImpl for AccountFailingWriter with fn flush_partial_data(
  _self,
) {
  ()
}

///|
impl @io.BinaryWriter for AccountFailingWriter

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
      AccountFailingWriter::{ controller: @io.BinaryWriterController(), }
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
      @io.WriterError::TransportError(AccountWriteFailure, ..) => true
      error => raise error
    }
    assert_true(failed)
    assert_eq(statuses, [if operation_fails { 429 } else { 202 }])
  }
}
