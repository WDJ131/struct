///|
/// `unpack` 方向：按编译好的项表从字节里读出 `Array[Value]`。
///
/// - 有符号整数（`b h i l q`）→ `Int`，按二进制补码符号扩展；
/// - 无符号整数（`B H I L Q`）→ `UInt`；
/// - `?` → `Bool`（任何非零字节为 true）；
/// - `e f d` → `Float`（`e` / `f` 精确加宽为 Double）；
/// - `c` → `count` 个 1 字节 `Bytes`；`s` → 1 个 `count` 字节 `Bytes`；
///   `p` → 1 个 `min(长度字节, count - 1)` 字节的 `Bytes`（count = 0 时为空）；
/// - `x` 只跳过，不产生值。

///|
/// 从 `data[off .. off+size)` 读一个无符号整数（按 `big` 决定字节序）。
fn get_uint(data : Bytes, off : Int32, size : Int32, big : Bool) -> UInt64 {
  let mut v = 0UL
  let mut i = 0
  while i < size {
    let b = data[off + i].to_uint().to_uint64()
    if big {
      v = (v << 8) | b
    } else {
      v = v | (b << (i * 8))
    }
    i = i + 1
  }
  v
}

///|
/// 把 `size` 字节的无符号位模式按二进制补码符号扩展到 Int64。
fn sign_extend(u : UInt64, size : Int32) -> Int64 {
  if size >= 8 {
    return u.to_int64()
  }
  let bits = size * 8
  let sign_bit = 1UL << (bits - 1)
  if (u & sign_bit) != 0UL {
    let mask = (1UL << bits) - 1UL
    (u | (0xFFFFFFFFFFFFFFFFUL ^ mask)).to_int64()
  } else {
    u.to_int64()
  }
}

///|
/// 从 `data` 的 `base` 处按项表解出全部值。
fn unpack_items(
  items : Array[Item],
  data : Bytes,
  base : Int32,
  big : Bool,
) -> Array[Value] {
  let out : Array[Value] = []
  for _, it in items {
    let code = it.code
    let off = base + it.offset
    if code == 'x' {
      ()
    } else if code == 'c' {
      let mut k = 0
      while k < it.count {
        let one : Array[Byte] = [data[off + k]]
        out.push(Bytes(Bytes::from_array(one)))
        k = k + 1
      }
    } else if code == 's' {
      let arr : Array[Byte] = Array(capacity=it.count)
      let mut k = 0
      while k < it.count {
        arr.push(data[off + k])
        k = k + 1
      }
      out.push(Bytes(Bytes::from_array(arr)))
    } else if code == 'p' {
      if it.count == 0 {
        out.push(Bytes(Bytes::make(0, b'\x00')))
      } else {
        let len_byte = data[off].to_int()
        let n = if len_byte > it.count - 1 { it.count - 1 } else { len_byte }
        let arr : Array[Byte] = Array(capacity=n)
        let mut k = 0
        while k < n {
          arr.push(data[off + 1 + k])
          k = k + 1
        }
        out.push(Bytes(Bytes::from_array(arr)))
      }
    } else if code == '?' {
      let mut k = 0
      while k < it.count {
        out.push(Bool(data[off + k].to_int() != 0))
        k = k + 1
      }
    } else if is_int_code(code) {
      let size = int_code_size(code)
      let mut k = 0
      while k < it.count {
        let u = get_uint(data, off + k * size, size, big)
        if is_signed_code(code) {
          out.push(Int(sign_extend(u, size)))
        } else {
          out.push(UInt(u))
        }
        k = k + 1
      }
    } else if code == 'e' {
      let mut k = 0
      while k < it.count {
        let u = get_uint(data, off + k * 2, 2, big)
        out.push(Float(f16_to_double(u.to_int())))
        k = k + 1
      }
    } else if code == 'f' {
      let mut k = 0
      while k < it.count {
        let u = get_uint(data, off + k * 4, 4, big)
        out.push(Float(f32_bits_to_double(u.to_uint())))
        k = k + 1
      }
    } else if code == 'd' {
      let mut k = 0
      while k < it.count {
        let u = get_uint(data, off + k * 8, 8, big)
        out.push(Float(double_of_bits(u)))
        k = k + 1
      }
    }
  }
  out
}

///|
/// 按格式解包 —— Python `Struct.unpack(buffer)`。
///
/// 缓冲区长度必须**恰好**等于 `Struct.size()`（与 Python 的 `unpack` 一致；
/// 允许尾部有多余字节的是 `unpack_from`）→ 否则 `BufferSizeMismatch`。
pub fn Struct::unpack(
  self : Struct,
  data : Bytes,
) -> Array[Value] raise StructError {
  if data.length() != self.size {
    raise BufferSizeMismatch(self.size, data.length())
  }
  unpack_items(self.items, data, 0, self.big_endian)
}

///|
/// 从 `offset` 开始解包，不要求缓冲区刚好用完 —— Python `Struct.unpack_from`。
/// `offset < 0` 或 `offset + size > data.length()` → `OffsetOutOfRange`。
pub fn Struct::unpack_from(
  self : Struct,
  data : Bytes,
  offset~ : Int32 = 0,
) -> Array[Value] raise StructError {
  if offset < 0 || offset > data.length() || self.size > data.length() - offset {
    raise OffsetOutOfRange(offset, self.size, data.length())
  }
  unpack_items(self.items, data, offset, self.big_endian)
}

///|
/// 把缓冲区按 `size` 切成连续的记录逐条解包 —— Python `Struct.iter_unpack`。
///
/// Python 返回迭代器，这里一次性返回全部结果（Array）。
/// 缓冲区长度不是 `size` 的整数倍 → `NotMultiple`；空格式串（size = 0）时
/// 只有空缓冲区合法（返回空数组）。
pub fn Struct::iter_unpack(
  self : Struct,
  data : Bytes,
) -> Array[Array[Value]] raise StructError {
  let out : Array[Array[Value]] = []
  if self.size == 0 {
    if data.length() != 0 {
      raise NotMultiple(0, data.length())
    }
    return out
  }
  if data.length() % self.size != 0 {
    raise NotMultiple(self.size, data.length())
  }
  let mut k = 0
  while k < data.length() {
    out.push(unpack_items(self.items, data, k, self.big_endian))
    k = k + self.size
  }
  out
}

///|
/// 对应 Python 的 `struct.unpack(fmt, buffer)`。
pub fn unpack(fmt : String, data : Bytes) -> Array[Value] raise StructError {
  let s = Struct::new(fmt)
  s.unpack(data)
}

///|
/// 对应 Python 的 `struct.unpack_from(fmt, buffer, offset=0)`。
pub fn unpack_from(
  fmt : String,
  data : Bytes,
  offset~ : Int32 = 0,
) -> Array[Value] raise StructError {
  let s = Struct::new(fmt)
  s.unpack_from(data, offset~)
}

///|
/// 对应 Python 的 `struct.iter_unpack(fmt, buffer)`。
pub fn iter_unpack(
  fmt : String,
  data : Bytes,
) -> Array[Array[Value]] raise StructError {
  let s = Struct::new(fmt)
  s.iter_unpack(data)
}
