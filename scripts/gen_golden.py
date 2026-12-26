#!/usr/bin/env python3
"""Regenerate src/struct_golden_test.mbt from CPython's `struct` module.

Usage:

    python scripts/gen_golden.py > src/struct_golden_test.mbt && moon fmt

(`moon fmt` reformats the generated file; the rows and expected values stay the
same.)

Every expected value in the generated table is the output of a *different*
implementation (CPython's `struct`: calcsize / pack / unpack), not something
written by hand.  Only the rows where our documented semantics agree with
Python are emitted; the deliberate divergences (docs/DIVERGENCES.md: no native
order '@'/'=' / no prefix, n/N/P rejected, '0p' unpack, NaN payload bits) are
locked by hand-written tests in src/struct_test.mbt.
"""
import struct
import sys
from decimal import Decimal

# ---------------------------------------------------------------------------
# MoonBit literal helpers
# ---------------------------------------------------------------------------


def hex_esc(hexstr: str) -> str:
    return hexstr


def mb_uint(u: int) -> str:
    return "Value::UInt(0x%XUL)" % u


def mb_int(i: int) -> str:
    return "Value::Int(%dL)" % i


def mb_bool(b: bool) -> str:
    return "Value::Bool(%s)" % ("true" if b else "false")


def mb_bytes(hexstr: str) -> str:
    return 'Value::Bytes(golden_bytes("%s"))' % hexstr


def mb_float_literal(x: float) -> str:
    """A MoonBit expression for the Double `x` (no scientific-notation literal)."""
    bits = struct.unpack("<Q", struct.pack("<d", x))[0]
    # +-0, inf, nan: build from bits so the sign / payload is exact.
    if x != x or x in (float("inf"), float("-inf")) or x == 0.0:
        return "golden_dbl(0x%016XUL)" % bits
    t = format(Decimal(x), "f")
    if "." not in t:
        t += ".0"
    return t


# ---------------------------------------------------------------------------
# Format-string reference tables
# ---------------------------------------------------------------------------

ORDERS = ["<", ">", "!"]
CODES = "xcbB?hHiIlLqQefdsp"

CALC_ROWS = []
for o in ORDERS:
    for c in CODES:
        CALC_ROWS.append(o + c)
    CALC_ROWS += [o + "2x", o + "3c", o + "4s", o + "3H", o + "2q", o + "0s",
                  o + "0H", o + " 2H 3b ", o + "0x2H", o + "02H", o + "10x4s2H",
                  o + "2e3f1d", o + "5p", o + "7s"]
CALC_ROWS += ["", "   "]

# Rows for calcsize where Python raises struct.error (we raise BadChar).
CALC_ERR_ROWS = [
    ("<Z", 1, "Z"),      # index of the offending char
    ("<2H Z", 4, "Z"),
    ("<2 H", 2, " "),    # whitespace between a count and its format char
]


def value_from_python(fmt: str, v) -> str:
    """Turn a value produced by Python struct.unpack into a MoonBit literal.

    The representation is decoded from the format string: signed codes give
    Value::Int, unsigned codes give Value::UInt, etc.
    """
    return None


def decode_values(fmt: str, raw: bytes):
    """Unpack with Python struct and turn the tuple into MoonBit literals."""
    vals = struct.unpack(fmt, raw)
    # Walk the format to know which Value variant each element maps to.
    out = []
    i = 0
    n = len(fmt)
    # skip order char
    assert fmt[0] in "<>!"
    i = 1
    while i < n:
        while i < n and fmt[i].isspace():
            i += 1
        if i >= n:
            break
        cnt = 0
        has_cnt = False
        while i < n and fmt[i].isdigit():
            has_cnt = True
            cnt = cnt * 10 + int(fmt[i])
            i += 1
        code = fmt[i]
        i += 1
        if not has_cnt:
            cnt = 1
        if code == "x":
            continue
        if code == "s" or code == "p":
            out.append(mb_bytes(vals[len(out)].hex()))
        elif code == "c":
            for _ in range(cnt):
                out.append(mb_bytes(vals[len(out)].hex()))
        elif code in "bhi lq".replace(" ", ""):
            for _ in range(cnt):
                out.append(mb_int(vals[len(out)]))
        elif code in "BHILQ":
            for _ in range(cnt):
                out.append(mb_uint(vals[len(out)]))
        elif code == "?":
            for _ in range(cnt):
                out.append(mb_bool(vals[len(out)]))
        elif code in "efd":
            for _ in range(cnt):
                out.append("Value::Float(%s)" % mb_float_literal(vals[len(out)]))
        else:
            raise AssertionError(code)
    assert len(out) == len(vals), (fmt, out, vals)
    return out


def row(fmt: str, *pack_values):
    """Build one golden row: (fmt, pack literal list, hex, unpack literal list)."""
    raw = struct.pack(fmt, *pack_values)
    pack_lits = []
    # For pack literals we need the same kinds as the format expects.
    unpack_lits = decode_values(fmt, raw)
    # pack literal list: decode the values we passed the same way
    i = 0
    n = len(fmt)
    i = 1
    vi = 0
    while i < n:
        while i < n and fmt[i].isspace():
            i += 1
        if i >= n:
            break
        cnt = 0
        has_cnt = False
        while i < n and fmt[i].isdigit():
            has_cnt = True
            cnt = cnt * 10 + int(fmt[i])
            i += 1
        code = fmt[i]
        i += 1
        if not has_cnt:
            cnt = 1
        if code == "x":
            continue
        if code in "sp":
            pack_lits.append(mb_bytes(pack_values[vi].hex()))
            vi += 1
        elif code == "c":
            for _ in range(cnt):
                pack_lits.append(mb_bytes(pack_values[vi].hex()))
                vi += 1
        elif code in "bhi lq".replace(" ", ""):
            for _ in range(cnt):
                pack_lits.append(mb_int(pack_values[vi]))
                vi += 1
        elif code in "BHILQ":
            for _ in range(cnt):
                pack_lits.append(mb_uint(pack_values[vi]))
                vi += 1
        elif code == "?":
            for _ in range(cnt):
                pack_lits.append(mb_bool(pack_values[vi]))
                vi += 1
        elif code in "efd":
            for _ in range(cnt):
                pack_lits.append("Value::Float(%s)" % mb_float_literal(pack_values[vi]))
                vi += 1
        else:
            raise AssertionError(code)
    assert vi == len(pack_values), (fmt, vi, pack_values)
    return (fmt, pack_lits, raw.hex(), unpack_lits)


B = lambda h: bytes.fromhex(h)

ROWS = [
    # integers, every signed / unsigned width, little and big endian
    row("<bBhHiIlLqQ", *[-128, 255, -32768, 65535, -2147483648, 0xDEADBEEF,
                         -5, 0x89ABCDEF, 0x0123456789ABCDEF, 0xFEDCBA9876543210]),
    row(">bBhHiIlLqQ", *[-128, 255, -32768, 65535, -2147483648, 0xDEADBEEF,
                         -5, 0x89ABCDEF, 0x0123456789ABCDEF, 0xFEDCBA9876543210]),
    row("<qQ", -(2 ** 63), 2 ** 64 - 1),
    row(">qQ", -(2 ** 63), 2 ** 64 - 1),
    row("<3H", 1, 258, 65535),
    row(">3H", 1, 258, 65535),
    row("!I", 0x01020304),
    row("!2h", -2, 1000),
    # booleans
    row("<?", True),
    row("<?2?", True, False, True),
    row(">??", True, True),
    # bytes: c / s / p (incl. truncation and zero padding)
    row("<c", B("61")),
    row(">2c", B("61"), B("ff")),
    row("<4s", B("616263")),
    row(">4s", B("616263")),
    row("<2s", B("6162636465")),  # truncated to 2
    row(">3s", B("6162")),  # zero padded
    row("<5p", B("6162")),
    row(">5p", B("616263646566")),  # truncated to 4, length byte 4
    row("<1p", B("")),
    row("<3s", B("")),
    # padding
    row("<3x2H", 1, 2),
    row(">xH", 4660),
    row("<2x", ),
    # mixed / whitespace / multi-digit counts
    row("<IHH", 1, 2, 3),
    row(">IHH", 1, 2, 3),
    row("< 2H 3b ", 7, 8, -1, 0, 1),
    row("<02H", 9, 10),
    row("<0x2H", 5, 6),
    row("<2i4x3h", 10, -10, 1, -1, 300),
    # floats that are exact in e / f / d
    row("<e", 1.5),
    row(">e", -2.5),
    row("<2e", 0.25, 1024.0),
    row("<f", 0.25),
    row(">f", -100.5),
    row("<f", 0.1),  # round-to-nearest single, Python's answer is 0.10000000149011612
    row("<d", 3.75),
    row(">d", -0.125),
    row("<2d", 1.0, 2.5),
    row(">3e", 0.0, -1.0, 65504.0),
    row("<2f1d", 1.5, 2.5, 3.5),
]


def esc(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"')


def main():
    out = []
    w = out.append
    w("// GENERATED by scripts/gen_golden.py from CPython struct. DO NOT EDIT.")
    w("// Regenerate: python scripts/gen_golden.py > src/struct_golden_test.mbt")
    w("")
    w("///|")
    w('test "golden: calcsize vs Python struct.calcsize" {')
    w("  let rows : Array[(String, Int)] = [")
    for fmt in CALC_ROWS:
        want = struct.calcsize(fmt)
        w('    ("%s", %d),' % (esc(fmt), want))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, want) = r")
    w("    assert_eq(calcsize(fmt), want)")
    w("  }")
    w("}")
    w("")
    w("///|")
    w('test "golden: bad format chars vs Python struct.error" {')
    w("  let rows : Array[(String, Int, String)] = [")
    for fmt, pos, ch in CALC_ERR_ROWS:
        w('    ("%s", %d, "%s"),' % (esc(fmt), pos, esc(ch)))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, pos, ch) = r")
    w("    try {")
    w("      let _ = calcsize(fmt)")
    w('      abort("expected BadChar for \\{fmt}")')
    w("    } catch {")
    w("      BadChar(p, c) => {")
    w("        assert_eq(p, pos)")
    w("        assert_eq(c, ch.get_char(0).unwrap())")
    w("      }")
    w('      _ => abort("wrong error for \\{fmt}")')
    w("    }")
    w("  }")
    w("}")
    w("")
    w("///|")
    w('test "golden: pack vs Python struct.pack" {')
    w("  let rows : Array[(String, Array[Value], String)] = [")
    for fmt, pack_lits, hexstr, _ in ROWS:
        w('    ("%s", [%s], "%s"),' % (esc(fmt), ", ".join(pack_lits), hexstr))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, vals, want) = r")
    w("    assert_eq(golden_hex(pack(fmt, vals)), want)")
    w("  }")
    w("}")
    w("")
    w("///|")
    w('test "golden: unpack vs Python struct.unpack" {')
    w("  let rows : Array[(String, String, Array[Value])] = [")
    for fmt, _, hexstr, unpack_lits in ROWS:
        w('    ("%s", "%s", [%s]),' % (esc(fmt), hexstr, ", ".join(unpack_lits)))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, hexstr, want) = r")
    w("    let got = unpack(fmt, golden_bytes(hexstr))")
    w("    assert_eq(got.length(), want.length())")
    w("    for i, wv in want {")
    w("      assert_eq(got[i], wv)")
    w("    }")
    w("  }")
    w("}")
    # ---- float rounding pack golden ----
    float_pack_cases = [
        ("<e", 0.0), ("<e", 1.0), ("<e", 1.5), ("<e", 0.1), ("<e", 65504.0),
        ("<e", 65519.0), ("<e", 1.0009765625), ("<e", 1.00048828125),
        ("<e", 2.0 ** -24), ("<e", 2.0 ** -25), ("<e", 3 * 2.0 ** -25),
        ("<e", 2.0 ** -14), ("<e", 2.0 ** -15), ("<e", 1e-8), ("<e", -1.5),
        (">e", 1.5), (">e", 65504.0),
        ("<f", 0.1), ("<f", 1.0), ("<f", 1.0 + 2.0 ** -24), ("<f", 1.0 + 2.0 ** -24 + 2.0 ** -30),
        ("<f", 2.0 ** -150), ("<f", 2.0 ** -149), ("<f", 2.0 ** -126), ("<f", 3.0 * 2.0 ** -150),
        ("<f", 3.4028234663852886e38), ("<f", -1.0), (">f", 0.1),
        ("<d", 0.1), ("<d", -2.5), ("<d", 1.7976931348623157e308), (">d", 0.1),
    ]
    w("")
    w("///|")
    w('test "golden: float pack rounding vs Python struct.pack (e / f / d)" {')
    w("  let rows : Array[(String, Double, String)] = [")
    for fmt, x in float_pack_cases:
        raw = struct.pack(fmt, x)
        w('    ("%s", %s, "%s"),' % (esc(fmt), mb_float_literal(x), raw.hex()))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, x, want) = r")
    w('    assert_eq(golden_hex(pack(fmt, [Value::Float(x)])), want)')
    w("  }")
    w("}")
    # ---- float unpack golden (bits of the resulting Double) ----
    f16_samples = ["0000", "8000", "0001", "03ff", "0400", "3c00", "bc00", "3555",
                   "7bff", "fbff", "7c00", "fc00", "7e00", "fe00", "0001", "3c01"]
    f32_samples = ["00000000", "80000000", "00000001", "007fffff", "00800000",
                   "3f800000", "bf800000", "3dcccccd", "7f7fffff", "ff7fffff",
                   "7f800000", "ff800000", "7fc00000", "ffc00000", "4b000000"]
    f64_samples = ["0000000000000000", "8000000000000000", "3ff0000000000000",
                   "bff0000000000000", "3fb999999999999a", "7fefffffffffffff",
                   "7ff0000000000000", "fff0000000000000", "7ff8000000000000"]
    w("")
    w("///|")
    w('test "golden: float unpack (e / f / d) vs Python struct.unpack" {')
    w("  // (fmt, hex, IEEE-754 bits of the expected Double)")
    w("  let rows : Array[(String, String, UInt64)] = [")
    for h in f16_samples:
        for fmt, raw in (("<e", bytes.fromhex(h)), (">e", bytes.fromhex(h)[::-1])):
            v = struct.unpack(fmt, raw)[0]
            bits = struct.unpack("<Q", struct.pack("<d", v))[0]
            if v == v:  # skip NaN: payload bits are implementation-defined
                w('    ("%s", "%s", 0x%016XUL),' % (fmt, raw.hex(), bits))
    for h in f32_samples:
        for fmt, raw in (("<f", bytes.fromhex(h)), (">f", bytes.fromhex(h)[::-1])):
            v = struct.unpack(fmt, raw)[0]
            bits = struct.unpack("<Q", struct.pack("<d", v))[0]
            if v == v:
                w('    ("%s", "%s", 0x%016XUL),' % (fmt, raw.hex(), bits))
    for h in f64_samples:
        for fmt, raw in (("<d", bytes.fromhex(h)), (">d", bytes.fromhex(h)[::-1])):
            v = struct.unpack(fmt, raw)[0]
            bits = struct.unpack("<Q", struct.pack("<d", v))[0]
            if v == v:
                w('    ("%s", "%s", 0x%016XUL),' % (fmt, raw.hex(), bits))
    w("  ]")
    w("  for _, r in rows {")
    w("    let (fmt, hexstr, want_bits) = r")
    w("    let got = unpack(fmt, golden_bytes(hexstr))")
    w("    assert_eq(got.length(), 1)")
    w("    match got[0] {")
    w("      Float(d) => assert_eq(golden_dbl_bits(d), want_bits)")
    w("      _ => abort(\"expected a Float value\")")
    w("    }")
    w("  }")
    w("}")
    sys.stdout.write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
