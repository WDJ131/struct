///|
/// CLI 子命令的纯逻辑：输入 `Args`，返回要打印的文本或错误类别。
/// 不调用 `@sys.exit`、不打印 —— 这样退出码的判定可以在包内测试。

///|
pub enum CliError {
  /// 用法错误（退出码 2）
  Usage(String)
  /// 数据错误（退出码 1）
  Data(String)
}

///|
/// 十六进制数字 → 0..15。
fn cli_hex_nibble(c : Char) -> Int32? {
  if c >= '0' && c <= '9' {
    Some(c.to_int() - '0'.to_int())
  } else if c >= 'a' && c <= 'f' {
    Some(c.to_int() - 'a'.to_int() + 10)
  } else if c >= 'A' && c <= 'F' {
    Some(c.to_int() - 'A'.to_int() + 10)
  } else {
    None
  }
}

///|
/// 十六进制串 → `Bytes`；奇数位或含非十六进制字符时返回 `None`。
pub fn bytes_of_hex(s : String) -> Bytes? {
  let cs = s.to_array()
  if cs.length() % 2 != 0 {
    return None
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i < cs.length() {
    match (cli_hex_nibble(cs[i]), cli_hex_nibble(cs[i + 1])) {
      (Some(hi), Some(lo)) => {
        out.push((hi * 16 + lo).to_byte())
        i = i + 2
      }
      _ => return None
    }
  }
  Some(Bytes::from_array(out))
}

///|
/// `Bytes` → 小写十六进制串。
pub fn hex_of(b : Bytes) -> String {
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
/// 把 token 解析成 Int64：十进制或 `0x` 十六进制，允许前导 `+` / `-`。
pub fn parse_int64_tok(s : String) -> Int64? {
  if s.length() == 0 {
    return None
  }
  let mut neg = false
  let mut body = s
  if s.has_prefix("-") {
    neg = true
    body = s[1:].to_owned()
  } else if s.has_prefix("+") {
    body = s[1:].to_owned()
  }
  if body.length() == 0 {
    return None
  }
  let v : Int64 = if body.has_prefix("0x") || body.has_prefix("0X") {
    let hex = body[2:].to_owned()
    if hex.length() == 0 {
      return None
    }
    @strconv.parse_int64(hex, radix=16) catch {
      _ => return None
    }
  } else {
    @strconv.parse_int64(body) catch {
      _ => return None
    }
  }
  Some(if neg { -v } else { v })
}

///|
/// 把 token 解析成 UInt64：十进制或 `0x` 十六进制，允许前导 `+`。
pub fn parse_uint64_tok(s : String) -> UInt64? {
  if s.length() == 0 {
    return None
  }
  let mut body = s
  if s.has_prefix("+") {
    body = s[1:].to_owned()
  }
  if body.length() == 0 || body.has_prefix("-") {
    return None
  }
  if body.has_prefix("0x") || body.has_prefix("0X") {
    let hex = body[2:].to_owned()
    if hex.length() == 0 {
      return None
    }
    Some(@strconv.parse_uint64(hex, radix=16) catch { _ => return None })
  } else {
    Some(@strconv.parse_uint64(body) catch { _ => return None })
  }
}

///|
/// 把 token 解析成 Double：普通浮点字面量，或 `inf` / `-inf` / `nan`。
pub fn parse_float_tok(s : String) -> Double? {
  let l = s.to_lower()
  if l == "inf" || l == "+inf" || l == "infinity" {
    return Some(@double.infinity)
  }
  if l == "-inf" || l == "-infinity" {
    return Some(@double.neg_infinity)
  }
  if l == "nan" || l == "+nan" || l == "-nan" {
    return Some(@double.not_a_number)
  }
  let v = @strconv.parse_double(s) catch { _ => return None }
  Some(v)
}

///|
/// 按编好的格式逐个消费 `--values` 的 token，拼出 `Array[Value]`。
///
/// token 的解释由格式字符决定（`b h i l q` → 有符号整数，`B H I L Q` →
/// 无符号整数，`?` → true/false/1/0，`e f d` → 浮点，`c s p` → 原始字节，`x` 不消费）。
pub fn build_values(
  s : @lib.Struct,
  toks : Array[String],
) -> Result[Array[@lib.Value], CliError] {
  let vals : Array[@lib.Value] = []
  let mut ti = 0
  for _, f in s.fields() {
    let code = f.code
    if code == 'x' {
      ()
    } else if code == 'c' || code == 's' || code == 'p' {
      if ti >= toks.length() {
        return Err(Data("not enough --values tokens for the format"))
      }
      vals.push(@lib.Value::Bytes(@utf8.encode(toks[ti])))
      ti = ti + 1
    } else if code == '?' {
      let mut k = 0
      while k < f.count {
        if ti >= toks.length() {
          return Err(Data("not enough --values tokens for the format"))
        }
        let tok = toks[ti]
        let l = tok.to_lower()
        if l == "true" || l == "1" {
          vals.push(@lib.Value::Bool(true))
        } else if l == "false" || l == "0" {
          vals.push(@lib.Value::Bool(false))
        } else {
          return Err(
            Data("cannot read '\{tok}' as a bool for '?' (use true/false/1/0)"),
          )
        }
        ti = ti + 1
        k = k + 1
      }
    } else if code == 'b' ||
      code == 'h' ||
      code == 'i' ||
      code == 'l' ||
      code == 'q' {
      let mut k = 0
      while k < f.count {
        if ti >= toks.length() {
          return Err(Data("not enough --values tokens for the format"))
        }
        let tok = toks[ti]
        match parse_int64_tok(tok) {
          Some(v) => vals.push(@lib.Value::Int(v))
          None =>
            return Err(
              Data("cannot read '\{tok}' as a signed integer for '\{code}'"),
            )
        }
        ti = ti + 1
        k = k + 1
      }
    } else if code == 'B' ||
      code == 'H' ||
      code == 'I' ||
      code == 'L' ||
      code == 'Q' {
      let mut k = 0
      while k < f.count {
        if ti >= toks.length() {
          return Err(Data("not enough --values tokens for the format"))
        }
        let tok = toks[ti]
        match parse_uint64_tok(tok) {
          Some(v) => vals.push(@lib.Value::UInt(v))
          None =>
            return Err(
              Data("cannot read '\{tok}' as an unsigned integer for '\{code}'"),
            )
        }
        ti = ti + 1
        k = k + 1
      }
    } else if code == 'e' || code == 'f' || code == 'd' {
      let mut k = 0
      while k < f.count {
        if ti >= toks.length() {
          return Err(Data("not enough --values tokens for the format"))
        }
        let tok = toks[ti]
        match parse_float_tok(tok) {
          Some(v) => vals.push(@lib.Value::Float(v))
          None =>
            return Err(Data("cannot read '\{tok}' as a float for '\{code}'"))
        }
        ti = ti + 1
        k = k + 1
      }
    } else {
      return Err(Data("unexpected format code '\{code}'"))
    }
  }
  if ti < toks.length() {
    return Err(
      Data(
        "too many --values tokens: \{toks.length()} given, \{ti} consumed by the format",
      ),
    )
  }
  Ok(vals)
}

///|
/// 把 unpack 出来的一个值渲染成一行文本。
pub fn describe_value(v : @lib.Value) -> String {
  match v {
    Int(x) => "Int(\{x})"
    UInt(u) => "UInt(\{u})"
    Bool(b) => "Bool(\{b})"
    Float(d) => "Float(\{d})"
    Bytes(b) => "Bytes(\{hex_of(b)})"
  }
}

///|
/// `--values a,b,c` → token 数组（逗号分隔，原样保留空 token）。
fn split_values(v : String) -> Array[String] {
  let out : Array[String] = []
  for tok in v.split(",") {
    out.push(tok.to_owned())
  }
  out
}

///|
/// `calcsize` 子命令。
pub fn cmd_calcsize(args : Args) -> Result[String, CliError] {
  let fmt = match args.str("format") {
    Some(f) => f
    None => return Err(Usage("calcsize needs --format <fmt>"))
  }
  let size = @lib.calcsize(fmt) catch {
    e => return Err(Data(@lib.error_message(e)))
  }
  Ok(size.to_string())
}

///|
/// `pack` 子命令：打印小写十六进制串。
pub fn cmd_pack(args : Args) -> Result[String, CliError] {
  let fmt = match args.str("format") {
    Some(f) => f
    None => return Err(Usage("pack needs --format <fmt>"))
  }
  let s = @lib.Struct::new(fmt) catch {
    e => return Err(Data(@lib.error_message(e)))
  }
  let toks : Array[String] = match args.str("values") {
    Some(v) => split_values(v)
    None => []
  }
  let vals = match build_values(s, toks) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let bytes = s.pack(vals) catch {
    e => return Err(Data(@lib.error_message(e)))
  }
  Ok(hex_of(bytes))
}

///|
/// `unpack` 子命令：每个值一行（`Int(..)` / `UInt(..)` / `Bool(..)` /
/// `Float(..)` / `Bytes(<hex>)`）。
pub fn cmd_unpack(args : Args) -> Result[String, CliError] {
  let fmt = match args.str("format") {
    Some(f) => f
    None => return Err(Usage("unpack needs --format <fmt>"))
  }
  let raw = match args.str("hex") {
    Some(h) => h
    None => return Err(Usage("unpack needs --hex <hexbytes>"))
  }
  let data = match bytes_of_hex(raw) {
    Some(b) => b
    None =>
      return Err(Data("--hex must be an even number of hex digits (0-9a-fA-F)"))
  }
  let s = @lib.Struct::new(fmt) catch {
    e => return Err(Data(@lib.error_message(e)))
  }
  let vals = s.unpack(data) catch {
    e => return Err(Data(@lib.error_message(e)))
  }
  let sb = StringBuilder()
  for i, v in vals {
    if i > 0 {
      sb.write_char('\n')
    }
    sb.write_string(describe_value(v))
  }
  Ok(sb.to_string())
}
