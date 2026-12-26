#!/usr/bin/env python3
"""Deterministic differential fuzzer: regenerate src/struct_fuzz_test.mbt
from CPython's `struct` module.

Usage:

    python scripts/fuzz_vs_python.py > src/struct_fuzz_test.mbt && moon fmt

The seed is fixed (`random.Random(20261227)`), so repeated runs produce the
same file byte for byte.  Every expected byte / value in the generated tables
comes from CPython's `struct.pack` / `struct.unpack`; nothing is hand-picked.

What is generated:

  * 150 random mixed-format pack rows   (order prefix, random item sequence,
    counts including 0 and multi-digit, random whitespace between items, legal
    values for each format character);
  * 150 random mixed-format unpack rows (same kind of random formats, random
    bytes as input);
  * 30 random float-only pack rows  (e / f / d with random IEEE-754 Double bit
    patterns: in-range values, exact rounding ties, subnormals, +/-0, +/-inf,
    NaNs, boundary exponents);
  * 30 random float-only unpack rows (e / f / d, random bytes, compared by the
    IEEE-754 bit pattern of the resulting Double).

Deliberate exclusions (all documented in docs/DIVERGENCES.md):

  * e / f values that overflow -> CPython raises OverflowError (our
    FloatOverflow); overflow boundaries are locked by hand-written tests, so
    the pack fuzzer simply drops the whole case and counts it in the header.
  * unpack of a format containing `0p` -> CPython 3.11 raises SystemError
    (implementation bug, DIVERGENCES §5); those cases are dropped.
  * NaN:
      - pack: f16 NaNs are canonicalised to +/-0x7E00 by both sides; f64 NaNs
        are copied bit-for-bit by both sides; f32 NaNs: CPython (IEEE host)
        converts via the hardware double->float cast, which keeps the top 23
        payload bits (`(mant >> 29) | 0x7FC00000`), while this library
        normalises every f32 NaN to `sign | 0x7FC00000` (DIVERGENCES §6).
        The generator therefore only emits f32 NaNs whose payload lives in the
        low 29 bits (so CPython's bytes equal the normalised bytes); that
        f32 payload difference is recorded in DIVERGENCES §6.
      - unpack: payload bits of NaN results differ between CPython and this
        library (DIVERGENCES §6), so the expected value of a NaN slot is the
        canonical quiet NaN used as a *marker*: the generated test asserts
        only that the unpacked Double is a NaN, never its payload bits.
"""
import random
import struct
import sys

# ---------------------------------------------------------------------------
# Deterministic knobs
# ---------------------------------------------------------------------------

SEED = 20261227
ORDERS = ["<", ">", "!"]
CODES = "xcbB?hHiIlLqQefdsp"
FLOAT_CODES = "efd"

N_MIXED_PACK = 150
N_MIXED_UNPACK = 150
N_FLOAT_PACK = 30
N_FLOAT_UNPACK = 30

UNIT = {
    "c": 1, "b": 1, "B": 1, "?": 1,
    "h": 2, "H": 2, "e": 2,
    "i": 4, "I": 4, "l": 4, "L": 4, "f": 4,
    "q": 8, "Q": 8, "d": 8,
}

SIGNED_BOUNDS = {
    "b": (-128, 127),
    "h": (-32768, 32767),
    "i": (-2147483648, 2147483647),
    "l": (-2147483648, 2147483647),
    "q": (-9223372036854775808, 9223372036854775807),
}

UNSIGNED_MAX = {
    "B": 0xFF,
    "H": 0xFFFF,
    "I": 0xFFFFFFFF,
    "L": 0xFFFFFFFF,
    "Q": 0xFFFFFFFFFFFFFFFF,
}

# 全部六种 ASCII 空白（空格、\t、\n、\r、\v、\f）CPython 在格式串里都忽略；
# 空白只插在项与项之间 / 项前后，绝不插在计数与格式字符之间（那是坏格式）。
WHITESPACES = ["", "", "", "", " ", "  ", " \t ", "\t", "\n", "\r", "\x0b", "\x0c"]
TRAILING_WS = ["", "", "", " ", "  ", "\t", "\n", "\r", "\x0b", "\x0c"]

COUNT_POOL = [0, 0, 1, 1, 2, 2, 3, 3, 4, 5, 6, 7, 8, 9, 10, 12, 16, 20, 24]
FLOAT_COUNT_POOL = [0, 0, 1, 1, 2, 2, 3, 4, 5]

# unpack 表与浮点 unpack 表里「期望是 NaN」的哨兵位模式（规范静默 NaN）。
NAN_MARKER_BITS = 0x7FF8000000000000

# ---------------------------------------------------------------------------
# MoonBit literal helpers
# ---------------------------------------------------------------------------


def mb_int(i: int) -> str:
    return "Value::Int(%dL)" % i


def mb_uint(u: int) -> str:
    return "Value::UInt(0x%XUL)" % u


def mb_bool(b: bool) -> str:
    return "Value::Bool(%s)" % ("true" if b else "false")


def mb_bytes(hexstr: str) -> str:
    return 'Value::Bytes(golden_bytes("%s"))' % hexstr


def mb_float_bits(bits: int) -> str:
    return "Value::Float(golden_dbl(0x%016XUL))" % bits


def esc(s: str) -> str:
    """把格式串写成 MoonBit 字符串字面量内容（转义空白与控制字符）。"""
    out = []
    for ch in s:
        o = ord(ch)
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\t":
            out.append("\\t")
        elif ch == "\r":
            out.append("\\r")
        elif 0x20 <= o < 0x7F:
            out.append(ch)
        else:
            out.append("\\u{%02x}" % o)
    return "".join(out)


# ---------------------------------------------------------------------------
# Random primitives
# ---------------------------------------------------------------------------


def rand_bytes(rng: random.Random, n: int) -> bytes:
    return bytes(rng.getrandbits(8) for _ in range(n))


def rand_byte(rng: random.Random) -> bytes:
    if rng.random() < 0.4:
        return bytes([rng.choice([0x00, 0x01, 0x7F, 0x80, 0xFE, 0xFF])])
    return bytes([rng.getrandbits(8)])


def gen_int(rng: random.Random, lo: int, hi: int) -> int:
    edges = [lo, hi, 0, 1, -1, lo + 1, hi - 1]
    if rng.random() < 0.35:
        return rng.choice(edges)
    return rng.randint(lo, hi)


def gen_uint(rng: random.Random, hi: int) -> int:
    edges = [0, hi, 1, hi - 1]
    for e in (0x7F, 0x80, 0xFF, 0x100, 0x7FFF, 0x8000, 0xFFFF, 0x10000,
              0x7FFFFFFF, 0x80000000, 0xFFFFFFFF, 0x100000000):
        if e <= hi:
            edges.append(e)
    if rng.random() < 0.4:
        return rng.choice(edges)
    return rng.randrange(0, hi + 1)


def gen_s_len(rng: random.Random, count: int) -> int:
    """`s` 的实参字节数：0、恰好 count、截断、补零都覆盖到。"""
    cands = [0, count, max(0, count - 1), count + 1, count + 2, count + 5]
    if rng.random() < 0.5:
        return rng.choice(cands)
    return rng.randint(0, min(count + 6, 48))


def gen_p_len(rng: random.Random, count: int) -> int:
    """`p` 的实参字节数：含 0、255、256（长度字节封顶 / 内容截断）。"""
    cands = [0, count, max(0, count - 1), count + 1, count + 2, count + 5,
             255, 256]
    if rng.random() < 0.5:
        return rng.choice(cands)
    return rng.randint(0, min(count + 6, 260))


def double_of_bits(bits: int) -> float:
    return struct.unpack("<d", struct.pack("<Q", bits))[0]


def double_bits(d: float) -> int:
    return struct.unpack("<Q", struct.pack("<d", d))[0]


# ---------------------------------------------------------------------------
# Float bit-pattern generation
# ---------------------------------------------------------------------------


def nan_bits(rng: random.Random, code: str) -> int:
    """随机 payload 的 NaN 位模式。

    CPython 3.11 的 pack：`e` 恒归一为 ±0x7E00（payload 丢弃）；`d` 位模式
    直通；`f` 经 C 的 double->float 转换，保留 Double 尾数高 23 位作为 payload
    （`(mant >> 29) | 0x7FC00000`，符号保留）。本库对 `e` / `f` 一律归一为
    静默 NaN（`sign | 0x7E00` / `sign | 0x7FC00000`，payload 清零）。
    因此 `f` 的 NaN payload 只取低 29 位——这样 CPython 的 `(mant >> 29)`
    为零，两边字节一致；高 23 位 payload 非零的 f32 NaN 是 DIVERGENCES §6
    记录的新偏差，生成器不生成。
    """
    sign = rng.getrandbits(1) << 63
    if code == "f":
        mant = rng.randrange(1, 1 << 29)
    else:
        mant = rng.randrange(1, 1 << 52)
    return sign | 0x7FF0000000000000 | mant


def special_float_bits(rng: random.Random, code: str) -> int:
    """±0、±inf、规范 qNaN（±）或随机 payload 的 NaN。"""
    kind = rng.randrange(10)
    if kind == 0:
        return 0x0000000000000000
    if kind == 1:
        return 0x8000000000000000
    if kind == 2:
        return 0x7FF0000000000000
    if kind == 3:
        return 0xFFF0000000000000
    if kind == 4:
        return 0x7FF8000000000000
    if kind == 5:
        return 0xFFF8000000000000
    return nan_bits(rng, code)


def gen_float_bits(rng: random.Random, code: str) -> int:
    """按格式字符挑一个随机的 Double IEEE-754 位模式。

    大多数样本落在该格式的合法（不溢出）范围里，另外显式构造：
    精确平局（roundTiesToEven 的 tie）、次正规 / 正规边界、下溢到 0 的区间、
    最大有限值附近、特殊值，以及少量纯随机 64 位（溢出时由调用方整条丢弃）。
    """
    if code == "d":
        r = rng.random()
        if r < 0.12:
            return special_float_bits(rng, code)
        if r < 0.22:
            exp = rng.choice([0, 1, 2, 1022, 1023, 1024, 2045, 2046])
            return (rng.getrandbits(1) << 63) | (exp << 52) | rng.getrandbits(52)
        return rng.getrandbits(64)

    if code == "f":
        r = rng.random()
        if r < 0.15:
            return special_float_bits(rng, code)
        if r < 0.55:
            # f32 正规范围 e ∈ [-126, 127]
            edges = [-126, -125, -1, 0, 1, 126, 127]
            e = rng.choice(edges) if rng.random() < 0.35 else rng.randint(-126, 127)
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | rng.getrandbits(52)
        if r < 0.72:
            # 次正规 / 舍入到次正规：e ∈ [-150, -127]
            edges = [-150, -149, -148, -128, -127]
            e = rng.choice(edges) if rng.random() < 0.35 else rng.randint(-150, -127)
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | rng.getrandbits(52)
        if r < 0.80:
            # 下溢到 ±0：e ∈ [-170, -151]（全部 < 2^-150，舍入为 ±0）
            e = rng.randint(-170, -151)
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | rng.getrandbits(52)
        if r < 0.88:
            # 精确平局（正规）：丢弃的 29 位 = 1000...0
            e = rng.randint(-126, 127)
            mant = (rng.getrandbits(23) << 29) | (1 << 28)
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | mant
        if r < 0.93:
            # 精确平局（次正规）：shift = -e - 97 ∈ [30, 53]
            e = rng.randint(-150, -127)
            shift = -e - 97
            if shift == 53:
                mant = 0  # sig = 2^52 恰好是半个最小次正规
            else:
                mant = ((rng.getrandbits(52) >> shift) << shift) | (1 << (shift - 1))
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | mant
        if r < 0.97:
            # 最大有限值附近（e = 127，尾数高位全 1 附近；舍入进位时溢出 → 丢弃）
            mant = ((1 << 52) - 1) ^ rng.getrandbits(8)
            return (rng.getrandbits(1) << 63) | ((127 + 1023) << 52) | mant
        # 纯随机 64 位（多数落在 f32 范围外 → 调用方整条丢弃）
        return rng.getrandbits(64)

    if code == "e":
        r = rng.random()
        if r < 0.15:
            return special_float_bits(rng, code)
        if r < 0.55:
            # f16 正规范围 e ∈ [-14, 15]
            edges = [-14, -13, -1, 0, 1, 14, 15]
            e = rng.choice(edges) if rng.random() < 0.35 else rng.randint(-14, 15)
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | rng.getrandbits(52)
        if r < 0.75:
            # 次正规 / 舍入到次正规：e ∈ [-25, -15]
            edges = [-25, -24, -23, -16, -15]
            e = rng.choice(edges) if rng.random() < 0.35 else rng.randint(-25, -15)
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | rng.getrandbits(52)
        if r < 0.82:
            # 下溢到 ±0：e ∈ [-40, -26]（全部 < 2^-25，舍入为 ±0）
            e = rng.randint(-40, -26)
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | rng.getrandbits(52)
        if r < 0.90:
            # 精确平局（正规）：丢弃的 42 位 = 1000...0
            e = rng.randint(-14, 15)
            mant = (rng.getrandbits(10) << 42) | (1 << 41)
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | mant
        if r < 0.93:
            # 精确平局（次正规）：shift = 28 - e ∈ [43, 53]
            e = rng.randint(-25, -15)
            shift = 28 - e
            if shift == 53:
                mant = 0  # e = -25：sig = 2^52 恰好是半个最小次正规 2^-24
            else:
                mant = ((rng.getrandbits(52) >> shift) << shift) | (1 << (shift - 1))
            return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | mant
        if r < 0.97:
            # 最大有限值附近（e = 15；舍入进位时溢出 → 丢弃）
            mant = ((1 << 52) - 1) ^ rng.getrandbits(8)
            return (rng.getrandbits(1) << 63) | ((15 + 1023) << 52) | mant
        # 指数跨过下溢 / 溢出边界的纯随机尾数
        e = rng.randint(-27, 18)
        return (rng.getrandbits(1) << 63) | ((e + 1023) << 52) | rng.getrandbits(52)

    raise AssertionError(code)


# ---------------------------------------------------------------------------
# Format-string generation
# ---------------------------------------------------------------------------

# n 项时各 item 数的权重（下标 = 项数）。
MIXED_ITEM_WEIGHTS = [2, 30, 32, 22, 14]
FLOAT_ITEM_WEIGHTS = [0, 30, 30, 25, 15]


def gen_format(
    rng: random.Random,
    codes: str,
    item_weights: list,
    count_pool: list,
    max_bytes: int,
    max_values: int,
):
    """随机生成一个合法格式串。

    返回 (items, fmt)：items 是 [(code, count), ...]，fmt 是带随机空白 /
    计数的实际格式串。项的计数受 max_bytes / max_values 约束，避免生成物过大。
    """
    order = rng.choice(ORDERS)
    n_items = rng.choices(range(len(item_weights)), weights=item_weights)[0]
    items = []
    parts = [order]
    bytes_left = max_bytes
    values_left = max_values
    for _ in range(n_items):
        code = rng.choice(codes)
        unit = UNIT.get(code, 1)
        if code == "x":
            max_by_vals = bytes_left
        elif code in "sp":
            max_by_vals = 1 if values_left >= 1 else 0
        else:
            max_by_vals = values_left
        max_by_bytes = bytes_left if code in "spx" else (bytes_left // unit)
        max_count = max(0, min(max_by_bytes, max_by_vals))
        if max_count >= 1 and rng.random() < 0.40:
            # 省略计数 = 1
            count = 1
            count_str = ""
        else:
            cand = rng.choice(count_pool)
            if cand > max_count:
                cand = max_count if rng.random() < 0.5 else rng.randint(0, max_count)
            count = cand
            if count >= 2 and rng.random() < 0.08:
                count_str = "%02d" % count  # 前导零，如 02H
            else:
                count_str = str(count)
        ws = rng.choice(WHITESPACES)
        parts.append(ws + count_str + code)
        bytes_left -= unit * count
        if code != "x":
            values_left -= 1 if code in "sp" else count
        items.append((code, count))
    if rng.random() < 0.35:
        parts.append(rng.choice(TRAILING_WS))
    return items, "".join(parts)


# ---------------------------------------------------------------------------
# Legal pack values (Python value + MoonBit literal side by side)
# ---------------------------------------------------------------------------


def gen_pack_values(rng: random.Random, items: list):
    py_vals = []
    lits = []
    for code, count in items:
        if code == "x":
            continue
        if code == "c":
            for _ in range(count):
                b = rand_byte(rng)
                py_vals.append(b)
                lits.append(mb_bytes(b.hex()))
        elif code in SIGNED_BOUNDS:
            lo, hi = SIGNED_BOUNDS[code]
            for _ in range(count):
                v = gen_int(rng, lo, hi)
                py_vals.append(v)
                lits.append(mb_int(v))
        elif code in UNSIGNED_MAX:
            hi = UNSIGNED_MAX[code]
            for _ in range(count):
                v = gen_uint(rng, hi)
                py_vals.append(v)
                lits.append(mb_uint(v))
        elif code == "?":
            for _ in range(count):
                v = rng.random() < 0.5
                py_vals.append(v)
                lits.append(mb_bool(v))
        elif code == "s":
            data = rand_bytes(rng, gen_s_len(rng, count))
            py_vals.append(data)
            lits.append(mb_bytes(data.hex()))
        elif code == "p":
            data = rand_bytes(rng, gen_p_len(rng, count))
            py_vals.append(data)
            lits.append(mb_bytes(data.hex()))
        elif code in "efd":
            for _ in range(count):
                bits = gen_float_bits(rng, code)
                py_vals.append(double_of_bits(bits))
                lits.append(mb_float_bits(bits))
        else:
            raise AssertionError(code)
    return py_vals, lits


# ---------------------------------------------------------------------------
# Unpack expectations (decoded from the format + CPython's unpack result)
# ---------------------------------------------------------------------------


def unpack_literals(items: list, vals: tuple) -> list:
    out = []
    vi = 0
    for code, count in items:
        if code == "x":
            continue
        if code == "c":
            for _ in range(count):
                out.append(mb_bytes(vals[vi].hex()))
                vi += 1
        elif code in "sp":
            out.append(mb_bytes(vals[vi].hex()))
            vi += 1
        elif code in SIGNED_BOUNDS:
            for _ in range(count):
                out.append(mb_int(vals[vi]))
                vi += 1
        elif code in UNSIGNED_MAX:
            for _ in range(count):
                out.append(mb_uint(vals[vi]))
                vi += 1
        elif code == "?":
            for _ in range(count):
                out.append(mb_bool(vals[vi]))
                vi += 1
        elif code in "efd":
            for _ in range(count):
                v = vals[vi]
                vi += 1
                # NaN：payload 位各家不同（DIVERGENCES §6）→ 用哨兵，只断言是 NaN
                out.append(mb_float_bits(NAN_MARKER_BITS if v != v else double_bits(v)))
        else:
            raise AssertionError(code)
    assert vi == len(vals), (items, vi, vals)
    return out


# ---------------------------------------------------------------------------
# Case builders
# ---------------------------------------------------------------------------


def build_mixed_pack(rng: random.Random, n: int):
    rows = []
    skipped = 0
    for _ in range(n):
        items, fmt = gen_format(
            rng, CODES, MIXED_ITEM_WEIGHTS, COUNT_POOL,
            max_bytes=48, max_values=10,
        )
        py_vals, lits = gen_pack_values(rng, items)
        try:
            raw = struct.pack(fmt, *py_vals)
        except OverflowError:
            # e / f 溢出：CPython 抛 OverflowError，本库抛 FloatOverflow，
            # 两边都拒绝这个值；溢出边界由手写测试锁定，这里整条丢弃。
            skipped += 1
            continue
        rows.append((fmt, lits, raw.hex()))
    return rows, skipped


def build_mixed_unpack(rng: random.Random, n: int):
    rows = []
    skipped_0p = 0
    for _ in range(n):
        items, fmt = gen_format(
            rng, CODES, MIXED_ITEM_WEIGHTS, COUNT_POOL,
            max_bytes=48, max_values=10,
        )
        if any(code == "p" and count == 0 for code, count in items):
            # CPython 3.11 unpack('<0p', b'') 抛 SystemError（DIVERGENCES §5）
            skipped_0p += 1
            continue
        size = struct.calcsize(fmt)
        raw = rand_bytes(rng, size)
        py_vals = struct.unpack(fmt, raw)
        lits = unpack_literals(items, py_vals)
        rows.append((fmt, raw.hex(), lits))
    return rows, skipped_0p


def build_float_pack(rng: random.Random, n: int):
    rows = []
    skipped = 0
    for _ in range(n):
        items, fmt = gen_format(
            rng, FLOAT_CODES, FLOAT_ITEM_WEIGHTS, FLOAT_COUNT_POOL,
            max_bytes=32, max_values=8,
        )
        py_vals = []
        bits_list = []
        for code, count in items:
            for _ in range(count):
                bits = gen_float_bits(rng, code)
                bits_list.append(bits)
                py_vals.append(double_of_bits(bits))
        try:
            raw = struct.pack(fmt, *py_vals)
        except OverflowError:
            skipped += 1
            continue
        rows.append((fmt, bits_list, raw.hex()))
    return rows, skipped


def build_float_unpack(rng: random.Random, n: int):
    rows = []
    for _ in range(n):
        items, fmt = gen_format(
            rng, FLOAT_CODES, FLOAT_ITEM_WEIGHTS, FLOAT_COUNT_POOL,
            max_bytes=32, max_values=8,
        )
        size = struct.calcsize(fmt)
        raw = rand_bytes(rng, size)
        py_vals = struct.unpack(fmt, raw)
        want_bits = []
        for v in py_vals:
            if v != v:
                # NaN 哨兵：只断言结果是 NaN（payload 位各家不同，DIVERGENCES §6）
                want_bits.append(NAN_MARKER_BITS)
            else:
                want_bits.append(double_bits(v))
        rows.append((fmt, raw.hex(), want_bits))
    return rows


def build_edge_pack_rows():
    """几位数计数（三位）的 `p`：长度字节封顶 255（PLAN §4）。"""
    # 随机用例的计数被压在小范围以控制生成物大小；这三条专门补上
    # 长度字节 255 / 内容截断到 count-1 / 长度字节 < count-1 的边界。
    cases = [
        ("<300p", [bytes([0x41]) * 300]),       # 长度字节封顶 255，内容写 255 字节再补零
        (">260p", [bytes(range(256))]),         # len = 256 → 长度字节仍是 255，写 255 字节
        ("<300p", [bytes([0x5A]) * 255]),       # len = 255 → 长度字节 255，内容 255 字节
    ]
    rows = []
    for fmt, values in cases:
        raw = struct.pack(fmt, *values)
        rows.append((fmt, [mb_bytes(v.hex()) for v in values], raw.hex()))
    return rows


def build_edge_unpack_rows():
    """三位数计数的 `p` unpack：长度字节 255 → 取前 255 字节。"""
    # 长度字节 255，后跟 299 字节：count = 300 → 取 min(255, 299) = 255 字节。
    payload = bytes([255]) + bytes((i * 37 + 11) & 0xFF for i in range(299))
    fmt = "<300p"
    py_vals = struct.unpack(fmt, payload)
    lits = [mb_bytes(py_vals[0].hex())]
    return [(fmt, payload.hex(), lits)]


# ---------------------------------------------------------------------------
# MoonBit output
# ---------------------------------------------------------------------------


def emit(
    out,
    mixed_pack,
    mixed_pack_skipped,
    mixed_unpack,
    mixed_unpack_skipped,
    float_pack,
    float_pack_skipped,
    float_unpack,
    edge_pack,
    edge_unpack,
):
    w = out.append
    w("// GENERATED by scripts/fuzz_vs_python.py from CPython struct. DO NOT EDIT.")
    w("// Regenerate: python scripts/fuzz_vs_python.py > src/struct_fuzz_test.mbt && moon fmt")
    w("//")
    w("// 固定种子 20261227 的确定性随机差分 fuzz；期望字节 / 期望值全部来自")
    w("// CPython 3.11 的 struct.pack / struct.unpack。")
    w("//")
    w("// 用例数：pack %d + unpack %d + 浮点 pack %d + 浮点 unpack %d + 边界 %d = %d。" % (
        len(mixed_pack), len(mixed_unpack), len(float_pack), len(float_unpack),
        len(edge_pack) + len(edge_unpack),
        len(mixed_pack) + len(mixed_unpack) + len(float_pack) + len(float_unpack)
        + len(edge_pack) + len(edge_unpack),
    ))
    w("// 生成时丢弃：pack 浮点溢出 %d 条（e/f 溢出 → FloatOverflow，溢出边界由手写测试锁定）；" % (
        mixed_pack_skipped + float_pack_skipped,
    ))
    w("//             unpack 含 0p 的 %d 条（CPython 3.11 的 SystemError bug，见 docs/DIVERGENCES.md §5）。" % (
        mixed_unpack_skipped,
    ))
    w("//")
    w("// NaN 约定（见 docs/DIVERGENCES.md §6）：")
    w("// - pack 表：f16 NaN 两边都归一为 ±0x7E00，f64 NaN 两边都逐位直通；")
    w("//   f32 NaN 本库归一为 ±0x7FC00000，生成器只取 payload 在低 29 位的 f32 NaN")
    w("//   （CPython 在 IEEE 宿主上保留高 23 位 payload，高 23 位非零时两边字节不同）。")
    w("// - unpack 表：期望为 NaN 的位置用规范静默 NaN 0x7FF8000000000000 作哨兵，")
    w("//   测试只断言解包结果是 NaN，不比较 payload 位。")
    w("")

    # ---- mixed pack ----
    w("///|")
    w('test "fuzz: pack vs Python struct.pack" {')
    w("  let rows : Array[(String, Array[Value], String)] = [")
    for fmt, lits, hexstr in mixed_pack + edge_pack:
        w('    ("%s", [%s], "%s"),' % (esc(fmt), ", ".join(lits), hexstr))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, vals, want) = r")
    w("    let got = pack(fmt, vals)")
    w("    assert_eq(golden_hex(got), want)")
    w("    assert_eq(got.length(), calcsize(fmt))")
    w("  }")
    w("}")
    w("")

    # ---- mixed unpack ----
    w("///|")
    w('test "fuzz: unpack vs Python struct.unpack" {')
    w("  let rows : Array[(String, String, Array[Value])] = [")
    for fmt, hexstr, lits in mixed_unpack + edge_unpack:
        w('    ("%s", "%s", [%s]),' % (esc(fmt), hexstr, ", ".join(lits)))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, hexstr, want) = r")
    w("    let got = unpack(fmt, golden_bytes(hexstr))")
    w("    assert_eq(got.length(), want.length())")
    w("    for i, wv in want {")
    w("      match wv {")
    w("        Float(wd) =>")
    w("          match got[i] {")
    w("            Float(gd) =>")
    w("              if wd != wd {")
    w("                // 期望是 NaN（哨兵）：payload 位各家不同（DIVERGENCES §6），只断言是 NaN")
    w("                assert_true(gd != gd)")
    w("              } else {")
    w("                // 浮点按位比较：-0.0 与 +0.0 不能靠 == 区分")
    w("                assert_eq(golden_dbl_bits(gd), golden_dbl_bits(wd))")
    w("              }")
    w('            _ => abort("expected a Float value")')
    w("          }")
    w("        _ => assert_eq(got[i], wv)")
    w("      }")
    w("    }")
    w("  }")
    w("}")
    w("")

    # ---- float pack ----
    w("///|")
    w('test "fuzz: float pack (e / f / d) vs Python struct.pack" {')
    w("  // 随机 IEEE-754 Double 位模式（含 ±0、±inf、NaN、次正规、精确平局）")
    w("  let rows : Array[(String, Array[UInt64], String)] = [")
    for fmt, bits_list, hexstr in float_pack:
        bits_lits = ", ".join("0x%016XUL" % b for b in bits_list)
        w('    ("%s", [%s], "%s"),' % (esc(fmt), bits_lits, hexstr))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, bits, want) = r")
    w("    let vals : Array[Value] = []")
    w("    for _, b in bits {")
    w("      vals.push(Value::Float(golden_dbl(b)))")
    w("    }")
    w("    assert_eq(golden_hex(pack(fmt, vals)), want)")
    w("  }")
    w("}")
    w("")

    # ---- float unpack ----
    w("///|")
    w('test "fuzz: float unpack (e / f / d) bits vs Python struct.unpack" {')
    w("  // (格式, 字节 hex, 期望 Double 位模式数组)")
    w("  // 0x7FF8000000000000UL 是 NaN 哨兵：期望 NaN 时只断言结果是 NaN（DIVERGENCES §6）")
    w("  let rows : Array[(String, String, Array[UInt64])] = [")
    for fmt, hexstr, want_bits in float_unpack:
        bits_lits = ", ".join("0x%016XUL" % b for b in want_bits)
        w('    ("%s", "%s", [%s]),' % (esc(fmt), hexstr, bits_lits))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, hexstr, want) = r")
    w("    let got = unpack(fmt, golden_bytes(hexstr))")
    w("    assert_eq(got.length(), want.length())")
    w("    for i, w in want {")
    w("      match got[i] {")
    w("        Float(d) =>")
    w("          if w == 0x7FF8000000000000UL {")
    w("            assert_true(d != d)")
    w("          } else {")
    w("            assert_eq(golden_dbl_bits(d), w)")
    w("          }")
    w('        _ => abort("expected a Float value")')
    w("      }")
    w("    }")
    w("  }")
    w("}")


def main():
    # 生成物里有中文注释：Windows 上重定向到文件时默认用 locale 编码（GBK），
    # 会让 moonc 报 invalid UTF-8；统一固定成 UTF-8 + LF。
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    if hasattr(sys.stderr, "reconfigure"):
        sys.stderr.reconfigure(encoding="utf-8", errors="replace")

    rng = random.Random(SEED)

    mixed_pack, mixed_pack_skipped = build_mixed_pack(rng, N_MIXED_PACK)
    mixed_unpack, mixed_unpack_skipped = build_mixed_unpack(rng, N_MIXED_UNPACK)
    float_pack, float_pack_skipped = build_float_pack(rng, N_FLOAT_PACK)
    float_unpack = build_float_unpack(rng, N_FLOAT_UNPACK)
    edge_pack = build_edge_pack_rows()
    edge_unpack = build_edge_unpack_rows()

    out = []
    emit(
        out,
        mixed_pack, mixed_pack_skipped,
        mixed_unpack, mixed_unpack_skipped,
        float_pack, float_pack_skipped,
        float_unpack,
        edge_pack, edge_unpack,
    )
    sys.stdout.write("\n".join(out) + "\n")

    sys.stderr.write(
        "fuzz_vs_python: pack=%d (overflow skipped=%d), unpack=%d (0p skipped=%d), "
        "float pack=%d (overflow skipped=%d), float unpack=%d, edges=%d\n"
        % (
            len(mixed_pack), mixed_pack_skipped,
            len(mixed_unpack), mixed_unpack_skipped,
            len(float_pack), float_pack_skipped,
            len(float_unpack), len(edge_pack) + len(edge_unpack),
        )
    )


if __name__ == "__main__":
    main()
