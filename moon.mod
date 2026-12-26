name = "WDJ131/struct"

version = "0.1.0"

readme = "README.md"

repository = "https://github.com/WDJ131/struct"

license = "Apache-2.0"

keywords = [
  "struct",
  "binary",
  "pack",
  "unpack",
  "format-string",
  "endianness",
  "serialization",
]

preferred_target = "wasm"

description = "Python struct for MoonBit: compile a format string once, then pack and unpack binary records with explicit byte order, IEEE half/single/double floats and Python-compatible errors."

import {
  "moonbitlang/x@0.5.6",
}
