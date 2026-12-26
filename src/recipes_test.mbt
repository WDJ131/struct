///|
/// `docs/RECIPES.md` 里的三条配方的可执行锁：每条配方的十六进制、格式串、
/// 解码结果与字段解读都断言在这里。期望值来自 CPython 3.11 的 `struct`
/// （见 PR 描述里的验证命令）。

///|
/// 取 `Value::UInt` 里的 `UInt64`；配方测试只对无符号整数格式用。
fn recipe_uint(v : Value) -> UInt64 {
  match v {
    UInt(u) => u
    _ => abort("expected Value::UInt")
  }
}

///|
/// 文档配方 1 里的 `dotted_quad`：4 字节 `Bytes` → `a.b.c.d`。
fn recipe_dotted_quad(b : Bytes) -> String {
  let sb = StringBuilder()
  for i = 0; i < b.length(); i = i + 1 {
    if i > 0 {
      sb.write_char('.')
    }
    sb.write_string(b[i].to_int().to_string())
  }
  sb.to_string()
}

///|
test "recipe 1: IPv4 首部前 20 字节（小端布局，<BBHHHBBH4s4s）" {
  let fmt = "<BBHHHBBH4s4s"
  assert_eq(calcsize(fmt), 20)
  let hdr = golden_bytes("45003c00461c00404006189dc0a80001c0a8000c")
  assert_eq(hdr.length(), 20)
  // docs/RECIPES.md 与 examples/ipv4 里的字节字面量写法
  assert_eq(
    b"\x45\x00\x3c\x00\x46\x1c\x00\x40\x40\x06\x18\x9d\xc0\xa8\x00\x01\xc0\xa8\x00\x0c",
    hdr,
  )
  let vals = unpack(fmt, hdr)
  assert_eq(vals, [
    Value::UInt(69UL),
    Value::UInt(0UL),
    Value::UInt(60UL),
    Value::UInt(7238UL),
    Value::UInt(16384UL),
    Value::UInt(64UL),
    Value::UInt(6UL),
    Value::UInt(40216UL),
    Value::Bytes(b"\xc0\xa8\x00\x01"),
    Value::Bytes(b"\xc0\xa8\x00\x0c"),
  ])
  // version + IHL：0x45 → version 4，IHL 5（首部 5 × 4 = 20 字节）
  let version_ihl = recipe_uint(vals[0])
  assert_eq(version_ihl >> 4, 4UL)
  assert_eq(version_ihl & 0x0FUL, 5UL)
  // DSCP + ECN：0x00
  let dscp_ecn = recipe_uint(vals[1])
  assert_eq(dscp_ecn >> 2, 0UL)
  assert_eq(dscp_ecn & 0x03UL, 0UL)
  assert_eq(recipe_uint(vals[2]), 60UL)
  assert_eq(recipe_uint(vals[3]), 0x1c46UL)
  // flags + fragment offset：0x4000 → DF 置位，片偏移 0
  let flags_frag = recipe_uint(vals[4])
  assert_eq(flags_frag >> 13, 2UL)
  assert_eq(flags_frag & 0x1FFFUL, 0UL)
  assert_eq(recipe_uint(vals[5]), 64UL)
  assert_eq(recipe_uint(vals[6]), 6UL) // TCP
  assert_eq(recipe_uint(vals[7]), 0x9d18UL)
  // 源 / 目的地址是 4 字节 Bytes，自己点分十进制
  match (vals[8], vals[9]) {
    (Bytes(src), Bytes(dst)) => {
      assert_eq(recipe_dotted_quad(src), "192.168.0.1")
      assert_eq(recipe_dotted_quad(dst), "192.168.0.12")
    }
    _ => abort("expected Bytes for IPv4 addresses")
  }
  // Value 的 Show 直接给出文档里的 Bytes(c0a80001)
  assert_eq(vals[8].to_string(), "Bytes(c0a80001)")
  assert_eq(vals[9].to_string(), "Bytes(c0a8000c)")
}

///|
test "recipe 1 note: 抓包得到的网络序（大端）首部用 > 得到同样字段" {
  // 网线上真实的 IPv4 首部是网络序；这里校验和的 0x9d18 是对整段首部做
  // 16 位反码和得到 0xffff 的正确值。
  let wire = golden_bytes("4500003c1c46400040069d18c0a80001c0a8000c")
  let le = golden_bytes("45003c00461c00404006189dc0a80001c0a8000c")
  assert_eq(unpack(">BBHHHBBH4s4s", wire), unpack("<BBHHHBBH4s4s", le))
}

///|
test "recipe 2: PNG IHDR chunk 头（>I4s + data + >I CRC）" {
  assert_eq(calcsize(">I4s"), 8)
  assert_eq(calcsize(">I"), 4)
  // 一张 1×1 RGBA 8-bit PNG 的 IHDR chunk（25 字节）
  let chunk = golden_bytes("0000000d49484452000000010000000108060000001f15c489")
  assert_eq(chunk.length(), 25)
  // docs/RECIPES.md 里的字节字面量写法
  assert_eq(
    b"\x00\x00\x00\x0dIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89",
    chunk,
  )
  // 头 8 字节：length = 13，type = "IHDR"
  assert_eq(unpack(">I4s", chunk[0:8].to_owned()), [
    Value::UInt(13UL),
    Value::Bytes(b"IHDR"),
  ])
  // data 的长度取自 length；type + data 之后的 4 字节是 CRC
  assert_eq(chunk[8:21].to_owned(), golden_bytes("00000001000000010806000000"))
  assert_eq(unpack(">I", chunk[21:25].to_owned()), [Value::UInt(0x1f15c489UL)])
  // 长度固定时也可一次解完：length, type, data, CRC
  assert_eq(unpack(">I4s13sI", chunk), [
    Value::UInt(13UL),
    Value::Bytes(b"IHDR"),
    Value::Bytes(golden_bytes("00000001000000010806000000")),
    Value::UInt(521520265UL),
  ])
  // IHDR 的 13 字节 data：宽 1、高 1、bit depth 8、color type 6（RGBA）、
  // compression 0、filter 0、interlace 0
  assert_eq(unpack(">IIBBBBB", chunk[8:21].to_owned()), [
    Value::UInt(1UL),
    Value::UInt(1UL),
    Value::UInt(8UL),
    Value::UInt(6UL),
    Value::UInt(0UL),
    Value::UInt(0UL),
    Value::UInt(0UL),
  ])
}

///|
test "recipe 3: WAV RIFF 标准 44 字节头（<4sI4s4sIHHIIHH4sI）" {
  let fmt = "<4sI4s4sIHHIIHH4sI"
  assert_eq(calcsize(fmt), 44)
  // 44.1 kHz、单声道、16-bit PCM，data 长 88200 字节（1 秒）
  let wav = golden_bytes(
    "52494646ac58010057415645666d7420100000000100010044ac000088580100020010006461746188580100",
  )
  assert_eq(wav.length(), 44)
  // docs/RECIPES.md 里的字节字面量写法
  assert_eq(
    b"RIFF\xac\x58\x01\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x44\xac\x00\x00\x88\x58\x01\x00\x02\x00\x10\x00data\x88\x58\x01\x00",
    wav,
  )
  let vals = unpack(fmt, wav)
  assert_eq(vals, [
    Value::Bytes(b"RIFF"),
    Value::UInt(88236UL), // RIFF chunk size = 36 + data size
    Value::Bytes(b"WAVE"),
    Value::Bytes(b"fmt "),
    Value::UInt(16UL), // fmt chunk size
    Value::UInt(1UL), // audio format = PCM
    Value::UInt(1UL), // channels = mono
    Value::UInt(44100UL), // sample rate
    Value::UInt(88200UL), // byte rate
    Value::UInt(2UL), // block align
    Value::UInt(16UL), // bits per sample
    Value::Bytes(b"data"),
    Value::UInt(88200UL), // data size
  ])
  // 头里的一致性关系：byte rate / block align / RIFF size
  let channels = recipe_uint(vals[6])
  let sample_rate = recipe_uint(vals[7])
  let byte_rate = recipe_uint(vals[8])
  let block_align = recipe_uint(vals[9])
  let bits_per_sample = recipe_uint(vals[10])
  let data_size = recipe_uint(vals[12])
  assert_eq(byte_rate, sample_rate * channels * bits_per_sample / 8UL)
  assert_eq(block_align, channels * bits_per_sample / 8UL)
  assert_eq(recipe_uint(vals[1]) + 8UL, 44UL + data_size)
}
