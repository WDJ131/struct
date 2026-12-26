# DIVERGENCES — struct 与 CPython `struct` 的差异

对拍基准是 **CPython 3.11** 的 `struct`（Windows x64）。
下面每一条都是**故意**的；没列在这里的行为都应该与 CPython 一致（有黄金向量
或手写测试锁定）。

## 1. native 模式整体不支持（最大的一条）

CPython：`@`（缺省，含无前缀）是 native 字节序 + native 尺寸 + native 对齐；
`=` 是 native 字节序 + 标准尺寸 + 无对齐。三者都依赖宿主平台。

本库：**只接受显式字节序** `<`（小端）、`>`、`!`（等价于 `>`），且字节序前缀
必须正好是格式串的**第 0 个字符**（与 CPython 相同，前缀前的空白不跳过）。

| 输入 | CPython | 本库 |
|---|---|---|
| `@2H` / `=2H` | 正常（显式 native 前缀） | `UnsupportedOrder('@' / '=')` |
| `2H` / `I` | 正常（缺省 `@`，无前缀） | `BadChar(0, '2' / 'I')` |
| ` <2H` | `struct.error: bad char in struct format` | `BadChar(0, ' ')`（一致：都报错） |
| ` 2H` | 4（缺省 `@`，跳过前导空白） | `BadChar(0, ' ')`（前缀必须在第 0 位） |
| `n` `N` `P` | `@` 模式下是平台宽度 | `BadChar`（与 CPython 的 `<` 模式一致） |

`@`、`=` 是 CPython 明确识别的 native 前缀，本库用 `UnsupportedOrder` 拒绝；
其它非前缀首字符（包括前缀前的空白，以及无前缀的格式字符 / 数字）统一报
`BadChar(0, 那个字符)` —— 位置 0 是本库定义的，对应 CPython 的
`bad char in struct format` 语义（CPython 只认 `fmt[0]` 为字节序前缀）。

理由：MoonBit 要跨 wasm / wasm-gc / js 三个后端给同一份字节，而 native
字节序 / 对齐没有跨后端定义。错误信息里直接写着该怎么办（改成 `<` 或 `>`）。

对齐填充（`@` 模式里 `x` 之外的隐式 pad）同理，不存在于本库。

## 2. 无符号整数用 `Value::UInt(UInt64)`

CPython 里 `Q` 的解包结果能到 `2^64-1`；MoonBit 的 `Int64` 只有 `2^63-1`。
本库：无符号格式（`B H I L Q`）的 unpack 产物是 `Value::UInt(UInt64)`，
有符号（`b h i l q`）是 `Value::Int(Int64)`。pack 时两种都收。

## 3. 错误是结构化变体，带位置 / 下标

CPython 的 `struct.error` 只有一句话（如 `bad char in struct format`），
`OverflowError` 是另一个异常类型。本库全部并进 `StructError`：

- `BadChar(位置, 字符)`、`CountWithoutFormat(计数起点)`、`CountTooLarge(下标)`、
  `SizeOverflow(格式字符下标)` —— 位置是本库定义的（CPython 不给）。
- `ExpectedItems(期望, 实际)`、`WrongType(格式字符, 下标)`、
  `ValueOutOfRange(格式字符, 下标)`、`BadBytesLength(实际长度)`、
  `BufferSizeMismatch(需要, 实际)`、`OffsetOutOfRange(偏移, 需要, 缓冲长度)`、
  `NotMultiple(size, 实际长度)`。
- `FloatOverflow('e' | 'f')` 对应 CPython 的 `OverflowError`。

## 4. 计数与大尺寸有上限

CPython 的计数是任意精度整数：`struct.calcsize('<99999999999s') == 99999999999`。
本库用 32 位 `Int`：计数 > `2147483647` → `CountTooLarge`；单项大小或总大小
> `2147483647` → `SizeOverflow`。实际能分配的内存远小于此，上限只是把
「溢出回绕」变成显式错误。

## 5. `0p`

| | CPython 3.11 | 本库 |
|---|---|---|
| `pack('<0p', b'ab')` | `b''` | `b''`（一致） |
| `unpack('<0p', b'')` | **`SystemError: Negative size passed to PyBytes_FromStringAndSize`**（实现 bug） | `[Value::Bytes(b"")]` |

## 6. NaN 的 payload 位

- pack 一个 NaN：
  - `e`（f16）：CPython 写规范静默 NaN（`0x7E00`，符号保留）；本库相同。
  - `d`（f64）：两边都逐位直通（payload 原样保留）。
  - `f`（f32）：CPython 3.11 在 IEEE 宿主上走 C 的 `double -> float` 转换，
    保留 Double 尾数的高 23 位作为 payload（`sign | 0x7FC00000 | (mant >> 29)`）；
    本库一律归一成规范静默 NaN（`sign | 0x7FC00000`，payload 清零）。两边只在
    「原 NaN 的高 23 位除 quiet bit 外还带 payload」时字节不同（规范 qNaN、或
    payload 只在低 29 位时两边字节相同）。
    本库选择归一，是为了 wasm / wasm-gc / js 三后端不依赖宿主浮点硬件给出同一份
    字节。`scripts/fuzz_vs_python.py` 的 pack 用例因此只生成 payload 在低 29 位的
    f32 NaN（见 `src/struct_fuzz_test.mbt` 文件头注释）。
- unpack 一个 **payload 非零**的 NaN（如 f16 `0x7E01` / f32 `0x7FC00001`）：
  两边都得到 NaN，但 Double 的尾数位布局由各自实现决定：
  - f16：CPython 返回规范静默 NaN（`sign | 0x7FF8000000000000`，payload 丢弃）；
    本库把 payload 左移到 Double 的尾数域
    （`sign | 0x7FF8000000000000 | (mant << 42)`）——非规范 payload 时位模式不同。
  - f32：CPython 在 IEEE 宿主上把 float 加宽成 double，payload 左移 29 位
    （`sign | 0x7FF8000000000000 | (mant << 29)`，在当前 3.11 基准上恰好与本库
    相同；非 IEEE 宿主上 CPython 对特殊值直接报错），不能当作可移植契约。
  - f64：位模式直通。
  黄金表因此跳过 NaN 输入，手写测试只断言「结果是 NaN」（`d != d`）；
  `src/struct_fuzz_test.mbt` 的 unpack 表用规范静默 NaN 作哨兵，也只断言结果是 NaN。

## 7. `iter_unpack` 返回 `Array` 而不是迭代器

CPython 返回一个迭代器；本库一次性返回 `Array[Array[Value]]`。
空格式串（size = 0）：CPython 的 `iter_unpack('', b'')` 行为未定义（迭代器
取数据时除零）；本库规定空缓冲合法（返回空数组），非空缓冲
`NotMultiple(0, len)`。

## 8. pack 实参的类型放宽与收紧

- CPython 接受任何实现 `__index__` 的对象、任何 truthy 对象；本库只认
  `Value` 的五个变体，放宽规则见 `API.md`。
- `?` 收到 `Bytes`：CPython 按真值表写 1/0（`b''` → 0）；本库报 `WrongType('?', idx)`。
- 浮点格式收 `Int`：CPython 在整数过大时抛 `struct.error: int too large to convert`；
  本库 `Int64.to_double()` 转（可能失精），不报错。
- `e`/`f` 对 `Int` 实参同样先转 `Double` 再舍入（CPython 先转 double 再舍入，一致）。

## 9. 空格式串、纯空白与只有前缀

- `calcsize('') == 0`、`unpack('', b'') == ()`：两边一致。
- `calcsize('   ') == 0`：两边一致（纯空白也是空格式，无字节序要求）。
- `calcsize('<') == 0`：两边一致（只有前缀、没有格式字符）。
- 前缀必须在第 0 位：`calcsize(' <2H')` 两边都报错（CPython
  `struct.error: bad char in struct format`；本库 `BadChar(0, ' ')`）；
  `calcsize(' <')` 同理。
- `unpack('', b'\x00')`：两边都报长度不符（本库 `BufferSizeMismatch(0, 1)`）。

## 10. `Struct::format`

原样返回传入的格式串（CPython 的 `Struct.format` 也是原样，不做归一化）。
