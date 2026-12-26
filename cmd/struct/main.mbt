///|
/// `struct` CLI —— 把库的 calcsize / pack / unpack / unpack_from / iter_unpack /
/// fields 包成命令行。
///
/// 用法见 `usage()`。退出码：0 成功 / 1 数据错误（格式串、值、hex 或偏移
/// 不合法）/ 2 用法错误。
///
/// 参数约定沿用工作区其它项目的风格：每个子命令只接受命名参数
/// （`--key value` 或 `--key=value`），未知参数、重复参数、多余的位置参数
/// 一律判用法错误 —— 命令行上写了什么，要么全部生效，要么明确报错。
///
/// 退出码本身无法在包内测试（`@sys.exit` 会结束进程），所以 `cli.mbt` 里的
/// `cmd_*` 返回 `Result[String, CliError]`，`main` 只负责打印与退出。

///|
fn usage() -> String {
  let sb = StringBuilder()
  sb.write_string(
    "struct — Python's struct module in MoonBit (compile, pack, unpack)\n",
  )
  sb.write_string("\n")
  sb.write_string("  struct calcsize --format <fmt>\n")
  sb.write_string("  struct pack     --format <fmt> [--values <v1,v2,...>]\n")
  sb.write_string(
    "  struct unpack   --format <fmt> --hex <hexbytes> [--offset <n>]\n",
  )
  sb.write_string("  struct layout   --format <fmt>\n")
  sb.write_string("  struct iter     --format <fmt> --hex <hexbytes>\n")
  sb.write_string("  struct help | --help | -h\n")
  sb.write_string("\n")
  sb.write_string(
    "  The format string must start with '<' (little-endian), '>' or '!' (big-endian),\n",
  )
  sb.write_string(
    "  as its very first character (no leading whitespace). '@' and '=' are\n",
  )
  sb.write_string(
    "  native-order modes and are rejected; an empty or whitespace-only format is\n",
  )
  sb.write_string("  allowed and has size 0.\n")
  sb.write_string("\n")
  sb.write_string("  --values tokens are read according to the format:\n")
  sb.write_string("    b h i l q   signed integer (decimal or 0x hex)\n")
  sb.write_string("    B H I L Q   unsigned integer (decimal or 0x hex)\n")
  sb.write_string("    ?           true / false / 1 / 0\n")
  sb.write_string(
    "    e f d       float literal, inf, -inf, nan, or an integer\n",
  )
  sb.write_string("    c s p       raw bytes (the UTF-8 bytes of the token)\n")
  sb.write_string("    x           takes no value\n")
  sb.write_string("\n")
  sb.write_string(
    "  unpack prints one value per line: Int(..), UInt(..), Bool(..), Float(..), Bytes(<hex>).\n",
  )
  sb.write_string(
    "  With --offset <n> (decimal or 0x hex, may be negative), unpack starts at byte n\n",
  )
  sb.write_string(
    "  of the buffer (Struct::unpack_from) and allows trailing bytes; without it the\n",
  )
  sb.write_string("  buffer must be exactly the format size.\n")
  sb.write_string(
    "  layout prints one row per format item: offset, size, code, count, then 'total: N bytes'.\n",
  )
  sb.write_string(
    "  iter splits the buffer into records and prints one line per record: '#0: value value ...'.\n",
  )
  sb.write_string("\n")
  sb.write_string(
    "  exit 0 = ok, 1 = data error (bad format / value / hex / offset out of range), 2 = usage error\n",
  )
  sb.to_string()
}

///|
fn exit_ok() -> Unit {
  @sys.exit(0)
}

///|
fn exit_data() -> Unit {
  @sys.exit(1)
}

///|
fn exit_usage() -> Unit {
  @sys.exit(2)
}

///|
fn usage_error(msg : String) -> Unit {
  println("struct: \{msg}")
  println("run 'struct help' for usage")
}

///|
fn data_error(msg : String) -> Unit {
  println("error: \{msg}")
}

///|
/// 简单参数表：`--k v` 或 `--k=v`。位置参数记下来交给 `unknown_arg_error` 报错。
pub struct Args {
  map : Map[String, String]
  positional : Array[String]
  order : Array[String]
}

///|
pub fn parse_args(argv : Array[String]) -> Args {
  let map : Map[String, String] = Map([])
  let positional : Array[String] = []
  let order : Array[String] = []
  // argv[0] 是程序自身，argv[1] 是子命令。
  let mut i = 2
  while i < argv.length() {
    let a = argv[i]
    if a.has_prefix("--") {
      let body = a.clamped_view(start=2, end=a.length()).to_owned()
      match body.find("=") {
        Some(eq) => {
          let key : String = body.clamped_view(start=0, end=eq).to_owned()
          let value : String = body
            .clamped_view(start=eq + 1, end=body.length())
            .to_owned()
          map[key] = value
          order.push(key)
        }
        None => {
          map[body] = if i + 1 < argv.length() && !argv[i + 1].has_prefix("--") {
            let v = argv[i + 1]
            i = i + 1
            v
          } else {
            ""
          }
          order.push(body)
        }
      }
    } else {
      positional.push(a)
    }
    i = i + 1
  }
  { map, positional, order, }
}

///|
/// 每个子命令**接受**的键。
pub fn accepted_keys(cmd : String) -> Array[String] {
  match cmd {
    "calcsize" => ["format"]
    "pack" => ["format", "values"]
    "unpack" => ["format", "hex", "offset"]
    "layout" => ["format"]
    "iter" => ["format", "hex"]
    _ => []
  }
}

///|
/// 未知选项 / 多余位置参数 → 一句可打印的用法错误；干净时返回空串。
pub fn unknown_arg_error(args : Args, cmd : String) -> String {
  let allowed = accepted_keys(cmd)
  let mut i = 0
  while i < args.order.length() {
    let key = args.order[i]
    if !allowed.contains(key) {
      return "unknown option '--\{key}' for \{cmd}; run 'struct help' for the accepted options"
    }
    i = i + 1
  }
  if args.positional.length() > 0 {
    let tok = args.positional[0]
    return "unexpected positional argument '\{tok}'; every argument to \{cmd} must be a named --option"
  }
  ""
}

///|
/// 重复的 `--key` → 用法错误（只报 argv 顺序里的第一个）。
pub fn duplicate_arg_error(args : Args) -> String {
  let counts : Map[String, Int32] = Map([])
  let mut i = 0
  while i < args.order.length() {
    let key = args.order[i]
    let n = match counts.get(key) {
      None => 1
      Some(v) => v + 1
    }
    if n == 2 {
      return "--\{key} was given 2 times on the command line; specify it once"
    }
    counts[key] = n
    i = i + 1
  }
  ""
}

///|
/// 字符串参数：空值等于没给。
pub fn Args::str(self : Args, key : String) -> String? {
  match self.map.get(key) {
    None => None
    Some(v) => if v.is_empty() { None } else { Some(v) }
  }
}

///|
/// 命令位的归一：`--help` / `-h` / `help` → `"help"`。
pub fn normalize_command(cmd : String) -> String {
  match cmd {
    "--help" | "-h" | "help" => "help"
    _ => cmd
  }
}

///|
/// `@env.args()` 前面有几个元素不属于本程序（js 后端前面多一个 `node`）。
#cfg(not(target="js"))
let argv_prefix : Int32 = 1

///|
#cfg(target="js")
let argv_prefix : Int32 = 2

///|
fn main {
  let all = @env.args()
  let argv : Array[String] = Array(capacity=all.length())
  for i = argv_prefix - 1; i < all.length(); i = i + 1 {
    argv.push(all[i])
  }
  if argv.length() < 2 {
    println(usage())
    exit_usage()
    return
  }
  let raw_cmd = argv[1]
  let cmd = normalize_command(raw_cmd)
  let args = parse_args(argv)
  let dup = duplicate_arg_error(args)
  if !dup.is_empty() {
    usage_error(dup)
    exit_usage()
    return
  }
  let outcome : Result[String, CliError] = match cmd {
    "calcsize" => cmd_calcsize(args)
    "pack" => cmd_pack(args)
    "unpack" => cmd_unpack(args)
    "layout" => cmd_layout(args)
    "iter" => cmd_iter(args)
    "help" => Ok(usage())
    _ => {
      usage_error("unknown command '\{raw_cmd}'")
      println(usage())
      exit_usage()
      return
    }
  }
  let unknown = unknown_arg_error(args, cmd)
  if !unknown.is_empty() {
    usage_error(unknown)
    exit_usage()
    return
  }
  match outcome {
    Ok(out) => {
      println(out)
      exit_ok()
    }
    Err(Usage(msg)) => {
      usage_error(msg)
      exit_usage()
    }
    Err(Data(msg)) => {
      data_error(msg)
      exit_data()
    }
  }
}
