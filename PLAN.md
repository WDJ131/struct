# struct — 实现规格（v1）

> 本文件是实现的**契约**。实现必须逐条满足，测试必须逐条锁定。

## 0. 范围与命名

```
src/
  format.mbt    格式串 → 项表（Struct、calcsize、fields 内省）
  pack.mbt      pack / pack_into
  unpack.mbt    unpack / unpack_from / iter_unpack
  float.mbt     binary16 / binary32 / binary64 位级编解码
  value.mbt     Value 枚举与格式字符分类
  error.mbt     StructError（13 个变体）与 error_message
cmd/struct/     CLI：calcsize / pack / unpack（--offset）/ layout / iter
scripts/gen_golden.py   黄金向量生成器（CPython struct）
```

**范围内**：Python `struct` 的「标准尺寸、显式字节序」子集：
格式串编译、`calcsize` / `pack` / `unpack` / `pack_into` / `unpack_from` /
`iter_unpack`、`Struct` 对象、`e`/`f`/`d` 的 IEEE-754 舍入、与 CPython 对拍的
错误语义。

**不在范围内**：native 模式（`@`、`=`、无前缀、`n`、`N`、`P`、对齐填充）；
schema / 代码生成；位流 / bit field；任意精度整数；`struct.Struct.__format__`。

## 1. 硬约束

1. **确定性 / 跨后端一致**：输出只依赖 `(fmt, values)` 与 `(fmt, bytes)`，
   不依赖宿主字节序、地址、时钟。wasm / wasm-gc / js 三后端结果逐字节一致。
2. **显式字节序**：格式串必须以 `<`、`>` 或 `!` 之一**开头**（空串 / 纯空白除外）。
   字节序前缀只认 `fmt[0]`（与 CPython 一致），前缀前不能有空白。
   `@`、`=` → `UnsupportedOrder(那个字符)`；其它非前缀首字符（含前缀前的空白、
   格式字符 / 数字）→ `BadChar(0, 那个字符)`。
3. **拒绝静默修正**：整数越界、浮点溢出、缓冲区长度不符、偏移越界、参数个数
   不对、类型不对 —— 全部是 `StructError` 的具名变体，带下标 / 位置 / 数字。
4. **fail fast**：`Struct::new` 之后不再解析格式串；后续错误只剩长度 / 值类。
5. **只用 core**：不引第三方库；不读文件、不读时钟、无 FFI。
6. **与 CPython 对拍**：黄金向量的期望值来自 CPython 3.11 `struct`，
   不是手写的（`scripts/gen_golden.py`，可重跑）。

## 2. 格式串

```
<fmt>  ::= order item*                    （或空串 / 纯空白：大小 0）
order  ::= '<' | '>' | '!'                （必须是 fmt 的第 0 个字符）
item   ::= ws* count? code
count  ::= [0-9]+
```

- 字节序前缀必须是 `fmt[0]`；前缀前的空白不是可忽略的空白（`" <2H"` →
  `BadChar(0, ' ')`，与 CPython 的 `bad char in struct format` 语义一致）。
- 计数与 code 之间**不能有空白**（`<2 H` → `BadChar(2, ' ')`）。
- 计数缺省 1；`0` 合法（`0H` 0 个值、`0s` 0 字节、`0x` 0 字节、`0p` 见 §4）。
- 计数超过 `2147483647` → `CountTooLarge(计数起点下标)`。
- 单项大小或累计总大小超过 `2147483647` → `SizeOverflow(格式字符下标)`。
  单项大小与总和都在 **Int64** 里算（Int32 的乘法会先溢出成负数）。

尺寸表（标准模式，与 CPython 的 `<` `>` `!` 相同）：

| code | 单元宽度 | 计数含义 |
|---|---|---|
| `x` | 1 | 填充字节个数（不消费实参、不产生值） |
| `c` | 1 | 重复个数（每次 1 个 1 字节 `Bytes`） |
| `b` `B` `?` | 1 | 重复个数 |
| `h` `H` `e` | 2 | 重复个数 |
| `i` `I` `l` `L` `f` | 4 | 重复个数 |
| `q` `Q` `d` | 8 | 重复个数 |
| `s` `p` | 1 | **字节长度**（`s` 的个数是 1 个值，`p` 也是 1 个值） |

其它字符 → `BadChar(位置, 字符)`；`n` `N` `P` 也在内（它们只在 native 模式成立）。

## 3. 值模型

`Value = Int(Int64) | UInt(UInt64) | Bool(Bool) | Float(Double) | Bytes(Bytes)`。

- unpack 产物：有符号 → `Int`，无符号 → `UInt`，`?` → `Bool`，`e f d` → `Float`，
  `c s p` → `Bytes`。
- pack 实参放宽：整数格式收 `Int`/`UInt`/`Bool`；浮点格式收 `Float`/`Int`/`UInt`/`Bool`；
  `?` 收 `Bool`/`Int`/`UInt`/`Float`（非零为 true）；`c s p` 只收 `Bytes`。

## 4. 各格式字符的语义（pack / unpack）

- **整数**：补码，按 `order` 写 / 读。pack 前按位宽做范围检查（I-6）。
- **`?`**：pack 写 1（真）/ 0（假）；unpack 任何非零字节为 `true`。
- **`e` / `f` / `d`**：`d` 位模式直通；`e`/`f` 从 f64 位模式**一次**舍入到
  binary16 / binary32（roundTiesToEven）；有限值舍入后为无穷 → `FloatOverflow`；
  NaN 归一成静默 NaN（符号保留）：f16 → `0x7E00`，f32 → `0x7FC00000`；
  `±inf` 保留；反方向精确加宽。细节见 `src/float.mbt` 注释与 INVARIANTS I-5。
- **`c`**：每个值必须是恰好 1 字节的 `Bytes`（否则 `BadBytesLength(len)`）；
  unpack 逐字节产出 count 个 1 字节 `Bytes`。
- **`s`**：pack 取前 count 字节，不够补 `0x00`，超了截断；
  unpack 产出 1 个 count 字节 `Bytes`。
- **`p`**：count = 0 → pack 什么也不写（`b''`），unpack 得到空 `Bytes`
  （CPython 3.11 在 `0p` unpack 上抛 SystemError，是它的 bug）；
  count ≥ 1 → 长度字节 = `min(len, 255, count-1)`，其后写 `min(len, count-1)` 字节内容
  再补零到 count；unpack 长度字节 `L` → 取 `min(L, count-1)` 字节。
- **`x`**：写 count 个 `0x00`；unpack 跳过。

## 5. 缓冲与偏移

- `unpack(fmt, data)`：`data.length() != size` → `BufferSizeMismatch(size, len)`。
- `unpack_from(fmt, data, offset=0)`：`offset < 0 || offset > len || size > len - offset`
  → `OffsetOutOfRange(offset, size, len)`（不写 `offset + size` 防溢出）。
- `pack_into(fmt, buf, offset, values)`：先完整 pack，再检查同样的边界，失败时
  `buf` 一个字节都不动；成功则写 `buf[offset..offset+size)`。
- `iter_unpack(fmt, data)`：`size == 0` → 只有空缓冲合法（返回空数组）；
  否则 `len % size != 0` → `NotMultiple(size, len)`；按 size 切片逐条 unpack。

## 6. 错误

`StructError` 13 个变体（`BadChar`、`UnsupportedOrder`、`CountWithoutFormat`、
`CountTooLarge`、`SizeOverflow`、`ExpectedItems`、`WrongType`、`ValueOutOfRange`、
`FloatOverflow`、`BadBytesLength`、`BufferSizeMismatch`、`OffsetOutOfRange`、
`NotMultiple`）+ `error_message(err) -> String`。

## 7. 验收

- `moon check` 0 error / 0 warning（库 + CLI）。
- `moon test --release --target {wasm, wasm-gc, js}`：**52/52**。
- 黄金向量（CPython 3.11）：`calcsize` 98 行、坏字符 3 行、`pack` 41 行、
  `unpack` 41 行、浮点打包 32 行、浮点解包 66 行 = 281 行，全部通过。
- `scripts/gen_golden.py` 可重跑（`> src/struct_golden_test.mbt && moon fmt`），生成的行数与期望值不变。
- 随机差分（`scripts/fuzz_vs_python.py`，固定种子 20261227）：`src/struct_fuzz_test.mbt`
  4 个测试、348 条用例；脚本可重跑（`> src/struct_fuzz_test.mbt && moon fmt`），输出确定。
- CLI：`calcsize` / `pack` / `unpack`（含 `--offset`）/ `layout` / `iter` 冒烟通过；
  退出码 0/1/2 各有用例。

## 8. 与 Python 的差异

见 `docs/DIVERGENCES.md`（native 模式拒绝、前缀位置、`Q` 用 `UInt`、错误带位置、
`iter_unpack` 一次性返回、`0p`、NaN payload、大计数上限等）。
