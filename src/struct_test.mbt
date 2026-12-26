///|
/// 手写测试：Struct 对象、错误变体、c/s/p 边界、浮点特殊值、pack_into /
/// unpack_from / iter_unpack，以及确定性随机记录上的 pack → unpack 往返。
///
/// 与 CPython `struct` 对拍的黄金向量在 `struct_golden_test.mbt`
/// （由 scripts/gen_golden.py 生成）。

///|
fn calcsize_err(fmt : String) -> StructError? {
  try {
    let _ = calcsize(fmt)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn pack_err(fmt : String, vals : Array[Value]) -> StructError? {
  try {
    let _ = pack(fmt, vals)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn unpack_err(fmt : String, data : Bytes) -> StructError? {
  try {
    let _ = unpack(fmt, data)
    None
  } catch {
    e => Some(e)
  }
}

///|
test "Struct object: size / format / endianness / value_count" {
  let s = Struct::new("<IHH")
  assert_eq(s.size(), 8)
  assert_eq(s.format(), "<IHH")
  assert_eq(s.is_big_endian(), false)
  assert_eq(s.value_count(), 3)
  let b = Struct::new(">3x2h")
  assert_eq(b.size(), 7)
  assert_eq(b.is_big_endian(), true)
  assert_eq(b.value_count(), 2)
  let e = Struct::new("")
  assert_eq(e.size(), 0)
  assert_eq(e.value_count(), 0)
  assert_eq(calcsize("   "), 0)
  // 只有前缀、没有格式字符：大小 0（与 Python 的 struct.calcsize('<') == 0 一致）
  assert_eq(calcsize("<"), 0)
  assert_eq(calcsize("!2s3p5x"), 10)
  assert_eq(Struct::new("<4s").value_count(), 1)
  assert_eq(Struct::new("<2c").value_count(), 2)
  assert_eq(Struct::new("<2?3x").value_count(), 2)
  assert_eq(Struct::new("<0H").value_count(), 0)
}

///|
test "formats must name an explicit byte order (no native mode)" {
  // 显式 native 前缀 → UnsupportedOrder
  assert_eq(calcsize_err("@2H"), Some(UnsupportedOrder('@')))
  assert_eq(calcsize_err("=2H"), Some(UnsupportedOrder('=')))
  // 没有前缀：第 0 个字符是格式字符 / 数字 → BadChar(0, 那个字符)
  assert_eq(calcsize_err("2H"), Some(BadChar(0, '2')))
  assert_eq(calcsize_err("I"), Some(BadChar(0, 'I')))
  assert_eq(pack_err("H", [Value::Int(1)]), Some(BadChar(0, 'H')))
}

///|
test "byte-order prefix must be the first character (CPython-compatible)" {
  // CPython 只认 fmt[0] 为字节序前缀：前缀前有空白不是「可忽略的空白」，
  // 而是 struct.error: bad char in struct format。这里定位到下标 0 的空白字符。
  assert_eq(calcsize_err(" <2H"), Some(BadChar(0, ' ')))
  assert_eq(calcsize_err(" <"), Some(BadChar(0, ' ')))
  assert_eq(calcsize_err(" 2H"), Some(BadChar(0, ' ')))
  assert_eq(calcsize_err("\t<2H"), Some(BadChar(0, '\t')))
  assert_eq(calcsize_err("\n<2H"), Some(BadChar(0, '\n')))
  assert_eq(
    pack_err(" <2H", [Value::Int(1), Value::Int(2)]),
    Some(BadChar(0, ' ')),
  )
  assert_eq(unpack_err(" <2H", golden_bytes("01000200")), Some(BadChar(0, ' ')))
  // 纯空白仍然是合法的空格式：大小 0、无项（与 CPython 的 calcsize("   ") == 0 一致）
  assert_eq(calcsize("   "), 0)
  assert_eq(Struct::new("   ").size(), 0)
  assert_eq(Struct::new("   ").fields().length(), 0)
  // 前缀在 fmt[0] 就照常工作；前缀之后的空白仍然可以忽略
  assert_eq(calcsize("<2H"), 4)
  assert_eq(calcsize("< 2H"), 4)
  assert_eq(Struct::new("<2H").is_big_endian(), false)
  assert_eq(Struct::new("> 2H").is_big_endian(), true)
}

///|
test "bad chars and malformed counts" {
  // n / N / P 只在 Python 的 native 模式存在 —— 标准模式下与 Python 一样是坏字符
  assert_eq(calcsize_err("<n"), Some(BadChar(1, 'n')))
  assert_eq(calcsize_err("<N"), Some(BadChar(1, 'N')))
  assert_eq(calcsize_err("<P"), Some(BadChar(1, 'P')))
  assert_eq(calcsize_err("<Z"), Some(BadChar(1, 'Z')))
  assert_eq(calcsize_err("<2H Z"), Some(BadChar(4, 'Z')))
  // 计数与格式字符之间不能有空白
  assert_eq(calcsize_err("<2 H"), Some(BadChar(2, ' ')))
  // 有计数没格式字符
  assert_eq(calcsize_err("<3"), Some(CountWithoutFormat(1)))
  assert_eq(calcsize_err("< 12"), Some(CountWithoutFormat(2)))
  // 计数超出 Int
  assert_eq(calcsize_err("<99999999999H"), Some(CountTooLarge(1)))
  // 单个计数合法但总和溢出 Int
  match calcsize_err("<2000000000s2000000000s") {
    Some(SizeOverflow(_)) => ()
    _ => abort("expected SizeOverflow")
  }
  match calcsize_err("<2000000000H2000000000H") {
    Some(SizeOverflow(_)) => ()
    _ => abort("expected SizeOverflow on repeated fixed items")
  }
}

///|
test "pack: integer range checks (both Int and UInt forms)" {
  assert_eq(golden_hex(pack("<B", [Value::Int(255)])), "ff")
  assert_eq(golden_hex(pack("<b", [Value::Int(-128)])), "80")
  assert_eq(golden_hex(pack("<b", [Value::Int(127)])), "7f")
  assert_eq(golden_hex(pack("<h", [Value::Int(-32768)])), "0080")
  assert_eq(golden_hex(pack("<H", [Value::Int(65535)])), "ffff")
  assert_eq(golden_hex(pack("<i", [Value::Int(-2147483648L)])), "00000080")
  assert_eq(golden_hex(pack("<I", [Value::UInt(0xFFFFFFFFUL)])), "ffffffff")
  let min64 : Int64 = -9223372036854775807L - 1L
  assert_eq(golden_hex(pack("<q", [Value::Int(min64)])), "0000000000000080")
  assert_eq(
    golden_hex(pack("<Q", [Value::UInt(0xFFFFFFFFFFFFFFFFUL)])),
    "ffffffffffffffff",
  )
  // 越界（每个宽度、有符号无符号各一组）
  assert_eq(pack_err("<B", [Value::Int(256)]), Some(ValueOutOfRange('B', 0)))
  assert_eq(pack_err("<B", [Value::Int(-1)]), Some(ValueOutOfRange('B', 0)))
  assert_eq(pack_err("<b", [Value::Int(128)]), Some(ValueOutOfRange('b', 0)))
  assert_eq(pack_err("<b", [Value::Int(-129)]), Some(ValueOutOfRange('b', 0)))
  assert_eq(pack_err("<H", [Value::Int(65536)]), Some(ValueOutOfRange('H', 0)))
  assert_eq(pack_err("<h", [Value::Int(32768)]), Some(ValueOutOfRange('h', 0)))
  assert_eq(
    pack_err("<I", [Value::Int(4294967296L)]),
    Some(ValueOutOfRange('I', 0)),
  )
  assert_eq(pack_err("<Q", [Value::Int(-1)]), Some(ValueOutOfRange('Q', 0)))
  assert_eq(
    pack_err("<q", [Value::UInt(0x8000000000000000UL)]),
    Some(ValueOutOfRange('q', 0)),
  )
  assert_eq(
    pack_err("<L", [Value::UInt(0x100000000UL)]),
    Some(ValueOutOfRange('L', 0)),
  )
  // 类型放宽：Bool 当整数；UInt 可以喂有符号格式（范围之内）
  assert_eq(golden_hex(pack("<B", [Value::Bool(true)])), "01")
  assert_eq(golden_hex(pack("<q", [Value::UInt(5UL)])), "0500000000000000")
  assert_eq(golden_hex(pack("<b", [Value::UInt(127UL)])), "7f")
  // 错误带的是实参下标
  assert_eq(
    pack_err("<2B", [Value::Int(1), Value::Int(300)]),
    Some(ValueOutOfRange('B', 1)),
  )
}

///|
test "pack: wrong types and item counts" {
  assert_eq(pack_err("<B", [Value::Float(1.0)]), Some(WrongType('B', 0)))
  assert_eq(
    pack_err("<f", [Value::Bytes(golden_bytes("00"))]),
    Some(WrongType('f', 0)),
  )
  assert_eq(pack_err("<c", [Value::Int(1)]), Some(WrongType('c', 0)))
  assert_eq(pack_err("<s", [Value::Int(1)]), Some(WrongType('s', 0)))
  assert_eq(pack_err("<p", [Value::Float(1.0)]), Some(WrongType('p', 0)))
  assert_eq(
    pack_err("<H", [Value::Int(1), Value::Int(2)]),
    Some(ExpectedItems(1, 2)),
  )
  assert_eq(pack_err("<2H", [Value::Int(1)]), Some(ExpectedItems(2, 1)))
  let empty : Array[Value] = []
  assert_eq(pack_err("<2H", empty), Some(ExpectedItems(2, 0)))
  assert_eq(pack_err("<H", empty), Some(ExpectedItems(1, 0)))
  // count = 0 的格式不需要实参
  assert_eq(golden_hex(pack("<0H", [])), "")
  assert_eq(pack_err("<0H", [Value::Int(1)]), Some(ExpectedItems(0, 1)))
}

///|
test "c / s / p: truncation, zero padding, length byte" {
  assert_eq(golden_hex(pack("<c", [Value::Bytes(golden_bytes("61"))])), "61")
  assert_eq(
    pack_err("<c", [Value::Bytes(golden_bytes("6162"))]),
    Some(BadBytesLength(2)),
  )
  assert_eq(
    pack_err("<c", [Value::Bytes(golden_bytes(""))]),
    Some(BadBytesLength(0)),
  )
  // s：不够补零，超了截断（Python 的行为）
  assert_eq(
    golden_hex(pack("<4s", [Value::Bytes(golden_bytes("6162"))])),
    "61620000",
  )
  assert_eq(
    golden_hex(pack("<2s", [Value::Bytes(golden_bytes("616263"))])),
    "6162",
  )
  // p：长度字节 = min(len, count-1)，其余补零
  assert_eq(
    golden_hex(pack("<5p", [Value::Bytes(golden_bytes("6162"))])),
    "0261620000",
  )
  assert_eq(
    golden_hex(pack("<5p", [Value::Bytes(golden_bytes("6162636465"))])),
    "0461626364",
  )
  // count = 0 的 p：pack 产出空串，unpack 得到空 Bytes
  assert_eq(golden_hex(pack("<0p", [Value::Bytes(golden_bytes("6162"))])), "")
  let p0 = unpack("<0p", b"")
  assert_eq(p0.length(), 1)
  assert_eq(p0[0], Value::Bytes(b""))
  // unpack p：长度字节大于 count-1 时按 count-1 截
  let got = unpack("<5p", golden_bytes("0561626364"))
  assert_eq(got[0], Value::Bytes(golden_bytes("61626364")))
  // 长度字节大于 count-1：按 count-1 读满（与 Python 的 <5p 行为一致）
  let got2 = unpack("<5p", golden_bytes("0961000000"))
  assert_eq(got2[0], Value::Bytes(golden_bytes("61000000")))
}

///|
test "c / s / p: p content is capped by count-1, not by 255" {
  // 回归（fuzz 的 <300p 用例发现）：CPython 的 'p' 只有**长度字节**封顶 255，
  // 内容照写 min(len, count - 1) 字节；count - 1 > 255 且 len > 255 时两者不同。
  let p300 = pack("<300p", [Value::Bytes(Bytes::make(300, b'A'))])
  assert_eq(p300.length(), 300)
  assert_eq(p300[0], b'\xff')
  let mut i = 1
  while i < 300 {
    assert_eq(p300[i], b'A')
    i = i + 1
  }
  // 读回：长度字节封顶 255 → unpack 只取前 255 字节（与 CPython 一致）
  let back = unpack("<300p", p300)
  assert_eq(back.length(), 1)
  assert_eq(back[0], Value::Bytes(Bytes::make(255, b'A')))
  // count = 260, len = 259：长度字节 255，内容 259 字节，不补零
  let p260 = pack(">260p", [Value::Bytes(Bytes::make(259, b'B'))])
  assert_eq(p260.length(), 260)
  assert_eq(p260[0], b'\xff')
  let mut j = 1
  while j < 260 {
    assert_eq(p260[j], b'B')
    j = j + 1
  }
  // count = 257, len = 256：内容 256 字节（仍不封顶 255），长度字节 255
  let p257 = pack("<257p", [Value::Bytes(Bytes::make(256, b'C'))])
  assert_eq(p257.length(), 257)
  assert_eq(p257[0], b'\xff')
  assert_eq(p257[256], b'C')
}

///|
test "floats: inf / -inf / nan / -0.0 bytes" {
  let inf = golden_dbl(0x7FF0000000000000UL)
  let ninf = golden_dbl(0xFFF0000000000000UL)
  let nan = golden_dbl(0x7FF8000000000000UL)
  let nzero = golden_dbl(0x8000000000000000UL)
  assert_eq(golden_hex(pack("<e", [Value::Float(inf)])), "007c")
  assert_eq(golden_hex(pack(">e", [Value::Float(ninf)])), "fc00")
  assert_eq(golden_hex(pack("<e", [Value::Float(nan)])), "007e")
  assert_eq(golden_hex(pack("<f", [Value::Float(inf)])), "0000807f")
  assert_eq(golden_hex(pack("<f", [Value::Float(ninf)])), "000080ff")
  assert_eq(golden_hex(pack("<f", [Value::Float(nan)])), "0000c07f")
  assert_eq(golden_hex(pack("<f", [Value::Float(nzero)])), "00000080")
  assert_eq(golden_hex(pack("<d", [Value::Float(nzero)])), "0000000000000080")
  // payload 非零的 NaN：本库把 e / f 一律归一到静默 NaN（payload 清零，符号保留），
  // d 逐位直通。CPython 的 f32 会保留高 23 位 payload（"a291c07f"），见 DIVERGENCES §6。
  let nan_payload = golden_dbl(0x7FF8123456789ABCUL)
  assert_eq(golden_hex(pack("<e", [Value::Float(nan_payload)])), "007e")
  assert_eq(golden_hex(pack("<f", [Value::Float(nan_payload)])), "0000c07f")
  assert_eq(
    golden_hex(pack("<d", [Value::Float(nan_payload)])),
    "bc9a78563412f87f",
  )
  // 解包：inf 精确，NaN 仍是 NaN
  match unpack("<e", golden_bytes("007c"))[0] {
    Float(d) => assert_eq(golden_dbl_bits(d), 0x7FF0000000000000UL)
    _ => abort("expected Float")
  }
  match unpack("<f", golden_bytes("000080ff"))[0] {
    Float(d) => assert_eq(golden_dbl_bits(d), 0xFFF0000000000000UL)
    _ => abort("expected Float")
  }
  match unpack("<e", golden_bytes("007e"))[0] {
    Float(d) => assert_true(d != d)
    _ => abort("expected Float")
  }
  match unpack("<f", golden_bytes("0000c07f"))[0] {
    Float(d) => assert_true(d != d)
    _ => abort("expected Float")
  }
  // -0.0
  match unpack("<d", golden_bytes("0000000000000080"))[0] {
    Float(d) => assert_eq(golden_dbl_bits(d), 0x8000000000000000UL)
    _ => abort("expected Float")
  }
}

///|
test "floats: overflow raises FloatOverflow (Python OverflowError)" {
  // 65520.0 恰好是 65504 与 65536 的中点，平局取偶 → 舍入到无穷 → 溢出
  assert_eq(pack_err("<e", [Value::Float(65520.0)]), Some(FloatOverflow('e')))
  assert_eq(pack_err("<e", [Value::Float(-65520.0)]), Some(FloatOverflow('e')))
  // 65519 离 65504 更近 → 不溢出
  assert_eq(golden_hex(pack("<e", [Value::Float(65519.0)])), "ff7b")
  // 1e39 对 f 太大
  let big = golden_dbl(0x48078287F49C4A1DUL)
  assert_eq(pack_err("<f", [Value::Float(big)]), Some(FloatOverflow('f')))
  // 浮点格式也收整数实参（Python 的 Duck typing）
  assert_eq(golden_hex(pack("<f", [Value::Int(1)])), "0000803f")
  assert_eq(golden_hex(pack("<e", [Value::Int(2)])), "0040")
  // ? 收任意数字：非零为 true
  assert_eq(golden_hex(pack("<?", [Value::Int(5)])), "01")
  assert_eq(golden_hex(pack("<?", [Value::Int(0)])), "00")
  assert_eq(golden_hex(pack("<?", [Value::Float(0.0)])), "00")
}

///|
test "unpack: buffer size must match exactly" {
  assert_eq(
    unpack_err("<H", golden_bytes("00")),
    Some(BufferSizeMismatch(2, 1)),
  )
  assert_eq(
    unpack_err("<H", golden_bytes("010000")),
    Some(BufferSizeMismatch(2, 3)),
  )
  assert_eq(unpack_err("<H", b""), Some(BufferSizeMismatch(2, 0)))
  assert_eq(unpack("", b"").length(), 0)
  assert_eq(unpack("<", b"").length(), 0)
  // size 为 0 的格式，非空缓冲区也是长度不符
  assert_eq(unpack_err("<", golden_bytes("00")), Some(BufferSizeMismatch(0, 1)))
}

///|
test "unpack_from: offset handling" {
  let data = golden_bytes("ff010002")
  // offset = 1: [01 00] → 1
  let a = unpack_from("<H", data, offset=1)
  assert_eq(a.length(), 1)
  assert_eq(a[0], Value::UInt(1UL))
  // 默认 offset = 0: [ff 01] → 0x01ff
  let b = unpack_from("<H", data)
  assert_eq(b[0], Value::UInt(0x01FFUL))
  // 错误：负偏移 / 越界（不能吞掉部分重叠的错误）
  assert_eq(unpack_err_from("<H", data, -1), Some(OffsetOutOfRange(-1, 2, 4)))
  assert_eq(unpack_err_from("<H", data, 3), Some(OffsetOutOfRange(3, 2, 4)))
  assert_eq(unpack_err_from("<H", data, 99), Some(OffsetOutOfRange(99, 2, 4)))
  // offset 恰好放得下: [00 02] → 0x0200
  let c = unpack_from("<H", data, offset=2)
  assert_eq(c[0], Value::UInt(0x0200UL))
}

///|
fn unpack_err_from(fmt : String, data : Bytes, off : Int32) -> StructError? {
  try {
    let _ = unpack_from(fmt, data, offset=off)
    None
  } catch {
    e => Some(e)
  }
}

///|
test "pack_into: writes into the caller's buffer" {
  let buf : Array[Byte] = Array::make(8, b'\x00')
  pack_into("<H", buf, 2, [Value::UInt(0x1234UL)])
  assert_eq(golden_hex(Bytes::from_array(buf)), "0000341200000000")
  // 不够大 → OffsetOutOfRange；不自动扩容、不部分写入
  let small : Array[Byte] = Array::make(1, b'\x00')
  let e = try {
    pack_into("<H", small, 0, [Value::UInt(1UL)])
    None
  } catch {
    e => Some(e)
  }
  assert_eq(e, Some(OffsetOutOfRange(0, 2, 1)))
  assert_eq(golden_hex(Bytes::from_array(small)), "00")
  let e2 = try {
    pack_into("<H", small, -1, [Value::UInt(1UL)])
    None
  } catch {
    e => Some(e)
  }
  assert_eq(e2, Some(OffsetOutOfRange(-1, 2, 1)))
}

///|
test "iter_unpack: records, multiple-of-size check, empty cases" {
  let recs = iter_unpack("<H", golden_bytes("010002000300"))
  assert_eq(recs.length(), 3)
  assert_eq(recs[0][0], Value::UInt(1UL))
  assert_eq(recs[1][0], Value::UInt(2UL))
  assert_eq(recs[2][0], Value::UInt(3UL))
  // 空输入 → 空数组
  assert_eq(iter_unpack("<H", b"").length(), 0)
  // 长度不是 size 的倍数
  let e = try {
    let _ = iter_unpack("<H", golden_bytes("010002"))
    None
  } catch {
    e => Some(e)
  }
  assert_eq(e, Some(NotMultiple(2, 3)))
  // 空格式串（size = 0）：只有空缓冲区合法
  assert_eq(iter_unpack("", b"").length(), 0)
  let e0 = try {
    let _ = iter_unpack("", golden_bytes("00"))
    None
  } catch {
    e => Some(e)
  }
  assert_eq(e0, Some(NotMultiple(0, 1)))
}

///|
test "error_message: every variant renders a non-empty sentence" {
  let errs : Array[StructError] = [
    BadChar(1, 'Z'),
    BadChar(0, ' '),
    UnsupportedOrder('@'),
    CountWithoutFormat(1),
    CountTooLarge(1),
    SizeOverflow(3),
    ExpectedItems(2, 1),
    WrongType('B', 0),
    ValueOutOfRange('B', 0),
    FloatOverflow('e'),
    BadBytesLength(2),
    BufferSizeMismatch(2, 1),
    OffsetOutOfRange(0, 2, 1),
    NotMultiple(2, 3),
  ]
  for _, e in errs {
    assert_true(error_message(e).length() > 0)
  }
  assert_true(error_message(UnsupportedOrder('@')).contains("native"))
  assert_true(error_message(BadChar(0, ' ')).contains("bad char"))
  assert_true(error_message(BadChar(0, ' ')).contains("offset 0"))
}

///|
/// 测试侧自己按格式字符表算单元宽度（`fixed_item_size` 是库里私有的）。
fn test_unit_size(code : Char) -> Int32 {
  match code {
    'b' | 'B' | 'c' | '?' => 1
    'h' | 'H' | 'e' => 2
    'i' | 'I' | 'l' | 'L' | 'f' => 4
    'q' | 'Q' | 'd' => 8
    _ => 0
  }
}

///|
fn lcg_next(s : UInt64) -> UInt64 {
  s * 6364136223846793005UL + 1442695040888963407UL
}

///|
test "property: pack -> unpack round-trip on deterministic random records" {
  let mut s = 0x0123456789ABCDEFUL
  let big_fmt = ">bBhHiIlLqQ"
  let little_fmt = "<bBhHiIlLqQ"
  for iter = 0; iter < 300; iter = iter + 1 {
    s = lcg_next(s)
    let r = s
    let vals : Array[Value] = [
      Value::Int((r & 0xFFUL).to_int64() - 128L),
      Value::UInt(r & 0xFFUL),
      Value::Int(((r >> 8) & 0xFFFFUL).to_int64() - 32768L),
      Value::UInt((r >> 8) & 0xFFFFUL),
      Value::Int(((r >> 16) & 0xFFFFFFFFUL).to_int64() - 2147483648L),
      Value::UInt((r >> 16) & 0xFFFFFFFFUL),
      Value::Int(((r >> 24) & 0xFFFFFFFFUL).to_int64() - 2147483648L),
      Value::UInt((r >> 24) & 0xFFFFFFFFUL),
      Value::Int(r.to_int64()),
      Value::UInt(r ^ 0xFFFFFFFFFFFFFFFFUL),
    ]
    for _, fmt in [little_fmt, big_fmt] {
      let bytes = pack(fmt, vals)
      assert_eq(bytes.length(), calcsize(fmt))
      let back = unpack(fmt, bytes)
      assert_eq(back, vals)
      // 同一份值，大小端只是字节序不同：长度相同、逐字段往返一致
    }
  }
}

///|
test "property: floats / bytes / padding round-trip on random records" {
  let mut s = 0xFEEDFACECAFEBEEFUL
  for iter = 0; iter < 200; iter = iter + 1 {
    s = lcg_next(s)
    let r = s
    // 小整数做浮点：在 e / f / d 里都精确
    let d1 = (r % 1000UL).to_int64().to_double()
    let d2 = (r % 997UL).to_int64().to_double() * 0.5
    let d3 = (r % 513UL).to_int64().to_double() * 0.25
    let fs = "<e2f3d"
    let fvals : Array[Value] = [
      Value::Float(d1),
      Value::Float(d2),
      Value::Float(d3),
      Value::Float(-d1),
      Value::Float(d2 + 1.0),
      Value::Float(d3 - 2.0),
    ]
    assert_eq(unpack(fs, pack(fs, fvals)), fvals)
    // bytes：s 精确长度 / p 长度 ≤ count-1 / c 1 字节
    let bs = "<4s3p2c"
    let content = golden_bytes("A1B2C3")
    let pcontent = golden_bytes("D4E5")
    let bvals : Array[Value] = [
      Value::Bytes(golden_bytes("01020304")),
      Value::Bytes(pcontent),
      Value::Bytes(golden_bytes("FF")),
      Value::Bytes(golden_bytes("00")),
    ]
    assert_eq(unpack(bs, pack(bs, bvals)), bvals)
    // 带 x 填充与 ? 的混合格式
    let ms = ">2xH?3x"
    let mvals : Array[Value] = [
      Value::UInt(r & 0xFFFFUL),
      Value::Bool(r % 2UL == 0UL),
    ]
    assert_eq(unpack(ms, pack(ms, mvals)), mvals)
    let _ = content
  }
}

///|
test "invariant: '>' reverses the bytes inside each numeric field of '<'" {
  // 注意是**逐字段**反转，不是整串反转：整串反转会把字段顺序也倒过来。
  let body = "2HIqefd2e3f"
  let vals : Array[Value] = [
    Value::UInt(1UL),
    Value::UInt(0xABCDUL),
    Value::UInt(0xDEADBEEFUL),
    Value::Int(-1234567890123L),
    Value::Float(1.5),
    Value::Float(0.5),
    Value::Float(-2.25),
    Value::Float(1.0),
    Value::Float(2.0),
    Value::Float(0.25),
    Value::Float(-1.0),
    Value::Float(100.5),
  ]
  let le = pack("<" + body, vals)
  let be = pack(">" + body, vals)
  assert_eq(le.length(), be.length())
  let st = Struct::new("<" + body)
  let mut covered = 0
  for _, f in st.fields() {
    let unit = test_unit_size(f.code)
    // 重复计数是「count 个单元」：每个单元各自反转（不是整个字段块反转）
    let mut k = 0
    while k < f.count {
      let mut i = 0
      while i < unit {
        assert_eq(
          le[f.offset + k * unit + i],
          be[f.offset + k * unit + unit - 1 - i],
        )
        i = i + 1
      }
      k = k + 1
    }
    covered = covered + unit * f.count
  }
  assert_eq(covered, le.length())
  // "!" 与 ">" 等价
  assert_eq(pack("!" + body, vals), be)
  // 两个方向都能解回原值
  assert_eq(unpack(">" + body, be), vals)
  assert_eq(unpack("<" + body, le), vals)
}

///|
test "floats: f overflow boundary (max finite vs rounds-to-infinity)" {
  // 3.4028234663852886e38 是 f32 最大有限值（0x7f7fffff）—— 不溢出
  let maxf = golden_dbl(0x47EFFFFFE0000000UL)
  assert_eq(golden_hex(pack("<f", [Value::Float(maxf)])), "ffff7f7f")
  // 3.4028235677973366e38 舍入到 2^128 → 溢出（Python 也抛 OverflowError）
  let over = golden_dbl(0x47EFFFFFF0000000UL)
  assert_eq(pack_err("<f", [Value::Float(over)]), Some(FloatOverflow('f')))
  // 65504.0 是 f16 最大有限值；-65504.0 同理
  assert_eq(golden_hex(pack("<e", [Value::Float(65504.0)])), "ff7b")
  assert_eq(golden_hex(pack("<e", [Value::Float(-65504.0)])), "fffb")
  assert_eq(pack_err("<e", [Value::Float(-65521.0)]), Some(FloatOverflow('e')))
}
