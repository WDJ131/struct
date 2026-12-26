///|
/// struct 的一个字段值：`pack` 的实参类型，也是 `unpack` 的元素类型。
///
/// 与格式字符的对应（`unpack` 的产物）：
/// - 有符号整数 `b h i l q` → `Int(Int64)`
/// - 无符号整数 `B H I L Q` → `UInt(UInt64)`
/// - `?` → `Bool`
/// - `e f d` → `Float(Double)`
/// - `c s p` → `Bytes`
///
/// `pack` 的实参放宽一点（与 Python 的鸭子类型对齐）：
/// - 整数格式收 `Int` / `UInt`，也收 `Bool`（true = 1）；
/// - 浮点格式收 `Float` / `Int` / `UInt` / `Bool`（转成 `Double`）；
/// - `?` 收 `Bool` / `Int` / `UInt` / `Float`（非零为 true）；
/// - `c` / `s` / `p` 只收 `Bytes`。
#derive(Eq, Debug)
pub(all) enum Value {
  Int(Int64)
  UInt(UInt64)
  Bool(Bool)
  Float(Double)
  Bytes(Bytes)
}

///|
/// `Bytes` → 小写十六进制串（`Show` 里 `Bytes(616263)` 用）。
fn value_hex(b : Bytes) -> String {
  let sb = StringBuilder()
  for i = 0; i < b.length(); i = i + 1 {
    sb.write_string(b[i].to_hex())
  }
  sb.to_string()
}

///|
/// 文本形式与 CLI `unpack` 每行的输出一致：
/// `Int(5)`、`UInt(7)`、`Bool(true)`、`Float(1.5)`、`Bytes(616263)`。
/// `Bytes` 以小写十六进制显示；空 `Bytes` 显示为 `Bytes()`。
pub impl Show for Value with fn to_string(self) -> String {
  match self {
    Int(x) => "Int(\{x})"
    UInt(u) => "UInt(\{u})"
    Bool(b) => "Bool(\{b})"
    Float(d) => "Float(\{d})"
    Bytes(b) => "Bytes(\{value_hex(b)})"
  }
}

///|
/// 把 `Show::to_string` 提升为 `Value` 的普通方法，允许直接写 `v.to_string()`
///（字符串插值 `\{v}` 与 `inspect(v)` 走 `Show`，不需要这一行）。
pub extend Value with Show::{to_string}

///|
/// 这是不是一个有符号整数格式字符。
fn is_signed_code(code : Char) -> Bool {
  code == 'b' || code == 'h' || code == 'i' || code == 'l' || code == 'q'
}

///|
/// 这是不是一个（有符号或无符号）整数格式字符。
fn is_int_code(code : Char) -> Bool {
  is_signed_code(code) ||
  code == 'B' ||
  code == 'H' ||
  code == 'I' ||
  code == 'L' ||
  code == 'Q'
}

///|
/// 整数格式字符的字节宽度；不是整数格式字符时返回 0。
fn int_code_size(code : Char) -> Int32 {
  match code {
    'b' | 'B' => 1
    'h' | 'H' => 2
    'i' | 'I' | 'l' | 'L' => 4
    'q' | 'Q' => 8
    _ => 0
  }
}
