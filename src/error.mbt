///|
/// struct 的显式错误类型（对应 Python 的 `struct.error` / `OverflowError`）。
///
/// 设计原则：**不猜**。格式串里不认识的字符、不支持的 native 前缀（`@` / `=`）、
/// 越界的整数值、装不下的浮点数、长度不对的缓冲区，各自有独立的变体，
/// 而不是退回到一个「差不多」的字节串。
#derive(Eq, Debug)
pub(all) suberror StructError {
  /// 不认识的格式字符，或第 0 个字符不是合法的字节序前缀（格式串下标, 字符）。
  BadChar(Int32, Char)
  /// 不支持的字节序模式：本实现只接受显式的 `<`（小端）、`>`、`!`（大端）。
  /// Python 的显式 native 前缀 `@`、`=` 依赖宿主平台，无法在
  /// wasm / wasm-gc / js 三个后端给出相同结果 → 报错，载荷是那个前缀字符。
  UnsupportedOrder(Char)
  /// 重复计数后面没有跟格式字符（计数起点的下标）。
  CountWithoutFormat(Int32)
  /// 重复计数超出 Int 范围（计数起点的下标）。
  CountTooLarge(Int32)
  /// 累计结构大小超出 Int 范围（出问题的那个格式字符的下标）。
  SizeOverflow(Int32)
  /// `pack`：实参个数不对（期望, 实际）。
  ExpectedItems(Int32, Int32)
  /// `pack`：第 idx 个实参的类型与格式字符不匹配（格式字符, idx）。
  WrongType(Char, Int32)
  /// `pack`：第 idx 个整数值超出该格式字符的范围（格式字符, idx）。
  ValueOutOfRange(Char, Int32)
  /// `pack`：浮点值对 `e` / `f` 来说太大，舍入后成了无穷
  /// （对应 Python 的 OverflowError）。（格式字符）
  FloatOverflow(Char)
  /// `pack`：`c` 需要恰好 1 字节的 `Bytes`（实际长度）。
  BadBytesLength(Int32)
  /// `unpack`：缓冲区长度必须恰好等于结构大小（需要, 实际）。
  BufferSizeMismatch(Int32, Int32)
  /// `unpack_from` / `pack_into`：偏移为负或偏移 + 大小超出缓冲区
  /// （偏移, 需要, 实际长度）。
  OffsetOutOfRange(Int32, Int32, Int32)
  /// `iter_unpack`：缓冲区长度不是结构大小的整数倍（size, 实际长度）。
  NotMultiple(Int32, Int32)
}

///|
/// 把错误渲染成一句人类可读的话（CLI 与测试用）。
pub fn error_message(err : StructError) -> String {
  match err {
    BadChar(pos, ch) => "bad char '\{ch}' in struct format at offset \{pos}"
    UnsupportedOrder(ch) =>
      "format strings must start with '<' (little-endian), '>' or '!' (big-endian); '@' and '=' are native-order modes that depend on the host platform and are not supported (found '\{ch}')"
    CountWithoutFormat(pos) =>
      "repeat count given at offset \{pos} without a format specifier"
    CountTooLarge(pos) =>
      "repeat count at offset \{pos} does not fit in a 32-bit Int"
    SizeOverflow(pos) => "struct size overflows a 32-bit Int at offset \{pos}"
    ExpectedItems(expected, got) =>
      "pack expected \{expected} items for packing (got \{got})"
    WrongType(ch, idx) =>
      "argument \{idx} has the wrong type for format '\{ch}'"
    ValueOutOfRange(ch, idx) =>
      "argument \{idx} is out of range for format '\{ch}'"
    FloatOverflow(ch) => "float too large to pack with \{ch} format"
    BadBytesLength(len) =>
      "char format requires a Bytes object of length 1 (got length \{len})"
    BufferSizeMismatch(expected, got) =>
      "unpack requires a buffer of \{expected} bytes (got \{got})"
    OffsetOutOfRange(offset, need, len) =>
      "offset \{offset} + \{need} bytes exceeds the buffer (length \{len})"
    NotMultiple(size, len) =>
      "iterative unpacking requires a buffer whose length is a multiple of \{size} bytes (got \{len})"
  }
}
