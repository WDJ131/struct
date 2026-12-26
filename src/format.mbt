///|
/// 格式串编译器：把 Python `struct` 的格式串编译成一张定长表。
///
/// 支持的语法（Python 3 文档的「标准尺寸、显式字节序」子集）：
///
/// ```
/// <fmt> ::= order item*
///         | ws+
/// order ::= '<' | '>' | '!'          （'<' 小端；'>' '!' 大端；必须是 fmt 的第 0 个字符）
/// item  ::= ws* count? code
/// count ::= [0-9]+                    （十进制；缺省 1）
/// code  ::= x c b B ? h H i I l L q Q e f d s p
/// ```
///
/// 字节序前缀只认 `fmt[0]`（与 CPython 一致）：前缀前有空白是错误，不跳过。
/// 与 Python 的差异（`docs/DIVERGENCES.md` 有完整列表）：
/// - `@`、`=`（显式 native 字节序 / 对齐）**不支持** → `UnsupportedOrder(那个字符)`；
/// - 其它非前缀首字符 —— 包括前缀前的空白（`" <2H"`）以及无前缀的格式字符 /
///   数字（`"I"`、`"2H"`）—— → `BadChar(0, 那个字符)`（对应 CPython 的
///   "bad char in struct format"；位置 0 是本库定义的）；
/// - `n`、`N`、`P` 只在 native 模式存在，在标准模式下与 Python 一样是坏字符；
/// - 空格式串（或只有空白）合法：大小 0，无字节序要求。
///
/// 标准尺寸（与 Python 的 `<` `>` `!` 模式同一张表）：
/// `x c b B ?` = 1，`h H e` = 2，`i I l L f` = 4，`q Q d` = 8；
/// `s`、`p` 的计数是**字节长度**而不是重复次数，`x` 的计数是填充字节数，
/// 其余格式字符的计数是重复次数。

///|
/// 一个编译后的格式项。
priv struct Item {
  code : Char
  /// 重复次数（`s` / `p` 是长度，`x` 是填充字节数）
  count : Int32
  /// 在记录内的字节偏移
  offset : Int32
  /// 这一项占的总字节数（= count × 单元宽度；`s` / `p` / `x` 为 count）
  size : Int32
}

///|
/// 已编译的 struct 格式 —— 对应 Python 的 `struct.Struct`。
///
/// 编译时把所有检查做完（字节序、格式字符、计数、总长度），
/// 之后每次 `pack` / `unpack` 只按这张表走，不再解析格式串。
pub struct Struct {
  priv fmt : String
  priv big_endian : Bool
  priv items : Array[Item]
  priv size : Int32
}

///|
/// 格式字符的固定宽度；`s` / `p` / `x` 按计数算，返回 0。
fn fixed_item_size(code : Char) -> Int32 {
  match code {
    'c' | 'b' | 'B' | '?' => 1
    'h' | 'H' | 'e' => 2
    'i' | 'I' | 'l' | 'L' | 'f' => 4
    'q' | 'Q' | 'd' => 8
    _ => 0
  }
}

///|
/// 编译格式串，返回 (是否大端, 项表, 总字节数)。
fn compile_format(fmt : String) -> (Bool, Array[Item], Int32) raise StructError {
  let cs = fmt.to_array()
  let n = cs.length()
  let mut pos = 0
  while pos < n && cs[pos].is_ascii_whitespace() {
    pos = pos + 1
  }
  if pos >= n {
    // 空格式串（或只有空白）：大小 0，无字节序要求（与 CPython 一致）
    return (false, [], 0)
  }
  // 字节序前缀必须正好是第 0 个字符，前面不能有空白（与 CPython 一致：
  // struct.calcsize(" <2H") 报 "bad char in struct format" → BadChar(0, ' ')）。
  let first = cs[0]
  if first == '@' || first == '=' {
    raise UnsupportedOrder(first)
  }
  if first != '<' && first != '>' && first != '!' {
    raise BadChar(0, first)
  }
  let big = first != '<'
  pos = 1
  let items : Array[Item] = []
  let mut total = 0L
  let mut go = true
  while go {
    while pos < n && cs[pos].is_ascii_whitespace() {
      pos = pos + 1
    }
    if pos >= n {
      go = false
    } else {
      let count_pos = pos
      let mut count64 = 0L
      let mut has_count = false
      while pos < n && cs[pos] >= '0' && cs[pos] <= '9' {
        has_count = true
        count64 = count64 * 10L + (cs[pos].to_int() - '0'.to_int()).to_int64()
        if count64 > 2147483647L {
          raise CountTooLarge(count_pos)
        }
        pos = pos + 1
      }
      if pos >= n {
        raise CountWithoutFormat(count_pos)
      }
      let code_pos = pos
      let code = cs[pos]
      pos = pos + 1
      let count_eff = if has_count { count64 } else { 1L }
      let count = count_eff.to_int()
      // 单项大小与总和都在 Int64 里算：Int 的乘法会先溢出成负数再绕回
      let size64 : Int64 = match code {
        'x' | 's' | 'p' => count_eff
        'c'
        | 'b'
        | 'B'
        | '?'
        | 'h'
        | 'H'
        | 'i'
        | 'I'
        | 'l'
        | 'L'
        | 'q'
        | 'Q'
        | 'e'
        | 'f'
        | 'd' => count_eff * fixed_item_size(code).to_int64()
        _ => raise BadChar(code_pos, code)
      }
      total = total + size64
      if size64 > 2147483647L || total > 2147483647L {
        raise SizeOverflow(code_pos)
      }
      let size = size64.to_int()
      let offset = total.to_int() - size
      items.push({ code, count, offset, size, })
    }
  }
  (big, items, total.to_int())
}

///|
/// 一次 `unpack` 会得到多少个值：`x` 不算值，`s` / `p` 各算 1 个
/// （哪怕计数大于 1），其余格式字符每个重复算 1 个值。
fn count_values(items : Array[Item]) -> Int32 {
  let mut t = 0
  for _, it in items {
    if it.code == 's' || it.code == 'p' {
      t = t + 1
    } else if it.code != 'x' {
      t = t + it.count
    }
  }
  t
}

///|
/// 编译一个格式串 —— 对应 Python 的 `struct.Struct(fmt)`。
///
/// ```
/// let s = Struct::new("<IHH")      // 小端：u32 + 两个 u16
/// let bytes = s.pack([UInt(1), UInt(2), UInt(3)])
/// ```
pub fn Struct::new(fmt : String) -> Struct raise StructError {
  let (big, items, size) = compile_format(fmt)
  { fmt, big_endian: big, items, size, }
}

///|
/// 结构大小（字节）—— Python `Struct.size`。
pub fn Struct::size(self : Struct) -> Int32 {
  self.size
}

///|
/// 原始格式串 —— Python `Struct.format`（原样返回，不做归一化）。
pub fn Struct::format(self : Struct) -> String {
  self.fmt
}

///|
/// 字节序：`true` = 大端（`>` / `!`），`false` = 小端（`<`）。
pub fn Struct::is_big_endian(self : Struct) -> Bool {
  self.big_endian
}

///|
/// 一次 `unpack` 会得到多少个值。
pub fn Struct::value_count(self : Struct) -> Int32 {
  count_values(self.items)
}

///|
/// 对应 Python 的 `struct.calcsize(fmt)`。
pub fn calcsize(fmt : String) -> Int32 raise StructError {
  let (_, _, size) = compile_format(fmt)
  size
}

///|
/// `Struct::fields` 的返回元素：一个格式项（`x` 也在内）的
/// (格式字符, 计数, 在记录里的字节偏移, 该项占的总字节数)。
pub(all) struct FieldInfo {
  code : Char
  count : Int32
  offset : Int32
  /// 该项占的总字节数 = count × 单元宽度（`s` / `p` / `x` 的计数就是字节数，
  /// 所以 size == count）。
  size : Int32
}

///|
/// 编好的格式项表 —— 给命令行 / 调试工具按格式逐个消费实参用。
pub fn Struct::fields(self : Struct) -> Array[FieldInfo] {
  let out : Array[FieldInfo] = []
  for _, it in self.items {
    out.push({
      code: it.code,
      count: it.count,
      offset: it.offset,
      size: it.size,
    })
  }
  out
}
