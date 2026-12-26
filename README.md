# struct

**Python `struct` 模块的 MoonBit 复刻：一份格式串，编译一次，pack / unpack 二进制记录。**

`"<IHH"` 是 4 字节无符号整数 + 两个 2 字节无符号整数。本项目把 Python 标准库
`struct` 的那套格式串语法整个搬过来：`calcsize` 算大小，`pack` 把值写成字节，
`unpack` 把字节读回值，`Struct` 把一次编译反复用；`c s p x`、`e f d` 半/单/双精度、
`?` 布尔、以及 Python 那套报错语义都在。

[![MoonBit](https://img.shields.io/badge/MoonBit-1.0.0--rc1*-blueviolet)](https://www.moonbitlang.com/)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

---

## 为什么

二进制格式的读写（网络协议头、文件头、寄存器快照、测试夹具）在每个语言里
都有一件顺手的工具：C 的 `#pragma pack` 结构体，Python 的 `struct.pack("<IHH", ...)`，
Rust 的 `byteorder`。MoonBit 生态里已经有几类相邻的库，但**没有一个是
「PyPI 风格格式串驱动」的那一个**：`iceBear67/bytebuf` 是方法调用式读写
（`read_u16_le`），`illusory0x0/memory` 是 typed view，`prowk/binschema` 和
`001-Elsa/moonpack` 要求先写 schema 再生成 codec。想写 `pack("<IHH", 1, 2, 3)`
这种一行式，没有轮子可用。

### 生态查重（2026-12-19 的 mooncakes 索引，4445 个模块）

| 关键词 | 命中 | 说明 |
|---|---|---|
| `calcsize` | 0 | |
| `pack_into` / `unpack_from` | 0 / 0 | |
| `struct.pack` / `format-string` + binary | 0 | |
| `binary reader` / `binary writer` / `record layout` | 0 / 0 / 0 | |
| 相邻但不重复 | — | `iceBear67/bytebuf`（LE/BE 读写方法）、`illusory0x0/memory`（typed view）、`prowk/binschema`（schema codec）、`001-Elsa/moonpack`（schema-first） |

> 查重用的不是 `audit/registry-modules.tsv`（那还是 11-03 的旧快照），而是
> `~/.moon/registry/index`（git 12-19）导出的 4445 条最新描述。

## 这个实现能给你什么

| 能力 | 状态 |
|---|---|
| 格式串：`x c b B ? h H i I l L q Q e f d s p` | ✅ 与 CPython `struct` 的 `<` `>` `!` 模式同一张尺寸表 |
| 重复计数 / 空白 / `0` 计数 / `0x` 填充 | ✅ 与 CPython 对拍 |
| 显式字节序 `<` `>` `!` | ✅ 三后端结果逐字节一致；前缀必须是第 0 个字符（`" <2H"` 报错，同 CPython） |
| native 模式 `@` `=` 与无前缀 | ❌ **故意拒绝**（`@` `=` → `UnsupportedOrder`；其它非前缀首字符 → `BadChar(0, ch)`）—— 依赖宿主平台，见「与 Python 的差异」 |
| `n` `N` `P` | ❌ 只在 Python 的 native 模式存在 → 标准模式下与 Python 一样是坏字符 |
| `calcsize` / `pack` / `unpack` | ✅ |
| `pack_into` / `unpack_from` / `iter_unpack` | ✅ |
| `Struct`（编译一次反复用） + `fields()` 内省 | ✅ |
| `e`（binary16）/ `f`（binary32）舍入 | ✅ 手写位运算，roundTiesToEven，单次舍入 |
| 溢出报错 | ✅ `FloatOverflow`（对应 Python 的 `OverflowError`） |
| 错误带位置 / 下标 | ✅ 13 个变体，见 `API.md` |
| 对齐（native alignment）、`__format__`、浮点 `*` 乘数 | ❌ |

## 实测：与 CPython 对拍

`src/struct_golden_test.mbt` 里的期望值**全部**由 CPython 3.11 的 `struct`
生成（`python scripts/gen_golden.py > src/struct_golden_test.mbt && moon fmt`，可复现）：

| 表 | 行数 | 来源 |
|---|---|---|
| `calcsize` | 98 | `struct.calcsize(fmt)` |
| 坏格式字符 | 3 | `struct.error`（下标是本库定义的，指向出错的字符） |
| `pack` | 41 | `struct.pack(fmt, ...)` 的十六进制 |
| `unpack` | 41 | `struct.unpack(fmt, ...)` |
| 浮点舍入（`e`/`f`/`d`） | 32 | `struct.pack` 的十六进制（含平局取偶、次正规、溢出前一刻） |
| 浮点解包（`e`/`f`/`d`） | 66 | `struct.unpack` 再取 IEEE-754 位模式 |

另有 `src/struct_fuzz_test.mbt`（`scripts/fuzz_vs_python.py`，固定种子 20261227）：
4 个测试、348 条确定性随机差分用例（随机格式 × 随机值，pack 字节与 unpack 值都与
CPython 3.11 对拍；浮点按位比较）。

**52 个测试**（黄金 6 + 随机差分 4 + 手写 19 + fields 3 + value 3 + recipes 4 + CLI 13）；`wasm` / `wasm-gc` / `js` 三个后端全部通过。

```text
$ moon test
Total tests: 52, passed: 52, failed: 0
```

## 快速开始

### 库

```moonbit
// 一次编译，反复用
let s = Struct::new("<IHH")
s.size()                       // 8
s.format()                     // "<IHH"
let bytes = s.pack([Value::UInt(1UL), Value::UInt(2UL), Value::UInt(3UL)])
// b"\x01\x00\x00\x00\x02\x00\x03\x00"
s.unpack(bytes)                // [UInt(1), UInt(2), UInt(3)]
s.fields()                     // [{code: 'I', count: 1, offset: 0, size: 4}, {code: 'H', ...}, ...]

// 一次性函数（对应 Python 的模块级 API）
calcsize(">2e3f1d")            // 2*2 + 3*4 + 8 = 24
pack("<f", [Value::Float(0.1)])            // 0xcdcccc3d（小端）
unpack("<f", b"\xcd\xcc\xcc\x3d")          // [Float(0.10000000149011612)]
unpack_from("<H", data, offset=1)          // 从 data[1..3) 读
iter_unpack("<H", b"\x01\x00\x02\x00")     // [[UInt(1)], [UInt(2)]]
```

`Value` 与格式字符的对应：有符号整数 `b h i l q` → `Value::Int(Int64)`，
无符号 `B H I L Q` → `Value::UInt(UInt64)`，`?` → `Bool`，`e f d` → `Float(Double)`，
`c s p` → `Bytes`。`pack` 的实参放宽一点（与 Python 的鸭子类型对齐）：
整数格式也收 `Bool`，浮点格式也收 `Int`/`UInt`/`Bool`，`?` 也收数字（非零为 true）。

### 命令行

```text
$ moon run cmd/struct -- calcsize --format "<IHH"
8
$ moon run cmd/struct -- pack --format "<IHH" --values "1,2,3"
0100000002000300
$ moon run cmd/struct -- unpack --format "<IHH" --hex "0100000002000300"
UInt(1)
UInt(2)
UInt(3)
$ moon run cmd/struct -- unpack --format "<IHH" --hex "ffff0100000002000300" --offset 2
UInt(1)
UInt(2)
UInt(3)
$ moon run cmd/struct -- layout --format "<IHH"
offset  size  code  count
0       4     I     1
4       2     H     1
6       2     H     1
total: 8 bytes
$ moon run cmd/struct -- layout --format "<3x2H4s2p"
offset  size  code  count
0       3     x     3
3       4     H     2
7       4     s     4
11      2     p     2
total: 13 bytes
$ moon run cmd/struct -- iter --format "<IHH" --hex "01000000020003000400000005000600"
#0: UInt(1) UInt(2) UInt(3)
#1: UInt(4) UInt(5) UInt(6)
$ moon run cmd/struct -- pack --format "<2sI" --values "ab,66"
616242000000
$ moon run cmd/struct -- pack --format "@IHH" --values "1,2,3"     # 拒绝 native 模式
error: format strings must start with '<' (little-endian), '>' or '!' (big-endian); ...
$ moon run cmd/struct -- calcsize --format " <2H"                  # 前缀必须在第 0 个字符
error: bad char ' ' in struct format at offset 0
$ echo $?   # 1 = 数据错误；2 = 用法错误
```

`--values` 的 token 按**格式字符**解释：整数是十进制或 `0x` 十六进制，`?` 是
`true/false/1/0`，浮点接受 `inf`/`-inf`/`nan`，`c s p` 取 token 的 UTF-8 字节。

`layout` 打印 `Struct::fields()`：表头 `offset  size  code  count`，每项一行
（`x` 也在内，`size` 是该项占的总字节数，`s` / `p` / `x` 的 `size` 等于
`count`），最后一行 `total: <size> bytes`；列左对齐、列间两个空格。

`iter` 对应 `Struct::iter_unpack`：每条记录一行，行首 `#<序号>:`（从 0 开始），
各值之间一个空格（复用 `unpack` 的值渲染）；`x` 不产生值，没有值的记录只打印
`#<序号>:`。hex 不合法、格式不合法或长度不是 `size` 的整数倍都是数据错误
（退出码 1）。

`unpack --offset <n>` 对应 `Struct::unpack_from`，从第 `n` 字节开始解包并允许
尾部有多余字节；不给 `--offset` 时与 `Struct::unpack` 一样要求长度恰好等于
`Struct::size()`。`--offset` 接受十进制或 `0x` 十六进制的有符号整数：非整数
是用法错误（退出码 2），为负或越出缓冲区是数据错误（退出码 1）。

### 实战配方与示例

三条用真实二进制数据练手的配方 —— IPv4 首部（`<BBHHHBBH4s4s`）、PNG chunk 头
（`>I4s` + data + `>I` CRC）、WAV RIFF 头（44 字节）—— 见
[`docs/RECIPES.md`](docs/RECIPES.md)：每条都给出十六进制字节、格式串、MoonBit
调用代码与解码结果。可运行的 IPv4 示例在 [`examples/ipv4/`](examples/ipv4/)：

```text
$ moon run examples/ipv4
format         = <BBHHHBBH4s4s  (20 bytes)
version        = 4
ihl            = 5  (header = 20 bytes)
...
source         = 192.168.0.1  (Bytes(c0a80001))
destination    = 192.168.0.12  (Bytes(c0a8000c))
```

`Value` 实现了 `Show`：`v.to_string()` 与 `"\{v}"` 输出 `Int(5)`、`UInt(7)`、
`Bool(true)`、`Float(1.5)`、`Bytes(616263)`，与 CLI `unpack` 的每行一致。

## 与 Python 的差异

完整清单在 [`docs/DIVERGENCES.md`](docs/DIVERGENCES.md)。最重要的三条：

1. **native 模式不支持**：`@`、`=`、无前缀、`n`、`N`、`P` 依赖宿主平台
   （尺寸、对齐、字节序），无法在 wasm / wasm-gc / js 上给出同一份字节 →
   `Struct::new` 直接报错（`@` / `=` → `UnsupportedOrder`，其它非前缀首字符 →
   `BadChar(0, ch)`）。格式串必须显式写 `<` 或 `>`（`!` 等价于 `>`），
   且前缀必须是第 0 个字符（`" <2H"` 报错，与 CPython 一致）。
2. **`Q` 用 `UInt(UInt64)`**：MoonBit 的 `Int64` 装不下 `2^64-1`，所以无符号
   整数格式解包得到 `Value::UInt`（有符号格式仍是 `Value::Int(Int64)`）。
3. **报错带位置**：`BadChar(下标, 字符)`、`ExpectedItems(期望, 实际)` 等；
   Python 的 `struct.error` 只有一句话。

其余行为（`s` 截断/补零、`p` 长度字节封顶 `count-1`、`x` 不消费实参、
`0p` 产出空串、`e` 的 65520 溢出阈值、平局取偶舍入、NaN 归一到静默 NaN）
都与 CPython 对拍过。

## 不做什么

- **不做 schema 编译器 / 代码生成**：那是 `moonpack`、`binschema`、`ksymoon` 的地盘。
- **不做任意精度或大端以外的东西**：没有 bit field、没有对齐填充推断、没有位流。
- **不依赖宿主**：纯 MoonBit，无 FFI、不读时钟、不看平台字节序。

## 目录说明

```
src/
  format.mbt   格式串 → 项表（Struct、calcsize、fields 内省）
  pack.mbt     pack / pack_into
  unpack.mbt   unpack / unpack_from / iter_unpack
  float.mbt    binary16 / binary32 / binary64 位级编解码
  value.mbt    Value 枚举、格式字符分类与 Show
  error.mbt    StructError（13 个变体）与 error_message
  struct_golden_test.mbt   281 行 CPython 黄金向量（生成物）
  struct_fuzz_test.mbt     348 条确定性随机差分向量（生成物）
  struct_test.mbt          19 个手写测试（错误、边界、往返性质、不变量）
  fields_test.mbt / value_test.mbt / recipes_test.mbt   3 / 3 / 4 个测试
cmd/struct/               CLI：calcsize / pack / unpack（--offset）/ layout / iter
examples/ipv4/            可运行示例：解 IPv4 首部（配方 1）
scripts/gen_golden.py     黄金向量生成器（CPython struct）
scripts/fuzz_vs_python.py 确定性随机差分 fuzz 生成器（CPython struct）
docs/DIVERGENCES.md       与 Python 的差异清单
docs/RECIPES.md           IPv4 / PNG / WAV 三条实战配方
API.md / INVARIANTS.md / PLAN.md
```

## 工具链

MoonBit 1.0（`moon 0.1.20261126` / `moonc v1.0.0-rc1`），三后端全绿：

```powershell
$env:MOON_HOME = "D:\code\moonbit\audit\toolchain\1.0.0-rc1"
$env:Path = "$env:MOON_HOME\bin;" + $env:Path
moon check; moon test --release --target wasm
moon test --release --target wasm-gc; moon test --release --target js
```
