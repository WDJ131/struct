///|
/// 黄金向量测试的辅助函数（与 `struct_golden_test.mbt` 配套）。

///|
/// 由 IEEE-754 位模式造一个 Double（±0、±inf、NaN 用）。
fn golden_dbl(bits : UInt64) -> Double {
  bits.reinterpret_as_double()
}

///|
/// 取 Double 的 IEEE-754 位模式（逐位比较浮点数，避开 NaN 的等值问题）。
fn golden_dbl_bits(d : Double) -> UInt64 {
  d.reinterpret_as_uint64()
}

///|
/// 十六进制数字 → 0..15。
fn hex_nibble(c : Char) -> Int32 {
  if c >= '0' && c <= '9' {
    c.to_int() - '0'.to_int()
  } else if c >= 'a' && c <= 'f' {
    c.to_int() - 'a'.to_int() + 10
  } else {
    c.to_int() - 'A'.to_int() + 10
  }
}

///|
/// `Bytes` → 小写十六进制串。
fn golden_hex(b : Bytes) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for i = 0; i < b.length(); i = i + 1 {
    let v = b[i].to_int()
    sb.write_char(digits.get_char(v / 16).unwrap())
    sb.write_char(digits.get_char(v % 16).unwrap())
  }
  sb.to_string()
}

///|
/// 十六进制串 → `Bytes`。
fn golden_bytes(hexstr : String) -> Bytes {
  let cs = hexstr.to_array()
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < cs.length() {
    let hi = hex_nibble(cs[i])
    let lo = hex_nibble(cs[i + 1])
    out.push((hi * 16 + lo).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}
