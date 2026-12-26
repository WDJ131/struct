# RECIPES — 用 struct 读真实二进制

三个可以直接抄的实战配方：IPv4 首部、PNG chunk 头、WAV RIFF 头。每条的十六进制
与解码值都用 CPython 3.11 的 `struct` 验证过，并由 `src/recipes_test.mbt` 的
测试锁住；可运行的完整例子见 [`examples/ipv4/`](../examples/ipv4/)。

约定：

- 本库的格式串必须显式写字节序：`<` 小端，`>` / `!` 大端（`!` 等价于 `>`）。
  字节序写错不会报错，只会把 `H` / `I` 等字段的字节翻转 —— 先核对第一个数值字段。
- 文中的 `bytes_of_hex(s)` 指「十六进制串 → `Bytes`」的小辅助函数（`cmd/struct/cli.mbt`
  里有一个同名实现）；也可以直接写 `b"..."` 字节字面量。每个十六进制串还可以直接
  喂给命令行：

  ```text
  moon run cmd/struct -- unpack --format "<fmt>" --hex "<hex>"
  ```

- `unpack` 的结果是 `Array[Value]`；`Value` 实现了 `Show`，`v.to_string()` 和
  字符串插值 `"\{v}"` 都得到与 CLI `unpack` 每行一致的文本：`Int(5)`、`UInt(7)`、
  `Bool(true)`、`Float(1.5)`、`Bytes(616263)`。

---

## 1. IPv4 首部前 20 字节

固定首部（无选项）的格式串：

```text
<BBHHHBBH4s4s
```

`calcsize("<BBHHHBBH4s4s") == 20`。

| 字段 | 格式 | 字节数 | 说明 |
|---|---|---|---|
| version + IHL | `B` | 1 | 高 4 位版本（4），低 4 位首部长度（单位 4 字节，5 → 20 字节） |
| DSCP + ECN | `B` | 1 | 高 6 位 DSCP，低 2 位 ECN |
| total length | `H` | 2 | 整包长度（首部 + 数据），字节 |
| identification | `H` | 2 | 分片标识 |
| flags + fragment offset | `H` | 2 | 高 3 位 flags（bit 1 = DF，值 2），低 13 位片偏移 |
| TTL | `B` | 1 | 生存时间 |
| protocol | `B` | 1 | 上层协议（6 = TCP，17 = UDP） |
| header checksum | `H` | 2 | 首部校验和 |
| source address | `4s` | 4 | 源地址（4 字节 `Bytes`） |
| destination address | `4s` | 4 | 目的地址（4 字节 `Bytes`） |

**十六进制**（多字节字段按小端存放，与 `<` 匹配；共 20 字节）：

```text
45003c00461c00404006189dc0a80001c0a8000c
```

这些字节描述的首部是：version 4、IHL 5、TOS 0、total length 60、identification
`0x1c46`、flags 2（DF 置位）、TTL 64、protocol 6（TCP）、checksum `0x9d18`、
源 `192.168.0.1`、目的 `192.168.0.12`。

**MoonBit 调用**：

```moonbit
let s = Struct::new("<BBHHHBBH4s4s")
let data : Bytes = b"\x45\x00\x3c\x00\x46\x1c\x00\x40\x40\x06\x18\x9d\xc0\xa8\x00\x01\xc0\xa8\x00\x0c"
let vals = s.unpack(data)
// vals = [UInt(69), UInt(0), UInt(60), UInt(7238), UInt(16384),
//         UInt(64), UInt(6), UInt(40216), Bytes(c0a80001), Bytes(c0a8000c)]
```

按类型取出数值并拆字段（与 `examples/ipv4/main.mbt` 同款）：

```moonbit
fn as_uint(v : Value) -> UInt64 {
  match v {
    UInt(u) => u
    _ => abort("expected Value::UInt")
  }
}

let version_ihl = as_uint(vals[0])
let dscp_ecn = as_uint(vals[1])
let flags_frag = as_uint(vals[4])

let version = version_ihl >> 4            // 4
let ihl = version_ihl & 0x0FUL            // 5 → 首部 20 字节
let dscp = dscp_ecn >> 2                  // 0
let ecn = dscp_ecn & 0x03UL               // 0
let total_length = as_uint(vals[2])       // 60
let identification = as_uint(vals[3])     // 0x1c46 = 7238
let flags = flags_frag >> 13              // 2（DF 置位）
let frag_offset = flags_frag & 0x1FFFUL   // 0
let ttl = as_uint(vals[5])                // 64
let protocol = as_uint(vals[6])           // 6（TCP）
let checksum = as_uint(vals[7])           // 0x9d18 = 40216
```

**解码结果**：

| `vals[i]` | `Value` 文本 | 字段解读 |
|---|---|---|
| 0 | `UInt(69)` | `0x45` → version = 4，IHL = 5（首部 20 字节） |
| 1 | `UInt(0)` | DSCP = 0，ECN = 0 |
| 2 | `UInt(60)` | total length = 60 |
| 3 | `UInt(7238)` | identification = `0x1c46` |
| 4 | `UInt(16384)` | `0x4000` → flags = 2（DF），fragment offset = 0 |
| 5 | `UInt(64)` | TTL = 64 |
| 6 | `UInt(6)` | protocol = 6（TCP） |
| 7 | `UInt(40216)` | header checksum = `0x9d18` |
| 8 | `Bytes(c0a80001)` | 192.168.0.1 |
| 9 | `Bytes(c0a8000c)` | 192.168.0.12 |

> **真实抓包是大端。** 网线上 IPv4 首部按网络序（大端）传输，抓包得到的 20 字节是
> `4500003c1c46400040069d18c0a80001c0a8000c`。对本库要写
> `Struct::new(">BBHHHBBH4s4s")`（`!` 等价），解出的字段值完全相同。上面的
> 小端十六进制只是为了让 `<` 格式串也得到同一组值。
>
> `0x9d18` 是这段首部的正确 Internet 校验和：对 20 字节做 16 位反码求和得 `0xffff`
>（`src/recipes_test.mbt` 同时锁住了 `>` 读抓包字节与 `<` 读小端字节结果相等）。

`src` / `dst` 是 4 字节 `Bytes`，点分十进制自己拼：

```moonbit
fn dotted_quad(b : Bytes) -> String {
  let sb = StringBuilder()
  for i = 0; i < b.length(); i = i + 1 {
    if i > 0 {
      sb.write_char('.')
    }
    sb.write_string(b[i].to_int().to_string())
  }
  sb.to_string()
}

// dotted_quad(b"\xc0\xa8\x00\x01") == "192.168.0.1"
// dotted_quad(b"\xc0\xa8\x00\x0c") == "192.168.0.12"
```

---

## 2. PNG chunk 头

PNG 文件是一串 chunk，每个 chunk 的布局：

```text
length (4 字节, 大端) | type (4 字节 ASCII) | data (length 字节) | CRC (4 字节, 大端)
```

`length` 只数 `data`，不含 `type` 和 CRC；CRC 是对 `type + data` 算的 CRC-32。

- 头 8 字节：格式串 `>I4s`（`length`, `type`），`calcsize(">I4s") == 8`。
- 中间 `length` 字节：`data`。
- 末尾 4 字节：格式串 `>I`（CRC）。

**十六进制**：一张 1×1 RGBA 8-bit PNG 的 `IHDR` chunk（共 25 字节）：

```text
0000000d49484452000000010000000108060000001f15c489
```

| 片段 | 十六进制 | 解码 |
|---|---|---|
| length | `0000000d` | `UInt(13)` |
| type | `49484452` | `Bytes(49484452)` = `b"IHDR"` |
| data（13 字节） | `00000001000000010806000000` | 宽 1、高 1、bit depth 8、color type 6（RGBA）、compression 0、filter 0、interlace 0 |
| CRC | `1f15c489` | `UInt(521520265)` = `0x1f15c489` |

**MoonBit 调用**（长度从头部读出来，再按长度切 data 和 CRC；示例里
`length = 13`，所以 data 是 `chunk[8:21]`、CRC 是 `chunk[21:25]`）：

```moonbit
// 上面的 25 字节
let chunk =
  b"\x00\x00\x00\x0dIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89"

let header = Struct::new(">I4s").unpack(chunk[0:8].to_owned())
let length = header[0]      // UInt(13)
let chunk_type = header[1]  // Bytes(49484452)

let data = chunk[8:21].to_owned()
let crc = Struct::new(">I").unpack(chunk[21:25].to_owned())[0]  // UInt(521520265)
```

长度已知（或固定）时也可以一条格式串一次解完：

```moonbit
unpack(">I4s13sI", chunk)
```

**解码结果**：

```text
UInt(13)
Bytes(49484452)
Bytes(00000001000000010806000000)
UInt(521520265)
```

`IHDR` 的 13 字节 data 再用 `>IIBBBBB` 解，正好是 7 个字段：
`[UInt(1), UInt(1), UInt(8), UInt(6), UInt(0), UInt(0), UInt(0)]`。

---

## 3. WAV RIFF 头

标准 PCM WAV 文件的前 44 字节是 RIFF 头（`fmt ` 子块 16 字节、`data` 子块头
8 字节，之后紧跟采样数据）。小端格式串：

```text
<4sI4s4sIHHIIHH4sI
```

`calcsize("<4sI4s4sIHHIIHH4sI") == 44`。

| 偏移 | 字段 | 格式 | 说明 |
|---|---|---|---|
| 0 | ChunkID | `4s` | `"RIFF"` |
| 4 | ChunkSize | `I` | 文件总长 − 8 = 36 + data size |
| 8 | Format | `4s` | `"WAVE"` |
| 12 | Subchunk1ID | `4s` | `"fmt "` |
| 16 | Subchunk1Size | `I` | 16（PCM） |
| 20 | AudioFormat | `H` | 1 = PCM |
| 22 | NumChannels | `H` | 声道数 |
| 24 | SampleRate | `I` | 采样率（Hz） |
| 28 | ByteRate | `I` | SampleRate × NumChannels × BitsPerSample / 8 |
| 32 | BlockAlign | `H` | NumChannels × BitsPerSample / 8 |
| 34 | BitsPerSample | `H` | 位深 |
| 36 | Subchunk2ID | `4s` | `"data"` |
| 40 | Subchunk2Size | `I` | data 字节数（采样数据长度） |

**十六进制**：44.1 kHz、单声道、16-bit PCM，data 长 88200 字节（1 秒）的头：

```text
52494646ac58010057415645666d7420100000000100010044ac000088580100020010006461746188580100
```

**MoonBit 调用**：

```moonbit
let fmt = "<4sI4s4sIHHIIHH4sI"
// 上面的 44 字节
let wav =
  b"RIFF\xac\x58\x01\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x44\xac\x00\x00\x88\x58\x01\x00\x02\x00\x10\x00data\x88\x58\x01\x00"
let vals = unpack(fmt, wav)
// vals = [Bytes(52494646), UInt(88236), Bytes(57415645), Bytes(666d7420),
//         UInt(16), UInt(1), UInt(1), UInt(44100), UInt(88200), UInt(2),
//         UInt(16), Bytes(64617461), UInt(88200)]
```

**解码结果**：

| `vals[i]` | `Value` 文本 | 含义 |
|---|---|---|
| 0 | `Bytes(52494646)` | `"RIFF"` |
| 1 | `UInt(88236)` | RIFF chunk size = 36 + 88200 |
| 2 | `Bytes(57415645)` | `"WAVE"` |
| 3 | `Bytes(666d7420)` | `"fmt "` |
| 4 | `UInt(16)` | fmt 子块大小 |
| 5 | `UInt(1)` | AudioFormat = PCM |
| 6 | `UInt(1)` | NumChannels = 1（单声道） |
| 7 | `UInt(44100)` | SampleRate = 44100 Hz |
| 8 | `UInt(88200)` | ByteRate = 44100 × 1 × 16 / 8 |
| 9 | `UInt(2)` | BlockAlign = 1 × 16 / 8 |
| 10 | `UInt(16)` | BitsPerSample = 16 |
| 11 | `Bytes(64617461)` | `"data"` |
| 12 | `UInt(88200)` | data 字节数 = 1 秒单声道 16-bit 采样 |

一致性关系（`src/recipes_test.mbt` 里有断言）：`ByteRate == SampleRate ×
NumChannels × BitsPerSample / 8`、`BlockAlign == NumChannels × BitsPerSample / 8`、
`ChunkSize + 8 == 44 + Subchunk2Size`。
