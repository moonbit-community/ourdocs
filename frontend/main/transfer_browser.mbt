///|
fn transfer_request(
  path : String,
  owner : String,
  emit : @rabbita.Emit[Response],
  file_input~ : String = "",
  headers~ : Map[String, String] = Map([]),
  download~ : String = "",
) -> @rabbita.Cmd {
  @rabbita.perform(response => emit(response), () => {
    try {
      let headers = @json.to_json(headers).stringify()
      let result = fetch_transfer(path, owner, file_input, headers, download).wait()
      @json.from_json(@json.parse(result))
    } catch {
      _ => { status: 0, data: Json::null(), }
    }
  })
}

///|
extern "js" fn fetch_transfer(
  path : String,
  owner : String,
  file_input : String,
  extra : String,
  download : String,
) -> @js.Promise[String] =
  #|async (path, owner, fileInput, extra, download) => {
  #|  const reply = (status, data) => JSON.stringify({ status, data });
  #|  try {
  #|    const headers = { 'X-Ourdocs-Request': '1', 'X-Ourdocs-User': owner, ...JSON.parse(extra) };
  #|    let body;
  #|    if (fileInput) {
  #|      body = document.getElementById(fileInput)?.files?.[0];
  #|      if (!body) return reply(422, { code: 'invalid_file' });
  #|      if (body.size > 32 * 1024 * 1024) return reply(413, { code: 'too_large' });
  #|      headers['Content-Type'] = 'application/octet-stream';
  #|      headers['X-Ourdocs-Filename'] = encodeURIComponent(body.name);
  #|    }
  #|    const response = await fetch(path, {
  #|      method: body ? 'POST' : 'GET',
  #|      credentials: 'same-origin', cache: 'no-store', headers, body,
  #|      signal: AbortSignal.timeout(145000),
  #|    });
  #|    if (!download || !response.ok) {
  #|      const data = await response.json().catch(() => null);
  #|      return reply(response.status, data);
  #|    }
  #|    const blob = await response.blob();
  #|    if (!['application/zip', 'text/markdown'].includes(blob.type.split(';')[0])) {
  #|      return reply(0, null);
  #|    }
  #|    const url = URL.createObjectURL(blob);
  #|    const link = document.createElement('a');
  #|    link.href = url;
  #|    link.download = download;
  #|    link.hidden = true;
  #|    document.body.append(link);
  #|    try { link.click(); }
  #|    finally {
  #|      link.remove();
  #|      setTimeout(() => URL.revokeObjectURL(url), 1000);
  #|    }
  #|    return reply(response.status, null);
  #|  } catch (error) {
  #|    return reply(error?.name === 'TimeoutError' ? 408 : 0, null);
  #|  }
  #|}

///|
#derive(Eq, FromJson)
struct TransferWarning {
  code : String
  detail : String
}

///|
fn transfer_warnings(
  warnings : Array[TransferWarning],
  language : String,
) -> @html.Html {
  if warnings.is_empty() {
    return nothing
  }
  @html.ul(
    class="transfer-warnings",
    warnings.map(warning => {
      let detail = if warning.detail.is_empty() {
        @i18n.text(language, "transfer.warning.unnamed_image")
      } else {
        warning.detail
      }
      @html.li(
        @i18n.text(language, "transfer.warning." + warning.code, params={
          "name": detail,
        }),
      )
    }),
  )
}

///|
fn transfer_error_code(response : Response) -> String {
  match response.data {
    { "code": String(code), .. } => code
    _ =>
      match response.status {
        404 | 403 => "access"
        408 => "timeout"
        413 => "too_large"
        429 => "busy"
        _ => "failed"
      }
  }
}

///|
fn transfer_alert(error : String, language : String) -> @html.Html {
  if error.is_empty() {
    nothing
  } else {
    p(
      class="folder-form-error",
      attrs=Attrs::build().role("alert"),
      @i18n.text(language, "transfer.error." + error),
    )
  }
}
