///|
/// IEEE 754 浮点位级编解码：binary16（`e`）、binary32（`f`）、binary64（`d`）。
///
/// core 1.0 里只有 `Double`（f64），没有 f32 类型，所以 `f` / `e` 的
/// 「Double → 窄浮点」是手写的位运算：
/// - 舍入一律 **roundTiesToEven**（就近舍入，平局取偶），与 Python struct 一致；
/// - 有限值舍入后溢出为无穷 → 返回 `None`（调用方抛 `FloatOverflow`，
///   对应 Python 的 OverflowError）；
/// - NaN 归一到静默 NaN（f16 → 0x7E00，f32 → 0x7FC00000，符号保留），
///   与 Python 的 `struct.pack('<e', float('nan'))` / `'<f'` 输出一致；
/// - 反方向（窄 → Double）是精确的，不需要舍入。

///|
fn double_of_bits(bits : UInt64) -> Double {
  bits.reinterpret_as_double()
}

///|
fn bits_of_double(d : Double) -> UInt64 {
  d.reinterpret_as_uint64()
}

///|
/// 精确的 2^exp（exp ∈ [-1022, 1023]）：直接拼 f64 的指数域。
fn pow2(exp : Int32) -> Double {
  double_of_bits((exp + 1023).to_uint64() << 52)
}

///|
/// IEEE 754 binary16 位模式（0..0xFFFF）→ `Double`（精确）。
fn f16_to_double(bits : Int32) -> Double {
  let sign = (bits >> 15) & 1
  let exp = (bits >> 10) & 0x1F
  let mant = bits & 0x3FF
  let sign_bit = sign.to_uint64() << 63
  if exp == 0x1F {
    if mant == 0 {
      return double_of_bits(sign_bit | 0x7FF0000000000000UL)
    }
    return double_of_bits(
      sign_bit | 0x7FF8000000000000UL | (mant.to_uint64() << 42),
    )
  }
  if exp == 0 {
    if mant == 0 {
      return double_of_bits(sign_bit)
    }
    // 次正规：mant * 2^-24
    let v = mant.to_double() * pow2(-24)
    return if sign == 1 { -v } else { v }
  }
  let e64 = (exp - 15 + 1023).to_uint64()
  double_of_bits(sign_bit | (e64 << 52) | (mant.to_uint64() << 42))
}

///|
/// `Double` → binary16 位模式（roundTiesToEven）。
/// 有限值舍入后溢出为无穷时返回 `None`。
fn double_to_f16(d : Double) -> Int32? {
  let u = bits_of_double(d)
  let sign = ((u >> 63) & 1UL).to_int()
  let exp = ((u >> 52) & 0x7FFUL).to_int()
  let mant = u & 0xFFFFFFFFFFFFFUL
  let sbit = sign << 15
  if exp == 0x7FF {
    if mant == 0UL {
      return Some(sbit | 0x7C00)
    }
    return Some(sbit | 0x7E00)
  }
  if exp == 0 {
    // f64 次正规（< 2^-1022）远小于 f16 最小次正规的一半 → ±0
    return Some(sbit)
  }
  let e = exp - 1023
  let sig = (1UL << 52) | mant
  if e > 15 {
    return None
  }
  if e >= -14 {
    // 正规：保留 11 位有效数（sig >> 42），余下 42 位决定舍入
    let top = (sig >> 42).to_int()
    let rem = sig & ((1UL << 42) - 1UL)
    let half = 1UL << 41
    let mut m = top
    if rem > half || (rem == half && (top & 1) == 1) {
      m = m + 1
    }
    let mut ee = e
    if m == 2048 {
      m = 1024
      ee = ee + 1
    }
    if ee > 15 {
      return None
    }
    return Some(sbit | ((ee + 15) << 10) | (m & 0x3FF))
  }
  if e < -25 {
    return Some(sbit)
  }
  // e ∈ [-25, -15]：次正规（或舍入到 ±0 / 最小正规）
  let shift = 28 - e
  let m0 = (sig >> shift).to_int()
  let rem = sig & ((1UL << shift) - 1UL)
  let half = 1UL << (shift - 1)
  let mut m = m0
  if rem > half || (rem == half && (m0 & 1) == 1) {
    m = m + 1
  }
  // m == 1024 时位模式恰好是最小的正规数（指数域 1、尾数 0）
  Some(sbit | m)
}

///|
/// IEEE 754 binary32 位模式 → `Double`（精确）。
fn f32_bits_to_double(bits : UInt32) -> Double {
  let sign = ((bits >> 31) & 1U).to_uint64() << 63
  let exp = ((bits >> 23) & 0xFFU).to_int()
  let mant = bits & 0x7FFFFFU
  if exp == 0xFF {
    if mant == 0U {
      return double_of_bits(sign | 0x7FF0000000000000UL)
    }
    return double_of_bits(
      sign | 0x7FF8000000000000UL | (mant.to_uint64() << 29),
    )
  }
  if exp == 0 {
    if mant == 0U {
      return double_of_bits(sign)
    }
    let v = mant.to_double() * pow2(-149)
    return if sign != 0UL { -v } else { v }
  }
  let e64 = (exp - 127 + 1023).to_uint64()
  double_of_bits(sign | (e64 << 52) | (mant.to_uint64() << 29))
}

///|
/// `Double` → binary32 位模式（roundTiesToEven）。
/// 有限值舍入后溢出为无穷时返回 `None`。
fn double_to_f32(d : Double) -> UInt32? {
  let u = bits_of_double(d)
  let sign = ((u >> 63) & 1UL).to_int()
  let exp = ((u >> 52) & 0x7FFUL).to_int()
  let mant = u & 0xFFFFFFFFFFFFFUL
  let sbit = sign.to_uint() << 31
  if exp == 0x7FF {
    if mant == 0UL {
      return Some(sbit | 0x7F800000U)
    }
    return Some(sbit | 0x7FC00000U)
  }
  if exp == 0 {
    return Some(sbit)
  }
  let e = exp - 1023
  let sig = (1UL << 52) | mant
  if e > 127 {
    return None
  }
  if e >= -126 {
    // 正规：保留 24 位有效数（sig >> 29），余下 29 位决定舍入
    let top = (sig >> 29).to_uint()
    let rem = sig & ((1UL << 29) - 1UL)
    let half = 1UL << 28
    let mut m = top
    if rem > half || (rem == half && (top & 1U) == 1U) {
      m = m + 1U
    }
    let mut ee = e
    if m == 0x1000000U {
      m = 0x800000U
      ee = ee + 1
    }
    if ee > 127 {
      return None
    }
    return Some(sbit | ((ee + 127).to_uint() << 23) | (m & 0x7FFFFFU))
  }
  if e < -150 {
    return Some(sbit)
  }
  // e ∈ [-150, -127]：次正规
  let shift = -e - 97
  let m0 = (sig >> shift).to_uint()
  let rem = sig & ((1UL << shift) - 1UL)
  let half = 1UL << (shift - 1)
  let mut m = m0
  if rem > half || (rem == half && (m0 & 1U) == 1U) {
    m = m + 1U
  }
  // m == 0x800000 时位模式恰好是最小的正规数（指数域 1、尾数 0）
  Some(sbit | m)
}
