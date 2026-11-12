///|
async test "image tools reject noisy diagnostics and cancel the child promptly" {
  let started = @async.now()
  let result = @async.with_timeout(3000, () => {
    try {
      run_image_tool("/bin/sh", [
        "-c", "while :; do printf '%s' 'malformed image diagnostic output' >&2; done",
      ])
      |> ignore
      false
    } catch {
      UploadInvalid => true
      _ => false
    }
  })
  assert_true(result)
  assert_true(@async.now() - started < 3000L)
}

///|
async test "image tools preserve small probe results and reject oversized stdout" {
  let (status, output) = run_image_tool("/bin/sh", [
    "-c", "printf '%s' '{\"streams\":[]}'",
  ])
  assert_eq(status, 0)
  assert_eq(@utf8.decode(output), "{\"streams\":[]}")
  assert_true(
    @async.with_timeout(3000, () => {
      try {
        run_image_tool("/bin/sh", [
          "-c", "while :; do printf '%s' 'unbounded probe output'; done",
        ])
        |> ignore
        false
      } catch {
        UploadInvalid => true
        _ => false
      }
    }),
  )
}
