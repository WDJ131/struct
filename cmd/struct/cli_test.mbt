///|
/// CLI 的纯逻辑测试：token 解析、参数表、三个子命令的 Result。
/// 退出码本身测不了（`@sys.exit` 会结束进程），但「该走哪个码」的判定可以。

///|
fn argv3(cmd : String, k1 : String, v1 : String) -> Args {
  parse_args(["struct", cmd, "--\{k1}", v1])
}

///|
fn argv5(
  cmd : String,
  k1 : String,
  v1 : String,
  k2 : String,
  v2 : String,
) -> Args {
  parse_args(["struct", cmd, "--\{k1}", v1, "--\{k2}", v2])
}

///|
test "cli: normalize_command maps help aliases" {
  assert_eq(normalize_command("help"), "help")
  assert_eq(normalize_command("--help"), "help")
  assert_eq(normalize_command("-h"), "help")
  assert_eq(normalize_command("pack"), "pack")
}

///|
test "cli: hex_of and bytes_of_hex" {
  assert_eq(hex_of(bytes_of_hex("00ff10").unwrap()), "00ff10")
  assert_eq(hex_of(bytes_of_hex("").unwrap()), "")
  assert_eq(hex_of(bytes_of_hex("A1B2").unwrap()), "a1b2")
  assert_eq(bytes_of_hex("0") is None, true)
  assert_eq(bytes_of_hex("zz") is None, true)
  assert_eq(bytes_of_hex("0g") is None, true)
}

///|
test "cli: parse_int64_tok and parse_uint64_tok" {
  assert_eq(parse_int64_tok("42"), Some(42L))
  assert_eq(parse_int64_tok("-5"), Some(-5L))
  assert_eq(parse_int64_tok("+5"), Some(5L))
  assert_eq(parse_int64_tok("0x1f"), Some(31L))
  assert_eq(parse_int64_tok("0X1F"), Some(31L))
  assert_eq(parse_int64_tok("-0x10"), Some(-16L))
  assert_eq(parse_int64_tok("abc"), None)
  assert_eq(parse_int64_tok(""), None)
  assert_eq(parse_int64_tok("-"), None)
  assert_eq(parse_int64_tok("0x"), None)
  assert_eq(parse_int64_tok("1.5"), None)
  assert_eq(
    parse_uint64_tok("18446744073709551615"),
    Some(0xFFFFFFFFFFFFFFFFUL),
  )
  assert_eq(parse_uint64_tok("0xff"), Some(255UL))
  assert_eq(parse_uint64_tok("-1"), None)
  assert_eq(parse_uint64_tok("+7"), Some(7UL))
  assert_eq(parse_uint64_tok("x"), None)
}

///|
test "cli: parse_float_tok specials" {
  assert_eq(parse_float_tok("1.5"), Some(1.5))
  assert_eq(parse_float_tok("-0.25"), Some(-0.25))
  assert_eq(parse_float_tok("inf"), Some(@double.infinity))
  assert_eq(parse_float_tok("-inf"), Some(@double.neg_infinity))
  match parse_float_tok("nan") {
    Some(d) => assert_true(d != d)
    None => abort("nan should parse")
  }
  assert_eq(parse_float_tok("abc"), None)
}

///|
test "cli: args table — unknown option, positional, duplicate" {
  let ok = parse_args([
    "struct", "pack", "--format", "<IHH", "--values", "1,2,3",
  ])
  assert_eq(unknown_arg_error(ok, "pack"), "")
  assert_eq(duplicate_arg_error(ok), "")
  let unknown = parse_args([
    "struct", "pack", "--format", "<IHH", "--bogus", "1",
  ])
  assert_true(unknown_arg_error(unknown, "pack").contains("--bogus"))
  let pos = parse_args(["struct", "pack", "--format", "<IHH", "junk"])
  assert_true(unknown_arg_error(pos, "pack").contains("junk"))
  let dup = parse_args(["struct", "pack", "--format", "<H", "--format", "<H"])
  assert_true(duplicate_arg_error(dup).contains("--format"))
  let help_unknown = parse_args(["struct", "help", "--format", "<H"])
  assert_true(unknown_arg_error(help_unknown, "help").contains("--format"))
  // --key=value 形式
  let eq = parse_args(["struct", "pack", "--format=<H", "--values=1"])
  assert_eq(eq.str("format"), Some("<H"))
  assert_eq(eq.str("values"), Some("1"))
}

///|
test "cli: cmd_calcsize" {
  match cmd_calcsize(argv3("calcsize", "format", "<IHH")) {
    Ok(s) => assert_eq(s, "8")
    Err(_) => abort("calcsize <IHH should succeed")
  }
  match cmd_calcsize(argv3("calcsize", "format", "@IHH")) {
    Err(Data(_)) => ()
    _ => abort("native order must be a data error")
  }
  // 字节序前缀必须在第 0 个字符：前缀前的空白是数据错误
  match cmd_calcsize(argv3("calcsize", "format", " <2H")) {
    Err(Data(m)) => assert_true(m.contains("bad char"))
    _ => abort("leading whitespace before the prefix must be a data error")
  }
  // 纯空白格式串合法：大小 0
  match cmd_calcsize(argv3("calcsize", "format", "   ")) {
    Ok(s) => assert_eq(s, "0")
    Err(_) => abort("whitespace-only format should be size 0")
  }
  match cmd_calcsize(parse_args(["struct", "calcsize"])) {
    Err(Usage(_)) => ()
    _ => abort("missing --format must be a usage error")
  }
}

///|
test "cli: cmd_pack" {
  match cmd_pack(argv5("pack", "format", "<IHH", "values", "1,2,3")) {
    Ok(s) => assert_eq(s, "0100000002000300")
    Err(_) => abort("pack should succeed")
  }
  match cmd_pack(argv5("pack", "format", ">IHH", "values", "1,2,3")) {
    Ok(s) => assert_eq(s, "0000000100020003")
    Err(_) => abort("pack should succeed")
  }
  // 字节用原始 token 的 UTF-8
  match cmd_pack(argv5("pack", "format", "<3s", "values", "abc")) {
    Ok(s) => assert_eq(s, "616263")
    Err(_) => abort("pack bytes should succeed")
  }
  // 浮点 token：inf / 负数
  match cmd_pack(argv5("pack", "format", "<e", "values", "-inf")) {
    Ok(s) => assert_eq(s, "00fc")
    Err(_) => abort("pack -inf should succeed")
  }
  // 十六进制整数 / 负数
  match cmd_pack(argv5("pack", "format", "<b", "values", "-0x80")) {
    Ok(s) => assert_eq(s, "80")
    Err(_) => abort("pack -0x80 should succeed")
  }
  // 错误：值越界 / token 不够 / token 太多 / 格式不合法
  match cmd_pack(argv5("pack", "format", "<B", "values", "300")) {
    Err(Data(m)) => assert_true(m.contains("out of range"))
    _ => abort("300 must be a data error")
  }
  match cmd_pack(argv5("pack", "format", "<2H", "values", "1")) {
    Err(Data(m)) => assert_true(m.contains("not enough"))
    _ => abort("missing token must be a data error")
  }
  match cmd_pack(argv5("pack", "format", "<H", "values", "1,2")) {
    Err(Data(m)) => assert_true(m.contains("too many"))
    _ => abort("extra token must be a data error")
  }
  match cmd_pack(argv3("pack", "format", "@H")) {
    Err(Data(_)) => ()
    _ => abort("native order must be a data error")
  }
  match cmd_pack(parse_args(["struct", "pack"])) {
    Err(Usage(_)) => ()
    _ => abort("missing --format must be a usage error")
  }
  // 无 --values 的零实参格式
  match cmd_pack(argv3("pack", "format", "<")) {
    Ok(s) => assert_eq(s, "")
    Err(_) => abort("pack < should succeed")
  }
}

///|
test "cli: cmd_unpack" {
  match
    cmd_unpack(argv5("unpack", "format", "<IHH", "hex", "0100000002000300")) {
    Ok(s) => assert_eq(s, "UInt(1)\nUInt(2)\nUInt(3)")
    Err(_) => abort("unpack should succeed")
  }
  match cmd_unpack(argv5("unpack", "format", "<e", "hex", "003e")) {
    Ok(s) => assert_eq(s, "Float(1.5)")
    Err(_) => abort("unpack e should succeed")
  }
  match cmd_unpack(argv5("unpack", "format", "<3s", "hex", "616263")) {
    Ok(s) => assert_eq(s, "Bytes(616263)")
    Err(_) => abort("unpack s should succeed")
  }
  match cmd_unpack(argv5("unpack", "format", "<?2?", "hex", "010001")) {
    Ok(s) => assert_eq(s, "Bool(true)\nBool(false)\nBool(true)")
    Err(_) => abort("unpack bools should succeed")
  }
  match cmd_unpack(argv5("unpack", "format", "<bBh", "hex", "ffffffff")) {
    Ok(s) => assert_eq(s, "Int(-1)\nUInt(255)\nInt(-1)")
    Err(_) => abort("unpack mixed should succeed")
  }
  // 错误：hex 不合法 / 长度不符
  match cmd_unpack(argv5("unpack", "format", "<H", "hex", "0")) {
    Err(Data(_)) => ()
    _ => abort("odd hex must be a data error")
  }
  match cmd_unpack(argv5("unpack", "format", "<H", "hex", "0100ff")) {
    Err(Data(m)) => assert_true(m.contains("unpack requires a buffer"))
    _ => abort("size mismatch must be a data error")
  }
  match cmd_unpack(argv3("unpack", "format", "<H")) {
    Err(Usage(_)) => ()
    _ => abort("missing --hex must be a usage error")
  }
}

///|
test "cli: cmd_layout prints aligned columns and total" {
  let expected_ihh = "offset  size  code  count\n0       4     I     1\n4       2     H     1\n6       2     H     1\ntotal: 8 bytes"
  match cmd_layout(argv3("layout", "format", "<IHH")) {
    Ok(s) => assert_eq(s, expected_ihh)
    Err(_) => abort("layout <IHH should succeed")
  }
  // x / s / p 的 size 等于 count，重复计数按整项算
  let expected_mixed = "offset  size  code  count\n0       3     x     3\n3       4     H     2\n7       4     s     4\n11      2     p     2\ntotal: 13 bytes"
  match cmd_layout(argv3("layout", "format", "<3x2H4s2p")) {
    Ok(s) => assert_eq(s, expected_mixed)
    Err(_) => abort("layout mixed should succeed")
  }
  // 窄浮点与 8 字节整数
  let expected_floats = "offset  size  code  count\n0       4     e     2\n4       12    f     3\n16      8     q     1\ntotal: 24 bytes"
  match cmd_layout(argv3("layout", "format", "<2e3fq")) {
    Ok(s) => assert_eq(s, expected_floats)
    Err(_) => abort("layout floats should succeed")
  }
  // 列宽随内容变宽（offset / size 超过表头长度）
  let expected_wide = "offset  size   code  count\n0       65536  x     65536\n65536   2      H     1\ntotal: 65538 bytes"
  match cmd_layout(argv3("layout", "format", "<65536xH")) {
    Ok(s) => assert_eq(s, expected_wide)
    Err(_) => abort("layout wide should succeed")
  }
  // 空项表（只有前缀）：只有表头与 total 行
  match cmd_layout(argv3("layout", "format", "<")) {
    Ok(s) => assert_eq(s, "offset  size  code  count\ntotal: 0 bytes")
    Err(_) => abort("layout < should succeed")
  }
  // 错误：缺 --format、格式串不合法
  match cmd_layout(parse_args(["struct", "layout"])) {
    Err(Usage(_)) => ()
    _ => abort("missing --format must be a usage error")
  }
  match cmd_layout(argv3("layout", "format", "@IHH")) {
    Err(Data(_)) => ()
    _ => abort("native order must be a data error")
  }
  match cmd_layout(argv3("layout", "format", "<Qz")) {
    Err(Data(m)) => assert_true(m.contains("bad char 'z'"))
    _ => abort("bad format char must be a data error")
  }
}

///|
test "cli: cmd_iter prints one line per record" {
  match cmd_iter(argv5("iter", "format", "<H", "hex", "01000200")) {
    Ok(s) => assert_eq(s, "#0: UInt(1)\n#1: UInt(2)")
    Err(_) => abort("iter <H should succeed")
  }
  match
    cmd_iter(
      argv5("iter", "format", "<IHH", "hex", "01000000020003000400000005000600"),
    ) {
    Ok(s) =>
      assert_eq(s, "#0: UInt(1) UInt(2) UInt(3)\n#1: UInt(4) UInt(5) UInt(6)")
    Err(_) => abort("iter <IHH should succeed")
  }
  // 混合类型：有符号 / 布尔 / 字节
  match cmd_iter(argv5("iter", "format", "<b?2s", "hex", "ff016162")) {
    Ok(s) => assert_eq(s, "#0: Int(-1) Bool(true) Bytes(6162)")
    Err(_) => abort("iter mixed should succeed")
  }
  // 浮点记录：1.5 与 2.25 的 binary16 位模式
  match cmd_iter(argv5("iter", "format", "<e", "hex", "003e8040")) {
    Ok(s) => assert_eq(s, "#0: Float(1.5)\n#1: Float(2.25)")
    Err(_) => abort("iter floats should succeed")
  }
  // 没有值的记录（只有 x 填充）：行里只有序号
  match cmd_iter(argv5("iter", "format", "<3x", "hex", "000000")) {
    Ok(s) => assert_eq(s, "#0:")
    Err(_) => abort("iter x-only record should succeed")
  }
  match cmd_iter(argv5("iter", "format", "<3x", "hex", "000000000000")) {
    Ok(s) => assert_eq(s, "#0:\n#1:")
    Err(_) => abort("iter two x-only records should succeed")
  }
  // 错误：hex 不合法 / 长度不是 size 的倍数 / 格式不合法 / 缺选项
  match cmd_iter(argv5("iter", "format", "<H", "hex", "0")) {
    Err(Data(_)) => ()
    _ => abort("odd hex must be a data error")
  }
  match cmd_iter(argv5("iter", "format", "<H", "hex", "zz")) {
    Err(Data(_)) => ()
    _ => abort("non-hex must be a data error")
  }
  match cmd_iter(argv5("iter", "format", "<H", "hex", "0100ff")) {
    Err(Data(m)) => assert_true(m.contains("multiple of 2 bytes"))
    _ => abort("non-multiple length must be a data error")
  }
  match cmd_iter(argv5("iter", "format", "<", "hex", "00")) {
    Err(Data(m)) => assert_true(m.contains("multiple of 0 bytes"))
    _ => abort("non-empty data with size 0 must be a data error")
  }
  match cmd_iter(argv5("iter", "format", "@H", "hex", "0100")) {
    Err(Data(_)) => ()
    _ => abort("native order must be a data error")
  }
  match cmd_iter(argv3("iter", "format", "<H")) {
    Err(Usage(_)) => ()
    _ => abort("missing --hex must be a usage error")
  }
  match cmd_iter(parse_args(["struct", "iter", "--hex", "0100"])) {
    Err(Usage(_)) => ()
    _ => abort("missing --format must be a usage error")
  }
}

///|
test "cli: cmd_unpack --offset uses unpack_from" {
  // 从中间开始解包，允许尾部有多余字节
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "ff0100", "--offset", "1",
      ]),
    ) {
    Ok(s) => assert_eq(s, "UInt(1)")
    Err(_) => abort("unpack --offset 1 should succeed")
  }
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<IHH", "--hex", "ffff0100000002000300",
        "--offset", "2",
      ]),
    ) {
    Ok(s) => assert_eq(s, "UInt(1)\nUInt(2)\nUInt(3)")
    Err(_) => abort("unpack --offset 2 should succeed")
  }
  // 显式 --offset 0 走 unpack_from：尾部多余字节被忽略；
  // 不给 --offset 走 unpack：长度必须恰好相等（见上面的现有测试）
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "0100ff", "--offset", "0",
      ]),
    ) {
    Ok(s) => assert_eq(s, "UInt(1)")
    Err(_) => abort("unpack --offset 0 should allow trailing bytes")
  }
  match cmd_unpack(argv5("unpack", "format", "<H", "hex", "0100ff")) {
    Err(Data(m)) => assert_true(m.contains("unpack requires a buffer"))
    _ => abort("without --offset the buffer must match exactly")
  }
  // --offset=0x.. 十六进制写法
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "ffff0100", "--offset=0x2",
      ]),
    ) {
    Ok(s) => assert_eq(s, "UInt(1)")
    Err(_) => abort("hex --offset should succeed")
  }
  // 错误：越界（正数超尾、负数）→ 数据错误
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "0100", "--offset", "3",
      ]),
    ) {
    Err(Data(m)) => assert_true(m.contains("offset 3"))
    _ => abort("offset past the end must be a data error")
  }
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "0100", "--offset", "-1",
      ]),
    ) {
    Err(Data(m)) => assert_true(m.contains("offset -1"))
    _ => abort("negative offset must be a data error")
  }
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "0100", "--offset", "3000000000",
      ]),
    ) {
    Err(Data(m)) => assert_true(m.contains("out of range"))
    _ => abort("offset beyond Int32 must be a data error")
  }
  // 错误：非整数 offset（包括 --offset 不带值）→ 用法错误
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "0100", "--offset", "abc",
      ]),
    ) {
    Err(Usage(m)) => assert_true(m.contains("--offset"))
    _ => abort("non-integer offset must be a usage error")
  }
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "0100", "--offset",
      ]),
    ) {
    Err(Usage(m)) => assert_true(m.contains("--offset"))
    _ => abort("empty --offset must be a usage error")
  }
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "0100", "--offset", "",
      ]),
    ) {
    Err(Usage(m)) => assert_true(m.contains("--offset"))
    _ => abort("empty --offset value must be a usage error")
  }
  // 错误：offset 与坏 hex / 坏格式串叠加时仍是数据错误
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "<H", "--hex", "0", "--offset", "1",
      ]),
    ) {
    Err(Data(_)) => ()
    _ => abort("bad hex must be a data error")
  }
  match
    cmd_unpack(
      parse_args([
        "struct", "unpack", "--format", "@H", "--hex", "0100", "--offset", "1",
      ]),
    ) {
    Err(Data(_)) => ()
    _ => abort("bad format must be a data error")
  }
}

///|
test "cli: accepted_keys and unknown options for layout / iter / unpack --offset" {
  assert_eq(accepted_keys("layout"), ["format"])
  assert_eq(accepted_keys("iter"), ["format", "hex"])
  assert_eq(accepted_keys("unpack"), ["format", "hex", "offset"])
  let layout_ok = parse_args(["struct", "layout", "--format", "<IHH"])
  assert_eq(unknown_arg_error(layout_ok, "layout"), "")
  let layout_extra = parse_args([
    "struct", "layout", "--format", "<IHH", "--hex", "00",
  ])
  assert_true(unknown_arg_error(layout_extra, "layout").contains("--hex"))
  let iter_ok = parse_args(["struct", "iter", "--format", "<H", "--hex", "0100"])
  assert_eq(unknown_arg_error(iter_ok, "iter"), "")
  let iter_extra = parse_args([
    "struct", "iter", "--format", "<H", "--hex", "0100", "--offset", "1",
  ])
  assert_true(unknown_arg_error(iter_extra, "iter").contains("--offset"))
  let unpack_ok = parse_args([
    "struct", "unpack", "--format", "<H", "--hex", "0100", "--offset", "0",
  ])
  assert_eq(unknown_arg_error(unpack_ok, "unpack"), "")
  let unpack_bogus = parse_args([
    "struct", "unpack", "--format", "<H", "--hex", "0100", "--bogus", "1",
  ])
  assert_true(unknown_arg_error(unpack_bogus, "unpack").contains("--bogus"))
  let layout_pos = parse_args(["struct", "layout", "--format", "<IHH", "junk"])
  assert_true(unknown_arg_error(layout_pos, "layout").contains("junk"))
}

///|
test "cli: build_values reads tokens by format code" {
  let s = @lib.Struct::new("<?b2H4sx") catch {
    _ => abort("format should compile")
  }
  let vals = match build_values(s, ["true", "-5", "1", "65535", "hi"]) {
    Ok(v) => v
    Err(_) => abort("build_values should succeed")
  }
  assert_eq(vals.length(), 5)
  assert_eq(vals[0], @lib.Value::Bool(true))
  assert_eq(vals[1], @lib.Value::Int(-5L))
  assert_eq(vals[2], @lib.Value::UInt(1UL))
  assert_eq(vals[3], @lib.Value::UInt(65535UL))
  assert_eq(vals[4], @lib.Value::Bytes(@utf8.encode("hi")))
  // 布尔 token 非法
  match build_values(s, ["maybe", "-5", "1", "65535", "hi"]) {
    Err(Data(_)) => ()
    _ => abort("bad bool token must be a data error")
  }
  // 有符号格式收到非数字
  match build_values(s, ["true", "abc", "1", "65535", "hi"]) {
    Err(Data(_)) => ()
    _ => abort("bad int token must be a data error")
  }
}
