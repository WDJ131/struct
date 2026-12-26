# API — struct

包名 `WDJ131/struct/src`。全部接口如下（与 `src/pkg.generated.mbti` 一致）。

## 类型

### `Value`

```moonbit
#derive(Eq, Debug)
pub(all) enum Value {
  Int(Int64)      // 有符号整数格式 b h i l q
  UInt(UInt64)    // 无符号整数格式 B H I L Q
  Bool(Bool)      // ?
  Float(Double)   // e f d
  Bytes(Bytes)    // c s p
}

pub impl Show for Value                     // Int(5) / UInt(7) / Bool(true) / Float(1.5) / Bytes(616263)
pub fn Value::to_string(Self) -> String     // Show::to_string 提升为方法（pub extend）
```

`Value` 实现了 `Show`：`v.to_string()`、字符串插值 `"\{v}"` 与 `inspect(v)`
输出与 CLI `unpack` 每行一致的文本 —— `Int(5)`、`UInt(7)`、`Bool(true)`、
`Float(1.5)`、`Bytes(616263)`（`Bytes` 用小写十六进制，空 `Bytes` 为 `Bytes()`）。
负数照常带符号（`Int(-5)`），`UInt` 输出十进制完整 `UInt64` 值。

`pack` 的实参放宽（与 Python 的鸭子类型对齐）：

| 格式字符 | 接受的 `Value` | 说明 |
|---|---|---|
| `b h i l q` | `Int`、`UInt`、`Bool` | 按位宽做范围检查；`Bool` 当 1/0 |
| `B H I L Q` | `Int`（≥ 0）、`UInt`、`Bool` | 按位宽做范围检查 |
| `?` | `Bool`、`Int`、`UInt`、`Float` | 非零为 `true`（写 1） |
| `e f d` | `Float`、`Int`、`UInt`、`Bool` | 转成 `Double` 再舍入 |
| `c` | `Bytes`（长度必须恰好 1） | 否则 `BadBytesLength` |
| `s` | `Bytes`（任意长度） | 不够补零，超了截断（同 Python） |
| `p` | `Bytes`（任意长度） | 首字节写长度 `min(len, 255, count-1)`；内容写 `min(len, count-1)` 字节，其余补零 |

`unpack` 的产物固定是上表第一列：有符号 → `Int`，无符号 → `UInt`，`?` → `Bool`，
`e f d` → `Float`，`c s p` → `Bytes`。`x` 不产生值。

### `Struct`

```moonbit
pub struct Struct { /* private */ }

pub fn Struct::new(fmt : String) -> Struct raise StructError
pub fn Struct::size(self : Struct) -> Int           // Python Struct.size
pub fn Struct::format(self : Struct) -> String      // Python Struct.format（原样返回）
pub fn Struct::is_big_endian(self : Struct) -> Bool // '>' / '!' → true
pub fn Struct::value_count(self : Struct) -> Int    // 一次 unpack 得到几个值
pub fn Struct::fields(self : Struct) -> Array[FieldInfo]  // 项表内省

pub fn Struct::pack(self : Struct, values : Array[Value]) -> Bytes raise StructError
pub fn Struct::pack_into(self : Struct, buf : Array[Byte], offset : Int, values : Array[Value]) -> Unit raise StructError
pub fn Struct::unpack(self : Struct, data : Bytes) -> Array[Value] raise StructError
pub fn Struct::unpack_from(self : Struct, data : Bytes, offset? : Int = 0) -> Array[Value] raise StructError
pub fn Struct::iter_unpack(self : Struct, data : Bytes) -> Array[Array[Value]] raise StructError
```

`Struct::new` 把格式串一次编译成项表（`Item{code, count, offset, size}`），之后每次
`pack` / `unpack` 只按表走。字段全私有：**只有编译成功的 `Struct` 存在**。

### `FieldInfo`

```moonbit
pub(all) struct FieldInfo {
  code : Char     // 格式字符（x 也在内）
  count : Int     // 重复次数（s / p 是长度，x 是填充字节数）
  offset : Int    // 在记录里的字节偏移
  size : Int      // 该项占的总字节数 = count × 单元宽度
}
```

`size` 是**整项**占的字节数（不是单元宽度）：`b B c ?` / `h H e` /
`i I l L f` / `q Q d` 的 `size = count × 1 / 2 / 4 / 8`；`s` / `p` / `x`
的计数本身就是字节数，所以 `size == count`。相邻两项满足
`offset[i+1] == offset[i] + size[i]`，所有 `size` 之和等于 `Struct::size()`。

## 模块级函数（对应 Python 的模块级 API）

```moonbit
pub fn calcsize(fmt : String) -> Int raise StructError
pub fn pack(fmt : String, values : Array[Value]) -> Bytes raise StructError
pub fn pack_into(fmt : String, buf : Array[Byte], offset : Int, values : Array[Value]) -> Unit raise StructError
pub fn unpack(fmt : String, data : Bytes) -> Array[Value] raise StructError
pub fn unpack_from(fmt : String, data : Bytes, offset? : Int = 0) -> Array[Value] raise StructError
pub fn iter_unpack(fmt : String, data : Bytes) -> Array[Array[Value]] raise StructError
pub fn error_message(err : StructError) -> String
```

| Python | MoonBit |
|---|---|
| `struct.calcsize(fmt)` | `calcsize(fmt)` |
| `struct.pack(fmt, v1, ...)` | `pack(fmt, [v1, ...])` |
| `struct.pack_into(fmt, buf, off, v1, ...)` | `pack_into(fmt, buf, off, [v1, ...])`（`buf` 是 `Array[Byte]`） |
| `struct.unpack(fmt, buf)` | `unpack(fmt, data)` |
| `struct.unpack_from(fmt, buf, offset=0)` | `unpack_from(fmt, data, offset=n)` |
| `struct.iter_unpack(fmt, buf)` | `iter_unpack(fmt, data)`（一次性返回 `Array`，不是迭代器） |
| `struct.Struct(fmt)` | `Struct::new(fmt)` |
| `struct.error` / `OverflowError` | `StructError` 的各个变体 |

## 格式串语法

```
<fmt>  ::= order item*                    （或空串 / 纯空白：大小 0）
order  ::= '<' | '>' | '!'                （必须是 fmt 的第 0 个字符；'<' 小端，'>' '!' 大端）
item   ::= ws* count? code
count  ::= [0-9]+                         （十进制，缺省 1；不能与 code 之间夹空白）
ws     ::= ' ' | '\t' | '\n' | '\r' | '\v' | '\f'
```

字节序前缀只认 `fmt[0]`（与 CPython 一致）：前缀前不能有空白。

- `@`、`=` → `UnsupportedOrder(那个字符)`（native 模式不支持）；
- 其它非前缀首字符 —— 前缀前的空白（`" <2H"`、`" <"`、`" 2H"`）以及无前缀的
  格式字符 / 数字（`"I"`、`"2H"`）—— → `BadChar(0, 那个字符)`，对应 CPython 的
  `bad char in struct format`（位置 0 是本库定义的）；
- 空串或纯空白合法：大小 0、无项（`calcsize("   ") == 0`）。

| code | 字节数（标准模式） | 计数含义 | 打包实参 | 解包结果 |
|---|---|---|---|---|
| `x` | count | 填充字节个数 | （不消费） | （不产生值） |
| `c` | count | 重复个数 | `Bytes` 长度 1，共 count 个 | count 个 1 字节 `Bytes` |
| `b` | 1 | 重复个数 | `Int` -128..127 | `Int` |
| `B` | 1 | 重复个数 | 0..255 | `UInt` |
| `?` | 1 | 重复个数 | 任意 `Value`（非零为真） | `Bool` |
| `h` | 2 | 重复个数 | `Int` -32768..32767 | `Int` |
| `H` | 2 | 重复个数 | 0..65535 | `UInt` |
| `i` | 4 | 重复个数 | `Int` -2^31..2^31-1 | `Int` |
| `I` | 4 | 重复个数 | 0..2^32-1 | `UInt` |
| `l` | 4 | 重复个数 | 同 `i`（标准模式下 `l` = 4 字节） | `Int` |
| `L` | 4 | 重复个数 | 同 `I` | `UInt` |
| `q` | 8 | 重复个数 | `Int`（Int64 全域） | `Int` |
| `Q` | 8 | 重复个数 | `UInt`（UInt64 全域） | `UInt` |
| `e` | 2 | 重复个数 | binary16，roundTiesToEven | `Float`（精确加宽） |
| `f` | 4 | 重复个数 | binary32，roundTiesToEven | `Float`（精确加宽） |
| `d` | 8 | 重复个数 | binary64（位模式直通） | `Float` |
| `s` | count | **字节长度**（不是重复数） | `Bytes`，截断/补零到 count | 1 个 count 字节 `Bytes` |
| `p` | count | **总字节长度**（含长度字节） | `Bytes`；长度字节 `min(len, 255, count-1)`，内容 `min(len, count-1)` 字节 | 1 个 `min(长度字节, count-1)` 字节 `Bytes` |

不在这张表里的字符 → `BadChar(pos, ch)`（`n` `N` `P` 也在内：它们只在 Python
的 native 模式存在）。第 0 个位置不是 `<` `>` `!` 时同样报 `BadChar(0, ch)`
（`@` `=` 除外，见上）。

## 错误

```moonbit
#derive(Eq, Debug)
pub(all) suberror StructError {
  BadChar(Int, Char)               // 不认识的格式字符，或第 0 位不是合法前缀（下标, 字符）
  UnsupportedOrder(Char)           // 显式 native 模式前缀 '@' / '='（那个字符）
  CountWithoutFormat(Int)          // 有计数没格式字符（计数起点下标）
  CountTooLarge(Int)               // 计数超出 Int32（下标）
  SizeOverflow(Int)                // 单项或总和超出 Int32（格式字符下标）
  ExpectedItems(Int, Int)          // pack 实参个数不对（期望, 实际）
  WrongType(Char, Int)             // 第 idx 个实参类型不对（格式字符, idx）
  ValueOutOfRange(Char, Int)       // 第 idx 个整数越界（格式字符, idx）
  FloatOverflow(Char)              // 'e' / 'f' 舍入后溢出为无穷（= Python OverflowError）
  BadBytesLength(Int)              // 'c' 需要 1 字节（实际长度）
  BufferSizeMismatch(Int, Int)     // unpack 要求长度恰好相等（需要, 实际）
  OffsetOutOfRange(Int, Int, Int)  // unpack_from / pack_into 的偏移越界（偏移, 需要, 缓冲长度）
  NotMultiple(Int, Int)            // iter_unpack 长度不是 size 的倍数（size, 实际长度）
}
```

`error_message(err)` 渲染成一句英文说明（CLI 用）。

## 示例

```moonbit
// 编译一次，反复用
let s = Struct::new("<IHH")
assert_eq(s.size(), 8)
assert_eq(format_hex(s.pack([Value::UInt(1UL), Value::UInt(2UL), Value::UInt(3UL)])), "0100000002000300")
assert_eq(s.unpack(b"\x01\x00\x00\x00\x02\x00\x03\x00"), [
  Value::UInt(1UL), Value::UInt(2UL), Value::UInt(3UL),
])

// 浮点：0.1 在 binary32 里是 0x3dcccccd
assert_eq(format_hex(pack("<f", [Value::Float(0.1)])), "cdcccc3d")
// 65520.0 恰好是 65504 与 65536 的中点 → 平局取偶到 65536 → 溢出
assert_eq(pack("<e", [Value::Float(65520.0)]) is Err(FloatOverflow('e')), ...)

// 错误是值不是 panic
match calcsize("@2H") {
  Err(UnsupportedOrder('@')) => ...
  _ => ...
}
```

## 命令行

```text
struct calcsize --format <fmt>
struct pack     --format <fmt> [--values <v1,v2,...>]
struct unpack   --format <fmt> --hex <hexbytes> [--offset <n>]
struct layout   --format <fmt>
struct iter     --format <fmt> --hex <hexbytes>
struct help | --help | -h
```

退出码：`0` 成功；`1` 数据错误（格式串 / 值 / hex 不合法，或偏移越界）；
`2` 用法错误（未知子命令、未知选项、重复选项、多余位置参数、缺必需选项、
`--offset` 不是整数）。

`unpack` 每个值一行：`Int(-1)`、`UInt(255)`、`Bool(true)`、`Float(1.5)`、`Bytes(616263)`。

- `unpack --offset <n>`（十进制或 `0x` 十六进制，可带符号）：给了就调用
  `Struct::unpack_from(data, offset=n)`，允许缓冲区尾部有多余字节；不给时
  与 `Struct::unpack` 一致，要求长度恰好等于 `Struct::size()`。
  `--offset` 非整数 → 用法错误（2）；为负或超出缓冲区 → 数据错误（1）。
- `layout` 打印 `Struct::fields()`：表头 `offset  size  code  count`，每个
  格式项一行（`x` 也在内），最后一行 `total: <size> bytes`。列左对齐、列宽
  取内容最大值、列间两个空格。空项表只有表头与 `total: 0 bytes`。

  ```text
  offset  size  code  count
  0       4     I     1
  4       2     H     1
  6       2     H     1
  total: 8 bytes
  ```

- `iter` 调用 `Struct::iter_unpack`：每条记录一行，行首 `#<序号>:`（从 0 开始），
  各值之间一个空格，值用与 `unpack` 相同的 `describe_value()` 渲染；`x` 不产生
  值，没有值的记录只打印 `#<序号>:`。

  ```text
  #0: UInt(1) UInt(2) UInt(3)
  #1: UInt(4) UInt(5) UInt(6)
  ```

  hex 不合法、格式串不合法、缓冲区长度不是 `size` 的整数倍（`size == 0` 时
  非空缓冲区也一样）→ 数据错误（1）。
