///|
/// 手写测试：`Struct::fields()` 返回的 `FieldInfo`（尤其是 `size`）。
///
/// `size` = count × 单元宽度；`s` / `p` / `x` 的计数本身就是字节数，所以
/// `size == count`。相邻项的 `offset` 衔接成前一项的 `offset + size`，
/// 所有项的 `size` 之和等于 `Struct::size()`。

///|
fn assert_field(
  f : FieldInfo,
  code : Char,
  count : Int32,
  offset : Int32,
  size : Int32,
) -> Unit raise {
  assert_eq(f.code, code)
  assert_eq(f.count, count)
  assert_eq(f.offset, offset)
  assert_eq(f.size, size)
}

///|
test "fields: size is count * unit width, s / p / x use count" {
  let s = Struct::new("<IHH3x2e4s2p2?")
  let fs = s.fields()
  assert_eq(fs.length(), 8)
  assert_field(fs[0], 'I', 1, 0, 4)
  assert_field(fs[1], 'H', 1, 4, 2)
  assert_field(fs[2], 'H', 1, 6, 2)
  assert_field(fs[3], 'x', 3, 8, 3)
  assert_field(fs[4], 'e', 2, 11, 4)
  assert_field(fs[5], 's', 4, 15, 4)
  assert_field(fs[6], 'p', 2, 19, 2)
  assert_field(fs[7], '?', 2, 21, 2)
  assert_eq(s.size(), 23)
  // offset 是前面所有 size 之和；size 之和等于 Struct::size()
  let mut next_off = 0
  let mut sum = 0
  for _, f in fs {
    assert_eq(f.offset, next_off)
    next_off = next_off + f.size
    sum = sum + f.size
  }
  assert_eq(sum, s.size())
  assert_eq(next_off, s.size())
}

///|
test "fields: every format code's width, big-endian identical" {
  let fmt = "bBhHiIlLqQefd2c"
  let le = Struct::new("<" + fmt).fields()
  let be = Struct::new(">" + fmt).fields()
  assert_eq(le.length(), 14)
  assert_eq(be.length(), 14)
  let expected : Array[(Char, Int32, Int32, Int32)] = [
    ('b', 1, 0, 1),
    ('B', 1, 1, 1),
    ('h', 1, 2, 2),
    ('H', 1, 4, 2),
    ('i', 1, 6, 4),
    ('I', 1, 10, 4),
    ('l', 1, 14, 4),
    ('L', 1, 18, 4),
    ('q', 1, 22, 8),
    ('Q', 1, 30, 8),
    ('e', 1, 38, 2),
    ('f', 1, 40, 4),
    ('d', 1, 44, 8),
    ('c', 2, 52, 2),
  ]
  for i, row in expected {
    let (code, count, offset, size) = row
    assert_field(le[i], code, count, offset, size)
    assert_field(be[i], code, count, offset, size)
  }
  assert_eq(Struct::new("<" + fmt).size(), 54)
  assert_eq(Struct::new(">" + fmt).size(), 54)
}

///|
test "fields: zero counts, empty format, repeated counts" {
  // 空格式串与只有前缀：没有项
  assert_eq(Struct::new("").fields().length(), 0)
  assert_eq(Struct::new("<").fields().length(), 0)
  // 计数为 0 的项仍然在项表里，offset / size 都是 0
  let z = Struct::new("<0H0s0p0x").fields()
  assert_eq(z.length(), 4)
  assert_field(z[0], 'H', 0, 0, 0)
  assert_field(z[1], 's', 0, 0, 0)
  assert_field(z[2], 'p', 0, 0, 0)
  assert_field(z[3], 'x', 0, 0, 0)
  // 重复计数：size 是整项的总字节数，不是单元宽度
  let r = Struct::new(">3H2x4s").fields()
  assert_eq(r.length(), 3)
  assert_field(r[0], 'H', 3, 0, 6)
  assert_field(r[1], 'x', 2, 6, 2)
  assert_field(r[2], 's', 4, 8, 4)
  assert_eq(Struct::new(">3H2x4s").size(), 12)
}
