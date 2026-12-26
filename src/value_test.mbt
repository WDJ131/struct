///|
/// `Value` 的 `Show`：输出与 CLI `unpack` 每行一致（`Int(5)`、`UInt(7)`、
/// `Bool(true)`、`Float(1.5)`、`Bytes(616263)`），也用于字符串插值。

///|
test "value show: five variants to_string and interpolation" {
  let i = Value::Int(5)
  let u = Value::UInt(7UL)
  let t = Value::Bool(true)
  let f = Value::Bool(false)
  let x = Value::Float(1.5)
  let b = Value::Bytes(b"abc")
  assert_eq(i.to_string(), "Int(5)")
  assert_eq(u.to_string(), "UInt(7)")
  assert_eq(t.to_string(), "Bool(true)")
  assert_eq(f.to_string(), "Bool(false)")
  assert_eq(x.to_string(), "Float(1.5)")
  assert_eq(b.to_string(), "Bytes(616263)")
  // 字符串插值走同一个 Show 实现
  inspect("\{i}", content="Int(5)")
  inspect("\{u}", content="UInt(7)")
  inspect("\{t}", content="Bool(true)")
  inspect("\{x}", content="Float(1.5)")
  inspect("\{b}", content="Bytes(616263)")
}

///|
test "value show: negative int, large UInt, empty and non-ASCII Bytes" {
  let neg = Value::Int(-5L)
  inspect("\{neg}", content="Int(-5)")
  assert_eq(neg.to_string(), "Int(-5)")
  let min64 : Int64 = -9223372036854775807L - 1L
  assert_eq(Value::Int(min64).to_string(), "Int(-9223372036854775808)")
  let big = Value::UInt(18446744073709551615UL)
  inspect("\{big}", content="UInt(18446744073709551615)")
  assert_eq(
    Value::UInt(0xFFFFFFFFFFFFFFFFUL).to_string(),
    "UInt(18446744073709551615)",
  )
  // 空 Bytes：只有前缀和括号，没有十六进制
  let empty = Value::Bytes(b"")
  inspect("\{empty}", content="Bytes()")
  assert_eq(empty.to_string(), "Bytes()")
  // 非 ASCII 字节（0x80..0xff）按字节原样转小写十六进制
  let raw = Value::Bytes(b"\x00\x80\xff")
  inspect("\{raw}", content="Bytes(0080ff)")
  assert_eq(raw.to_string(), "Bytes(0080ff)")
  // "é" 的 UTF-8 字节是 c3 a9
  let utf8 = Value::Bytes(b"\xc3\xa9")
  inspect("\{utf8}", content="Bytes(c3a9)")
}

///|
test "value show: unpack results render like the CLI" {
  // <bB?ed4s，17 字节：-5, 7, true, 1.5 (e), 1.5 (d), c0a80001
  let vals = unpack(
    "<bB?ed4s", b"\xfb\x07\x01\x00\x3e\x00\x00\x00\x00\x00\x00\xf8\x3f\xc0\xa8\x00\x01",
  )
  let rendered : Array[String] = vals.map(fn(v) { v.to_string() })
  assert_eq(rendered, [
    "Int(-5)", "UInt(7)", "Bool(true)", "Float(1.5)", "Float(1.5)", "Bytes(c0a80001)",
  ])
}
