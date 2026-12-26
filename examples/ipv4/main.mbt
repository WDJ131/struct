///|
/// 配方 1：用 `Struct::new("<BBHHHBBH4s4s")` 解 IPv4 首部前 20 字节。
///
/// 十六进制与 `docs/RECIPES.md` 的配方 1 相同（多字节字段按小端存放，与 `<`
/// 匹配）。真实抓包得到的是网络序（大端）字节
/// `4500003c1c46400040069d18c0a80001c0a8000c`，把 `<` 换成 `>` 即可得到
/// 完全相同的字段值。

///|
/// 取 `Value::UInt` 里的 `UInt64`（配方 1 的标量字段都是无符号整数格式）。
fn as_uint(v : @lib.Value) -> UInt64 {
  match v {
    @lib.Value::UInt(u) => u
    _ => abort("expected Value::UInt")
  }
}

///|
/// 取 `Value::Bytes` 里的字节串（源 / 目的地址是 `4s`）。
fn as_bytes(v : @lib.Value) -> Bytes {
  match v {
    @lib.Value::Bytes(b) => b
    _ => abort("expected Value::Bytes")
  }
}

///|
/// 4 字节 `Bytes` → 点分十进制，例如 `b"\xc0\xa8\x00\x01"` → `"192.168.0.1"`。
fn dotted_quad(b : Bytes) -> String {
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
fn main {
  // 45003c00461c00404006189dc0a80001c0a8000c
  // version=4, IHL=5, TOS=0, total_length=60, id=0x1c46, flags=DF (0x4000),
  // TTL=64, protocol=TCP(6), checksum=0x9d18, src=192.168.0.1, dst=192.168.0.12
  let data : Bytes = b"\x45\x00\x3c\x00\x46\x1c\x00\x40\x40\x06\x18\x9d\xc0\xa8\x00\x01\xc0\xa8\x00\x0c"
  let s = @lib.Struct::new("<BBHHHBBH4s4s") catch {
    e => {
      println("bad format: \{@lib.error_message(e)}")
      return
    }
  }
  let vals = s.unpack(data) catch {
    e => {
      println("unpack failed: \{@lib.error_message(e)}")
      return
    }
  }
  let version_ihl = as_uint(vals[0])
  let dscp_ecn = as_uint(vals[1])
  let flags_frag = as_uint(vals[4])
  let ihl = version_ihl & 0x0FUL
  println("format         = \{s.format()}  (\{s.size()} bytes)")
  println("version        = \{version_ihl >> 4}")
  println("ihl            = \{ihl}  (header = \{ihl * 4UL} bytes)")
  println("dscp           = \{dscp_ecn >> 2}")
  println("ecn            = \{dscp_ecn & 0x03UL}")
  println("total_length   = \{as_uint(vals[2])}")
  println("identification = 0x\{as_uint(vals[3]).to_string(radix=16)}")
  println("flags          = \{flags_frag >> 13}")
  println("frag_offset    = \{flags_frag & 0x1FFFUL}")
  println("ttl            = \{as_uint(vals[5])}")
  println("protocol       = \{as_uint(vals[6])}  (6 = TCP)")
  println("checksum       = 0x\{as_uint(vals[7]).to_string(radix=16)}")
  println("source         = \{dotted_quad(as_bytes(vals[8]))}  (\{vals[8]})")
  println("destination    = \{dotted_quad(as_bytes(vals[9]))}  (\{vals[9]})")
  println("")
  for i, v in vals {
    println("vals[\{i}] = \{v}")
  }
}
