///|
/// `pack` 方向：把 `Array[Value]` 按编译好的项表写成字节。
///
/// 每条格式字符的取值规则与 Python struct 对齐：
/// - 整数格式收 `Int` / `UInt` / `Bool`，并按该格式的位宽做**范围检查**
///   （`b` 是 -128..127，`B` 是 0..255，……）；
/// - 浮点格式收 `Float` / `Int` / `UInt` / `Bool`；`e` / `f` 溢出为无穷时
///   抛 `FloatOverflow`（Python 抛 OverflowError）；
/// - `?` 收 `Bool` / `Int` / `UInt` / `Float`，非零为 1；
/// - `c` 只收 1 字节的 `Bytes`；`s` 收任意长度 `Bytes`（不够补零、超了截断，
///   同 Python）；`p` 收任意长度 `Bytes`（首字节写长度 `min(len, 255, count - 1)`，
///   内容写 `min(len, count - 1)` 字节再补零 —— 只有长度字节封顶 255，
///   内容不封顶 255）；`x` 不消费实参，写 count 个零字节。

///|
/// 按大端/小端把 `v` 的低 `size` 字节追加到 `out`。
fn put_uint(out : Array[Byte], v : UInt64, size : Int32, big : Bool) -> Unit {
  let mut i = 0
  while i < size {
    let shift = if big { (size - 1 - i) * 8 } else { i * 8 }
    out.push(((v >> shift) & 0xFFUL).to_byte())
    i = i + 1
  }
}

///|
/// 把一个整数实参按格式字符 `code`（宽度 `size`）检查范围，返回要写出的
/// `size` 字节位模式（无符号语义，符号已由范围检查排除）。
fn int_bits_for_pack(
  v : Value,
  code : Char,
  size : Int32,
  idx : Int32,
) -> UInt64 raise StructError {
  match v {
    Int(x) =>
      if is_signed_code(code) {
        if size < 8 {
          let bound = 1L << (size * 8 - 1)
          if x < -bound || x >= bound {
            raise ValueOutOfRange(code, idx)
          }
        }
        x.to_uint64()
      } else if x < 0L {
        raise ValueOutOfRange(code, idx)
      } else if size < 8 && x >= 1L << (size * 8) {
        raise ValueOutOfRange(code, idx)
      } else {
        x.to_uint64()
      }
    UInt(u) =>
      if is_signed_code(code) {
        let max = if size >= 8 {
          0x7FFFFFFFFFFFFFFFUL
        } else {
          (1UL << (size * 8 - 1)) - 1UL
        }
        if u > max {
          raise ValueOutOfRange(code, idx)
        }
        u
      } else {
        if size < 8 && u >= 1UL << (size * 8) {
          raise ValueOutOfRange(code, idx)
        }
        u
      }
    Bool(b) => int_bits_for_pack(Int(if b { 1L } else { 0L }), code, size, idx)
    _ => raise WrongType(code, idx)
  }
}

///|
/// 浮点格式的实参 → `Double`。
fn double_for_pack(
  v : Value,
  code : Char,
  idx : Int32,
) -> Double raise StructError {
  match v {
    Float(d) => d
    Int(x) => x.to_double()
    UInt(u) => u.to_double()
    Bool(b) => if b { 1.0 } else { 0.0 }
    Bytes(_) => raise WrongType(code, idx)
  }
}

///|
/// `?` 格式的实参 → `Bool`（非零为 true）。
fn bool_for_pack(v : Value, idx : Int32) -> Bool raise StructError {
  match v {
    Bool(b) => b
    Int(x) => x != 0L
    UInt(u) => u != 0UL
    Float(d) => d != 0.0
    Bytes(_) => raise WrongType('?', idx)
  }
}

///|
/// 按格式把 `values` 打包成 `Bytes` —— Python `Struct.pack(v1, v2, ...)`。
///
/// 实参个数不对 → `ExpectedItems`；类型不对 → `WrongType`；
/// 整数越界 → `ValueOutOfRange`；浮点溢出 → `FloatOverflow`。
pub fn Struct::pack(
  self : Struct,
  values : Array[Value],
) -> Bytes raise StructError {
  let need = count_values(self.items)
  if values.length() != need {
    raise ExpectedItems(need, values.length())
  }
  let out : Array[Byte] = Array(capacity=self.size)
  let big = self.big_endian
  let mut vi = 0
  for _, it in self.items {
    let code = it.code
    let count = it.count
    if code == 'x' {
      let mut k = 0
      while k < count {
        out.push(b'\x00')
        k = k + 1
      }
    } else if code == 'c' {
      let mut k = 0
      while k < count {
        match values[vi] {
          Bytes(b) =>
            if b.length() != 1 {
              raise BadBytesLength(b.length())
            } else {
              out.push(b[0])
            }
          _ => raise WrongType('c', vi)
        }
        vi = vi + 1
        k = k + 1
      }
    } else if code == 's' {
      match values[vi] {
        Bytes(b) => {
          let mut k = 0
          while k < count {
            if k < b.length() {
              out.push(b[k])
            } else {
              out.push(b'\x00')
            }
            k = k + 1
          }
        }
        _ => raise WrongType('s', vi)
      }
      vi = vi + 1
    } else if code == 'p' {
      match values[vi] {
        Bytes(b) =>
          if count > 0 {
            // 内容长度封顶在 count - 1，**不是** 255：与 CPython 一致，
            // 只有首字节（长度字节）封顶 255，内容照写 min(len, count-1) 字节。
            // 例：pack('<300p', b'A' * 300) 写出 0xFF + 299 个 'A'。
            let content = if b.length() > count - 1 {
              count - 1
            } else {
              b.length()
            }
            let len_byte = if content > 255 { 255 } else { content }
            out.push(len_byte.to_byte())
            let mut k = 0
            while k < count - 1 {
              if k < content {
                out.push(b[k])
              } else {
                out.push(b'\x00')
              }
              k = k + 1
            }
          }
        _ => raise WrongType('p', vi)
      }
      vi = vi + 1
    } else if code == '?' {
      let mut k = 0
      while k < count {
        let bit = bool_for_pack(values[vi], vi)
        out.push(if bit { b'\x01' } else { b'\x00' })
        vi = vi + 1
        k = k + 1
      }
    } else if is_int_code(code) {
      let size = int_code_size(code)
      let mut k = 0
      while k < count {
        let bits = int_bits_for_pack(values[vi], code, size, vi)
        put_uint(out, bits, size, big)
        vi = vi + 1
        k = k + 1
      }
    } else if code == 'e' {
      let mut k = 0
      while k < count {
        let d = double_for_pack(values[vi], code, vi)
        match double_to_f16(d) {
          Some(bits) => put_uint(out, bits.to_uint64(), 2, big)
          None => raise FloatOverflow('e')
        }
        vi = vi + 1
        k = k + 1
      }
    } else if code == 'f' {
      let mut k = 0
      while k < count {
        let d = double_for_pack(values[vi], code, vi)
        match double_to_f32(d) {
          Some(bits) => put_uint(out, bits.to_uint64(), 4, big)
          None => raise FloatOverflow('f')
        }
        vi = vi + 1
        k = k + 1
      }
    } else if code == 'd' {
      let mut k = 0
      while k < count {
        let d = double_for_pack(values[vi], code, vi)
        put_uint(out, bits_of_double(d), 8, big)
        vi = vi + 1
        k = k + 1
      }
    }
  }
  Bytes::from_array(out)
}

///|
/// 写进调用方给的 buffer（`Array[Byte]`）的 `offset` 处 ——
/// Python `Struct.pack_into(buffer, offset, v1, ...)` 的对应物。
///
/// `offset < 0` 或 `offset + size > buf.length()` → `OffsetOutOfRange`
/// （不自动扩容：与 Python 的 pack_into 一样，缓冲区由调用方负责开够）。
pub fn Struct::pack_into(
  self : Struct,
  buf : Array[Byte],
  offset : Int32,
  values : Array[Value],
) -> Unit raise StructError {
  let bytes = self.pack(values)
  if offset < 0 || offset > buf.length() || self.size > buf.length() - offset {
    raise OffsetOutOfRange(offset, self.size, buf.length())
  }
  let mut i = 0
  while i < self.size {
    buf[offset + i] = bytes[i]
    i = i + 1
  }
}

///|
/// 对应 Python 的 `struct.pack(fmt, v1, v2, ...)`。
pub fn pack(fmt : String, values : Array[Value]) -> Bytes raise StructError {
  let s = Struct::new(fmt)
  s.pack(values)
}

///|
/// 对应 Python 的 `struct.pack_into(fmt, buffer, offset, v1, ...)`。
pub fn pack_into(
  fmt : String,
  buf : Array[Byte],
  offset : Int32,
  values : Array[Value],
) -> Unit raise StructError {
  let s = Struct::new(fmt)
  s.pack_into(buf, offset, values)
}
