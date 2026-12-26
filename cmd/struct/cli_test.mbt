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
