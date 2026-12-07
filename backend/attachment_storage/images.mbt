///|
pub(all) struct DecodedImage {
  width : Int32
  height : Int32
  size : Int32
  sha256 : String
}

///|
#derive(@json.FromJson)
priv struct ProbeStream {
  codec_name : String
  width : Int32
  height : Int32
}

///|
#derive(@json.FromJson)
priv struct Probe {
  streams : Array[ProbeStream]
}

///|
fn image_tool(name : String, fallback : String) -> String raise {
  let path = @env.get_env_var(name).unwrap_or(fallback)
  guard path.has_prefix("/") else { raise StorageUnavailable }
  path
}

///|
/// Probe first to bound decoded pixels, then decode the selected still frame
/// completely and re-encode it without input metadata or active content.
pub async fn decode_image(
  source : String,
  output : String,
  max_bytes : Int32,
) -> DecodedImage {
  @async.with_timeout(15000, () => {
    validate_image_container(source)
    let probe = image_tool("OURDOCS_FFPROBE", "/usr/bin/ffprobe")
    let decoder = image_tool("OURDOCS_FFMPEG", "/usr/bin/ffmpeg")
    let (status, result) = run_image_tool(probe, [
      "-v", "error", "-max_alloc", "134217728", "-protocol_whitelist", "file,pipe",
      "-max_pixels", "16777216", "-select_streams", "v:0", "-show_entries", "stream=codec_name,width,height",
      "-of", "json", source,
    ])
    guard status == 0 && result.length() <= 4096 else { raise UploadInvalid }
    let info : Probe = @json.from_json(@json.parse(@utf8.decode(result))) catch {
      _ => raise UploadInvalid
    }
    guard info.streams.length() == 1 else { raise UploadInvalid }
    let stream = info.streams[0]
    guard ["png", "mjpeg", "webp"].contains(stream.codec_name) &&
      valid_image_size(stream.width, stream.height) else {
      raise UploadInvalid
    }
    let (status, _) = run_image_tool(decoder, [
      "-nostdin", "-hide_banner", "-loglevel", "error", "-xerror", "-max_alloc",
      "134217728", "-max_pixels", "16777216", "-threads", "1", "-err_detect", "explode",
      "-protocol_whitelist", "file,pipe", "-i", source, "-map", "0:v:0", "-frames:v",
      "1", "-an", "-sn", "-dn", "-map_metadata", "-1", "-vf", "format=rgba", "-threads",
      "1", "-c:v", "png", "-f", "image2", "-update", "1", "-n", output,
    ])
    guard status == 0 else { raise UploadInvalid }
    let file = @fs.open(output, mode=ReadOnly)
    defer file.close()
    let size = file.size()
    guard size > 24L && size <= max_bytes.to_int64() else {
      raise UploadTooLarge
    }
    let bytes = file.read_exactly(24)
    guard bytes[:8] == b"\x89PNG\r\n\x1a\n"[:] else { raise UploadInvalid }
    fn dimension(offset : Int32) -> Int32 {
      let mut n = 0
      for i in offset..<(offset + 4) {
        n = n * 256 + bytes[i].to_int()
      }
      n
    }
    let width = dimension(16)
    let height = dimension(20)
    guard valid_image_size(width, height) else { raise UploadInvalid }
    let digest = @crypto.SHA256::new()
    digest.update(bytes)
    while file.read_some(max_len=65536) is Some(chunk) {
      digest.update(chunk)
    }
    {
      width,
      height,
      size: size.to_int(),
      sha256: @crypto.bytes_to_hex_string(digest.finalize()),
    }
  })
}

///|
fn valid_image_size(width : Int32, height : Int32) -> Bool {
  width > 0 &&
  height > 0 &&
  width <= 16384 &&
  height <= 16384 &&
  width.to_int64() * height.to_int64() <= 16777216L
}

///|
fn image_u32(bytes : Bytes, offset : Int32) -> Int64 {
  let mut value = 0L
  for i in offset..<(offset + 4) {
    value = value * 256L + bytes[i].to_int64()
  }
  value
}

///|
/// Strict framing complements codec decoding: decoders can otherwise accept a
/// complete first frame from a truncated PNG/JPEG/RIFF container.
async fn validate_image_container(path : String) -> Unit {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard size >= 12L else { raise UploadInvalid }
  let header = file.read_exactly(12)
  if header[:8] == b"\x89PNG\r\n\x1a\n"[:] {
    let table : FixedArray[UInt32] = FixedArray::make(256, 0U)
    for index in 0..<256 {
      let mut value = index.reinterpret_as_uint()
      for _ in 0..<8 {
        value = (value >> 1) ^
          (if (value & 1U) == 1U { 0xedb88320U } else { 0U })
      }
      table[index] = value
    }
    let mut offset = 8L
    let mut first = true
    let mut data = false
    let mut ended = false
    while offset < size {
      guard size - offset >= 12L else { raise UploadInvalid }
      let chunk = file.read_exactly_at(8, position=offset)
      let length = image_u32(chunk, 0)
      guard length <= size - offset - 12L else { raise UploadInvalid }
      let kind = chunk[4:8]
      if first && (kind != b"IHDR"[:] || length != 13L) {
        raise UploadInvalid
      }
      if !first && kind == b"IHDR"[:] {
        raise UploadInvalid
      }
      first = false
      if kind == b"IDAT"[:] {
        data = true
      }
      let mut crc = 0xffffffffU
      let mut cursor = offset + 4L
      let end = offset + 8L + length
      while cursor < end {
        let bytes = file.read_exactly_at(
          if end - cursor < 65536L {
            (end - cursor).to_int()
          } else {
            65536
          },
          position=cursor,
        )
        for byte in bytes {
          crc = (crc >> 8) ^
            table[((crc ^ byte.to_uint()) & 255U).reinterpret_as_int()]
        }
        cursor += bytes.length().to_int64()
      }
      let expected = file.read_exactly_at(4, position=end)
      guard (crc ^ 0xffffffffU).to_uint64().reinterpret_as_int64() ==
        image_u32(expected, 0) else {
        raise UploadInvalid
      }
      offset = end + 4L
      if kind == b"IEND"[:] {
        guard length == 0L && offset == size && data else {
          raise UploadInvalid
        }
        ended = true
        break
      }
    }
    guard ended else { raise UploadInvalid }
  } else if header[0] == b'\xff' && header[1] == b'\xd8' {
    guard file.read_exactly_at(2, position=size - 2L) == b"\xff\xd9" else {
      raise UploadInvalid
    }
  } else if header[:4] == b"RIFF"[:] && header[8:12] == b"WEBP"[:] {
    let mut length = 0L
    for i = 7; i >= 4; i = i - 1 {
      length = length * 256L + header[i].to_int64()
    }
    guard length + 8L == size else { raise UploadInvalid }
  } else {
    raise UploadInvalid
  }
}

///|
async fn image_tool_output(reader : &@io.Reader, limit : Int32) -> Bytes {
  let output = @buffer.Buffer()
  while reader.read_some(max_len=4096) is Some(chunk) {
    guard chunk.length() <= limit - output.length() else { raise UploadInvalid }
    output.write_bytesview(chunk[:])
  }
  output.to_bytes()
}

///|
/// Collect bounded pipes concurrently. Overflow cancels the process and both
/// readers through the task group, so diagnostic output cannot grow unchecked.
async fn run_image_tool(
  command : String,
  arguments : Array[String],
) -> (Int32, Bytes) {
  let (stdout, stdout_target) = @process.read_from_process()
  let (stderr, stderr_target) = @process.read_from_process()
  defer stdout.close()
  defer stderr.close()
  @async.with_task_group() <| group => {
    let process = group.spawn(() => {
      @process.run(
        command,
        arguments[:],
        stdout=stdout_target,
        stderr=stderr_target,
        inherit_env=false,
        extra_env={
          "LD_LIBRARY_PATH": @env.get_env_var("OURDOCS_IMAGE_LIBRARY_PATH").unwrap_or(
            "",
          ),
        },
        cancel_handler=@process.hard_cancel(),
      )
    })
    let output = group.spawn(() => image_tool_output(stdout, 4096))
    let diagnostics = group.spawn(() => {
      image_tool_output(stderr, 65536) |> ignore
    })
    let status = process.wait()
    let bytes = output.wait()
    diagnostics.wait()
    (status, bytes)
  }
}
