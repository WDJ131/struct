# INVARIANTS — struct

每条给出：**陈述 → 为什么需要 → 证明 / 反例 → 锁住它的测试**。

---

## 已成立（有测试锁定）

### I-1 `unpack(fmt, pack(fmt, vals)) == vals`（合法实参）

**陈述**：对任意语法合法的格式与类型/范围合法的实参，pack 再 unpack 得到与
实参相等的 `Array[Value]`（`Float` 按位相等；`-0.0` 保留符号位）。

**为什么需要**：这是库本身。只要有一条常见的编码路径不往返，调用方就没有
理由信任 `pack` 的字节。

**证明 / 锁**：
- CPython 黄金表 41 行：每个格式（有符号/无符号各宽度、大小端、`?`、`c s p`、
  `x` 填充、`f e d`）的 `pack` 结果与 `unpack` 结果都来自 CPython `struct`，
  两方向分别对拍（`struct_golden_test.mbt`）。
- 确定性随机往返 300 轮 × 2 种字节序（`<bBhHiIlLqQ` 全部宽度随机取值）+
  200 轮浮点/字节/填充混合（`<e2f3d`、`<4s3p2c`、`>2xH?3x`）
  —— `struct_test.mbt` 的 `property:` 两条。

### I-2 `pack` 的输出长度恒等于 `calcsize(fmt)`

**陈述**：`pack(fmt, vals).length() == calcsize(fmt)`。

**为什么需要**：定长记录的核心承诺。`pack_into` / `unpack_from` 的偏移计算、
`iter_unpack` 的切片都建立在「大小是编译时定死的」之上。

**证明**：`compile_format` 里每个 `Item` 的 `offset` 是前一项 `offset + size`
累加，`total` 是所有项之和；`pack` 对每个 code 恰好写 `count * 单元宽度` 字节
（`x` 写 count 个零，`s`/`p` 写 count 字节）。两边是同一个加法。
**锁**：黄金 `calcsize` 98 行 vs CPython；随机往返测试里每轮断言
`bytes.length() == calcsize(fmt)`。

### I-3 大小端互为「逐单元字节反转」

**陈述**：对纯数值格式（`b B h H i I l L q Q e f d` 及其重复），
`pack(">"+body, vals)` 等于 `pack("<"+body, vals)` 把**每个重复单元**的字节
首尾反转（不是整串反转 —— 整串反转会把字段顺序也倒过来）。`"!"` 与 `">"` 等价。

**为什么需要**：三个前缀里两个是同一语义（`!` = 网络序 = 大端）；大小端实现
只要有一边写错半字节，这条就红。

**证明**：`put_uint` 对 LE 右移 `i*8`、对 BE 右移 `(size-1-i)*8`，是同一序列的
反向索引；`e f d` 写入前先在 host 无关的 `UInt64` 上取位，再由 `put_uint` 排列。
**锁**：`struct_test.mbt` 的 `invariant: '>' reverses the bytes inside each numeric
field of '<'`（12 字段混合格式，逐单元比较 + `!` 等价 + 两方向解回原值）。

### I-4 非法格式在 `Struct::new` 就失败；之后不再解析格式串

**陈述**：`Struct` 的字段全私有，唯一构造器 `Struct::new` 在编译期把
「坏字符 / native 前缀 / 计数语法 / 计数或总大小溢出」全部检查完；`pack` /
`unpack` 只按已编译的项表走，不会再因为格式串报 `BadChar` 之类。

**为什么需要**：把错误推到最早（fail fast），并且「一个 `Struct` 值一定对应
一份合法的项表」。`unpack` 里可能出现的位置型错误只剩缓冲区长度类。

**证明**：`Struct` 的 `priv` 字段 + `Struct::new` 是唯一返回 `Struct` 的路径
（`compile_format` 是私有的，且所有 `raise` 都在返回前）。
**锁**：`Struct object:` 测试、`bad chars and malformed counts` 测试、黄金
坏字符表。

### I-5 窄浮点是单次 roundTiesToEven

**陈述**：`Double → binary16`、`Double → binary32` 都从 f64 位模式**一次**
舍入（不经过 f32 中转，避免双重舍入）；平局取偶；有限值舍入到无穷时报
`FloatOverflow`（Python 的 `OverflowError`）；NaN 归一成静默 NaN（符号保留），
`±inf` 保留；`binary16/32 → Double` 是精确加宽（不需舍入）。

**为什么需要**：浮点打包最容易出的错是「看起来对」的最后一 bit。例如
`1.00048828125` 是 binary16 里的平局（应在 1.0 与 1.0009765625 之间取偶到 1.0），
`1.0009765625` 也是平局（取偶到 1.0009765625）；`65520.0` 是 65504 与 65536 的
中点（取偶到 65536 → 溢出），而 `65519.0` 不溢出。

**证明 / 锁**：
- 黄金表 32 行「float pack rounding」+ 66 行「float unpack」全部来自 CPython
  3.11 `struct.pack/unpack`（含次正规 `2^-24`、`2^-25`、`2^-149`、`2^-150`、
  最大有限 `3.4028234663852886e38`、`0.1` 的最近单精度等）。
- 手写：`floats: inf / -inf / nan / -0.0 bytes`、`floats: overflow raises
  FloatOverflow`、`floats: f overflow boundary`。

### I-6 整数越界绝不回绕

**陈述**：`pack` 对每个整数格式按位宽做范围检查：有符号 `[-2^(n-1), 2^(n-1)-1]`，
无符号 `[0, 2^n-1]`（`Q` 用 `UInt64` 全域）。越界 → `ValueOutOfRange(code, idx)`，
不会截断低字节写出去。

**为什么需要**：静默截断（`B` 收 300 写 44）是数据损坏的经典来源；Python 在
这里也报错（`ubyte format requires 0 <= number <= 255`）。

**证明**：`int_bits_for_pack` 对 `Int` / `UInt` 两支分别比较上下界，
`size < 8` 时才可能越界（8 字节的有符号/无符号各吃满自己的类型）。
**锁**：`pack: integer range checks` 测试（每个宽度的越界/边界）+ 黄金表边界值
（`-128`、`255`、`-2^63`、`2^64-1`、`0xFEDCBA9876543210`）。

### I-7 `unpack` 系列不做任何越界读取

**陈述**：三种入口各自先把长度关系检查完，再进入 `unpack_items`：
- `unpack`：`data.length() == size`，否则 `BufferSizeMismatch`；
- `unpack_from`：`0 ≤ offset` 且 `size ≤ data.length() - offset`，否则 `OffsetOutOfRange`；
- `iter_unpack`：`size == 0` 时只接受空缓冲区；否则 `data.length() % size == 0`。

**为什么需要**：编译好的项表是「假定缓冲区足够长」的；把校验放在唯一的读入口
之前，`unpack_items` 里的 `data[off + k]` 就不再需要逐次判断。

**证明**：`unpack_items` 是私有函数，只被上面三个方法调用，且每个方法在调用前
都做了等价于「`offset + size ≤ data.length()`」的检查（用
`size > data.length() - offset` 的写法避免 `offset + size` 在 Int32 上溢出）。
每个项的 `offset + 单元大小 * count ≤ size` 由 `compile_format` 的累加保证（I-2）。
**锁**：`unpack: buffer size must match exactly`、`unpack_from: offset handling`、
`iter_unpack: records, multiple-of-size check, empty cases`。

### I-8 `pack_into` 失败时不写半个字节

**陈述**：`pack_into` 先完整打包到临时 `Bytes`，再检查 `offset < 0` /
`offset + size > buf.length()`；任何错误在写 `buf` 之前返回。

**为什么需要**：部分写入的缓冲区比失败更难查。

**锁**：`pack_into: writes into the caller's buffer` 测试里断言失败后
`small` 仍是 `"00"`。

### I-9 三个后端逐字节一致

**陈述**：库的任何结果不依赖宿主字节序、地址、时钟；wasm / wasm-gc / js 上
32 个测试全绿，黄金向量的期望字节是同一份。

**为什么需要**：MoonBit 的「一次编写、多后端」。若某个实现偷偷用了
`reinterpret` 宿主内存或依赖大小端，js 上会先红。

**证明**：没有 FFI、没有 `unsafe`；浮点位模式一律在 `UInt64`/`UInt32` 上手工
拼装；`Double::reinterpret_as_uint64` 是语言定义的位重解释（与字节序无关）。
**锁**：`moon test --release --target wasm/wasm-gc/js` 各 32/32。

---

## 已被考虑但**不**成立的（记下来免得再踩）

- **「整串反转 = 大小端互换」**：不成立 —— 整串反转会把字段顺序也倒过来；
  且 `s / p / c` 是字节串，大小端不改变它们内部字节。测试按单元比较（I-3）。
- **「`0p` 在 Python 里能解包」**：CPython 3.11 的 `struct.unpack('<0p', b'')`
  抛 `SystemError: Negative size passed to PyBytes_FromStringAndSize`（实现 bug）。
  本库返回空 `Bytes`，并在 `docs/DIVERGENCES.md` 记了这条。
- **「`len` 乘法先在 Int32 里算再转 Int64」**：不成立 —— `2000000000H` 的
  `count * 2` 在 Int32 上溢出成负数，绕过 `total > 2^31-1` 的检查
  （第一版实现就踩了这个坑；现在单项大小与总和都在 Int64 里算）。
