# serialize.luau: the design every card copies

serialize.luau ports serialize, the open-source bitpacking serializer, to Luau.
It is the bottom layer under the schema script ports: schema's Luau type wire
calls this library instead of a private bit reader and writer, and vendors
these files unchanged. This page fixes every decision; each family card after
it creates one file and decides nothing. Sections (a) to (i) are the contract.

**Format 2.1.** This library implements format version 2.1 (STANDARD.md,
Format version): float and double carry finite values only, every refusal
names its reason from a closed list, a packet reader calls `serializeEnd`
after its top-level object, the int_relative absolute tier is canonical, and
wstring is gone. Format 1.1 was this library's first wire; 2.0 keeps every
byte of every finite value 1.1 could carry. 2.1 changed int_relative only: its
bounded tiers hold exactly 4, 16, 256, 4096 and 65536 values, one bit less
each, so a 2.0 endpoint and a 2.1 endpoint misread each other's int_relative.

**The reference implementation.** mas-bandwidth/serialize (C++) v2.3.0 is the
reference implementation, matched byte for byte, refusal for
refusal, reason for reason. serialize.js (`ff765a1a89a89dc3f6e818e553baabf189241b4e`)
is the closest worked example and supplies the spelling. Both are read, never
imported.

**The vendored standard.** `STANDARD.md`, `IMPLEMENTING.md`, `conformance/*.txt`
and `conformance-controls/` are copied
VERBATIM from mas-bandwidth/serialize at commit 0ecb1471b012cd55120243ea31bb47b68393d73c
(format 2.1, library release v2.3.0, with the 2.1.1 rulings, U3, U6, U9 and U15: the
`rejected` refusal reason and its `reject` vectors) by
`tools/revendor/revendor.sh <commit>`,
which diffs them against the commit's own copies. The pin lives once, as
`SERIALIZE_REF` in the Makefile; CI's corpus job and the nightly diff all
four against it. None is edited here; a change arrives by
re-vendoring from a new tag or commit.

**The pin.** Luau 0.741, the same pin as the companion Luau port (its design
notes, commit `448797ed5e8721783a570a47dd0dde02889624c3`): `make dist-luau`, (i).

## (a) THE API

`local serialize = require("./serialize")` returns a frozen table. Names are
serialize.js's spelling (src/index.js, src/streams.js) of everything
the reference exports. Values move through HOLDERS, `{ value = ... }`,
as serialize.js's refs do: a write reads `holder.value`, a read assigns it only
on success. Every serialize method returns a boolean: `true` on success,
`false` on a refusal.

### Entry fields

| name | serialize.go | family file |
|---|---|---|
| `FORMAT_VERSION` | format version 2.1 | entry (`"2.1"`) |
| `SerializeError` | `Refusal` and its eight `Err*` reasons, plus `rejected` (standard 2.1) | stream |
| `WriteStream`, `ReadStream`, `MeasureStream` | the three streams | stream |
| `Continue(stream, holder)`, `Until(stream, holder)` | `Continue`, `Until` | stream |
| `BitWriter`, `BitReader` | `BitWriter`, `BitReader` | bitpacker |
| `bitsRequired(min, max)` | `BitsRequired` | bits |
| `bitsRequired64(min, max)` | `BitsRequired64` | bits |
| `signedToUnsigned(n)`, `unsignedToSigned(n)` | `SignedToUnsigned`, `UnsignedToSigned` | bits |
| `Int128`, `Uint128` | `Int128`, `Uint128` and their methods | int128 |
| `bitsRequired128(min, max)` | `BitsRequired128` | int128 |
| `compressedFloatParams(min, max, resolution)` | `CompressedFloatParams` | compressed_float |
| `refusalName(reason)` | `refusal_name` (IMPLEMENTING.md U14): the reason's name, `"none"` for `nil` | stream |
| `copyString(source, destSize)` | `serialize_copy_string` (IMPLEMENTING.md U15, 2.1.1), on the source's bytes: the bytes before the first NUL; if more than `destSize - 1`, the first `destSize - 1`, then bytes dropped from the end while the first byte left out is a continuation byte (`10xxxxxx`). Luau strings are byte strings, so it is defined for ill-formed text too. Returns the copy. `destSize` below 1 (or not an integer) is write misuse: the trap | bytes |

The entry exports exactly this table and nothing else (IMPLEMENTING.md U15,
"Exports beyond the reference operations"): the reference operations, the
three streams, the refusal list and its name function, `copyString`, the U15
extras (`Continue`, `Until`, the 64-bit forms) and the reference's own public
helpers; `FORMAT_VERSION` is the format version. The family loader is not
exported (it lives in src/serialize_stream.luau, which only the library and
its tests require). Stream methods whose names start with `_` (`_fail`,
`_misuse`, `_writeBits`, ... (h)) are the interface between the stream and
its family modules: Luau cannot hide a method a sibling module calls, so
they are documented as internal, and nothing is promised about them.

### SerializeError: the refusal reasons

The closed list of STANDARD.md, Refusal reasons, each value spelled exactly as
the standard spells it:

| reason | value | the rule that refuses |
|---|---|---|
| `SerializeError.PastEnd` | `"past_end"` | a read past the end of the data |
| `SerializeError.ValueOutOfRange` | `"value_out_of_range"` | a value outside its declared range or domain: a ranged offset past its span, a string length past its buffer, a compressed integer past `max_integer_value`, an int_relative outside its domain or not increasing |
| `SerializeError.NonzeroPadding` | `"nonzero_padding"` | a set bit in an align's padding (bytes and string included), or in the final byte's unused bits at the end |
| `SerializeError.TrailingData` | `"trailing_data"` | a whole byte or more after the end of the object |
| `SerializeError.NonFiniteFloat` | `"non_finite_float"` | a float or double that is NaN or an infinity, or a compressed_float decode that is not finite |
| `SerializeError.InvalidUtf8` | `"invalid_utf8"` | a string payload that is not well-formed UTF-8 |
| `SerializeError.EmbeddedNul` | `"embedded_nul"` | a zero byte among a string's bytes |
| `SerializeError.NonCanonical` | `"non_canonical"` | the int_relative absolute tier carrying a difference a bounded tier carries |
| `SerializeError.Rejected` | `"rejected"` | the bytes were well formed and the reader's caller refused the value: `ReadStream:reject()`, or a nested object whose `serialize` returns `false` with no refusal of its own and no error value from this list |

Every reason is a reader's (IMPLEMENTING.md U9): a write or a measure stream
never latches one, so on those `stream:error()` is always `nil`.
`stream:error()` returns the FIRST latched reason or `nil`; `stream:ok()` is
`stream:error() == nil`. The first refusal sticks: every later call returns
`false`, consumes nothing, writes nothing to its destination and keeps the
first reason (g). Only `reset` clears it (re-initialising is supported, IMPLEMENTING.md U13).
`refusalName(stream:error())` is the refusal-name function (U14): the
reason's name, `"none"` when nothing is latched.

### The streams

`WriteStream.new(buffer)` (the size must be a multiple of 8 bytes, else it
raises), `ReadStream.new(data)` (any length) and `MeasureStream.new()`. Every
stream carries every method below (Go's `Stream` interface plus the precomputed
compressed float, which Go's concrete streams all carry):

| method | holder value | serialize.go |
|---|---|---|
| `reset(buffer)` / `reset(data)` / `reset()` | | `Reset` |
| `isWriting()`, `isReading()` | | `IsWriting`, `IsReading` |
| `error()`, `ok()` | | `Err` |
| `serializeBits(h, bits)` | integer number in [0,2^bits), bits an integer in [1,32] | `SerializeBits` |
| `serializeBits64(h, bits)` | integer in [0,2^bits), bits an integer in [1,64] | `SerializeBits64` |
| `serializeInt(h, min, max)` | number, int32 | `SerializeInt` |
| `serializeInt64(h, min, max)` | integer; min, max integer | `SerializeInt64` |
| `serializeInt128(h, min, max)` | Int128; min, max Int128 | `SerializeInt128` |
| `serializeUint128(h)` | Int128 pair read unsigned | `SerializeUint128` |
| `serializeFixed64(h, integerBits, fractionBits, min, max)` | integer raw; min, max integer whole units | `SerializeFixed64` |
| `serializeFixed128(h, integerBits, fractionBits, min, max)` | Int128 raw; min, max integer whole units | `SerializeFixed128` |
| `serializeUint8(h)`, `serializeUint16(h)`, `serializeUint32(h)` | integer number in [0,2^n) | `SerializeUint8/16/32` |
| `serializeUint64(h)` | integer (the bit pattern) | `SerializeUint64` |
| `serializeBool(h)` | boolean | `SerializeBool` |
| `serializeFloat(h)` | number (a float32 value) | `SerializeFloat32` |
| `serializeDouble(h)` | number | `SerializeFloat64` |
| `serializeCompressedFloat(h, min, max, resolution)` | number | `SerializeCompressedFloat32` |
| `serializeCompressedFloatPrecomputed(h, maxIntegerValue, bits, delta, min)` | number | `SerializeCompressedFloat32Precomputed` |
| `serializeBytes(data[, offset, count])` | a buffer; by default its whole length, else `count` bytes from `offset` (the reference's `serialize_bytes( stream, data, count )`, with moo's offset). The count is the caller's declaration and is never written. An offset or count that is not an integer inside the buffer is the caller's misuse: a trap on write and measure, `value_out_of_range` on read (U7, U16) | `SerializeBytes` |
| `serializeString(h, bufferSize)` | string (bytes, well-formed UTF-8, no NUL) | `SerializeString` |
| `serializeAlign()` | | `SerializeAlign` |
| `serializeEnd()` | | `SerializeEnd` |
| `serializeObject(object)` | a table with `serialize(self, stream)` | `SerializeObject` |
| `reject()` | | `serialize_reject` (read only; raises on a write or measure stream) |
| `fail(reason)` | | `serialize_fail` (IMPLEMENTING.md U14): on a read it latches `reason`, or `rejected` for no reason or a value outside the list, and returns `false`; on a write or a measure it returns `false`, records nothing and never raises (U6, U9) |
| `serializeIntRelative(previous, h)` | number; previous a number | `SerializeIntRelative` |
| `alignBits()`, `bitsProcessed()`, `bytesProcessed()` | | `AlignBits`, `BitsProcessed`, `BytesProcessed` |
| `setContext(v)`, `context()` | | `SetContext`, `Context` |

WriteStream also carries `flush()`, `data()` and `bitsAvailable()` (Go's
`Flush` and `Data`, serialize.js's `bitsAvailable`). `data()` returns a fresh
buffer of `bytesProcessed()` bytes, because a Luau buffer has no slices.

`serializeEnd()` is the end of the object (STANDARD.md end). A packet reader
calls it after the last field of the packet's top-level object, with the
stream holding exactly the packet's bytes; without it, trailing bytes and
padding go unexamined:

```luau
local r = serialize.ReadStream.new(packet)
if not r:serializeObject(message) or not r:serializeEnd() then
	return nil, r:error() -- the reason, from SerializeError
end
```

On a read it refuses a failed stream with its first reason, then a whole byte
or more left over as `TrailingData` (checked first), then a set bit among the
final byte's 0 to 7 unused bits as `NonzeroPadding`; an accepted end leaves
the stream exactly consumed. On a write or a measure it is a no-op of 0 bits returning `true`, after a
trap too (IMPLEMENTING.md U12).

`Continue(stream, more)` serializes `more.value` as one bit and returns it,
`false` as soon as the stream has an error; `Until(stream, done)` is the
inverse polarity. A loop driven by either always terminates on hostile data.

Deviations from serialize.js's spelling, each with its reason:

- `serializeFixed64` and `serializeFixed128`, where serialize.js has one
  `serializeFixed`: the reference has two entry points with different holders
  (integer and Int128) and different Q rules (a sum of at most 64, a sum of
  exactly 128), and the reference is the oracle.
- `serializeObject`, `serializeCompressedFloatPrecomputed`, `setContext`,
  `context`, `Continue`, `Until`, `Int128`, `Uint128`,
  `compressedFloatParams` and `signedToUnsigned` exist in Go and not in
  serialize.js; they take serialize.js's casing, except `Continue` and
  `Until`, which keep Go's capital because `until` is a reserved word in Luau.
- `serializeObject`: `object:serialize(stream)` returns `true`, or `false` and
  optionally the caller's own error value. On `false` the stream latches that
  value when it is a reason of the closed list, or `SerializeError.Rejected`
  when none is given or it is outside the list (IMPLEMENTING.md U14) (STANDARD.md 2.1,
  Refusal reasons; IMPLEMENTING.md U2), through the one latch, so a reason a
  primitive inside the object latched first is kept. That is the read side;
  on a write or a measure a `false` makes `serializeObject` return `false`
  and records nothing (IMPLEMENTING.md U9, U6).
- Int128 and Uint128 operations are functions on the class tables, never
  operators, and the bitwise ones are spelled `band`, `bor`, `bxor`, `bnot`,
  because `and`, `or` and `not` are Luau keywords (the `integer` library's
  own names): `from64, int64, uint64, int128, uint128, isZero, isNegative, len, cmp, add, sub, mul, divMod, div, mod, neg, bnot, band, bor, bxor, lsh, rsh`, plus `new(lo, hi)`. Every operation returns a fresh pair.
  `Int128.divMod`, `div`, and `mod` divide signed values, truncating the
  quotient toward zero; the remainder has the dividend's sign. `Uint128`
  division is unsigned. Both classes raise on a zero divisor, including
  zero divided by zero. Arithmetic wraps modulo 2^128, so Int128 MIN / -1
  returns MIN with a zero remainder.

**Write misuse traps (IMPLEMENTING.md U9, standard 2.1.1).** This port has one
write-misuse mechanism, the trap, and its trap is a raised Luau error
(`error()`), naming the rule, `serialize: ...`. The port has no unchecked
build, so it is a checked build always and traps in every run. Write misuse is
everything IMPLEMENTING.md's check model, U1, U3 to U5, U8, U10 and U16 name
on a write or a measure stream:

- a value outside its range or its bit width (`serializeInt`,
  `serializeInt64`, `serializeInt128`, the fixed points, an int_relative
  `current` not above `previous` or outside the domain, `serializeBits`,
  `serializeBits64`, `serializeUint8/16/32/64`; U8: never masked);
- a `float`, `double` or `compressed_float` value that is not finite, tested
  after the narrowing to float32 for a float (a finite double above FLT_MAX
  narrows to an infinity); `compressed_float` is never clamped here;
- a bad declaration (U16): a bit count that is not an integer in its range,
  ranged bounds with `min > max` (int bounds int32, U5), a fixed point Q
  format or bounds that do not fit, an int_relative `previous` outside its
  domain, a compressed_float declaration without `min < max` and
  `resolution > 0`, or whose `delta`, `delta / resolution` or top decode
  `min + delta` is not finite in float32, precomputed constants that are not
  what can be checked (`maxIntegerValue` an integer in `[1, 4294967040]`,
  `bits` exactly `bitsRequired(0, maxIntegerValue)`, `delta` positive and
  finite, and on write and measure a finite top decode), a string
  `bufferSize` that is not an integer in `[1, 2^31)`;
- text that is not well-formed UTF-8 or holds a NUL (the trap names the reason
  a reader would give, NUL first: `embedded_nul`, `invalid_utf8`, U3, U4), or
  is longer than `bufferSize - 1`;
- a write buffer that is not a multiple of 8 bytes (U1);
- an operation that does not fit the room left in the buffer (U10: the whole
  operation is checked before any bit of it is written);
- `reject()` on a write or a measure;
- a holder value or a parameter that serialize.go's parameter TYPE could not
  hold (the Luau form of a Go compile error: `serialize: <method> <name> must
  be <type>`).

**Write misuse never latches.** A trap is not a refusal: the stream records no
reason, moves no bit of the operation, and the next operation behaves as if
the misuse had not happened. `value_out_of_range`, `non_finite_float`,
`invalid_utf8`, `embedded_nul` and `past_end` are a reader's reasons only.
`fail(reason)` on a write or a measure returns `false`, records nothing and
never traps; a nested object whose `serialize` returns `false` on a write or
a measure makes `serializeObject` return `false` and records nothing.

**A measure makes every check a write makes, except room** (IMPLEMENTING.md
U6), by the same trap, and latches nothing: the fixed-width measures run the
family's write arm over counting primitives, so they check exactly what the
write checks.

On a READ stream the same misuse never raises (IMPLEMENTING.md U7): it
refuses `ValueOutOfRange` through the one latch, before any bit moves and
with the holder unwritten, and a stream that already failed keeps its first
reason. A reader refuses what the wire carries for the reason STANDARD.md
names, and nothing more.

## (b) BIT ORDER AND ENDIANNESS

Exactly as C++ and Go. STANDARD.md, General Conventions, quoted:

> All multi-byte quantities are **little-endian**.
>
> The stream is accumulated in a **64-bit scratch word**. Bits are packed
> **least-significant-bit first**: the first value written occupies the lowest
> bits of the first word. When the scratch fills, the 64-bit word is copied to
> the buffer in host byte order on little-endian machines, and byte-swapped on
> big-endian machines. The result is the same bytes on the wire everywhere.
>
> A value of `n` bits, written when the scratch already holds `s` bits, occupies
> bits `[s, s+n)` of the current word. A value that would cross the 64-bit
> boundary is split: the low `64-s` bits complete the current word, and the
> remainder begins the next.
>
> **Flush.** After the final value, any partially filled scratch word is written
> out. The stream therefore always occupies a whole number of 8-byte words in the
> writer's buffer, but the meaningful length is the number of bytes actually
> required, rounded up to a byte.

The rules for this library:

- The scratch is one 64-bit word; in Luau it is an `integer`, and each word is
  stored as 8 little-endian bytes with `buffer.writeinteger` (a `buffer` is
  little-endian by definition, so no store consults the host).
- `bits > 32` is written as the low 32 bits first, as a 32-bit group, then the
  `bits - 32` high bits (STANDARD.md bits); `serializeUint64` is the low 32
  then the high 32.
- A uint128 or Int128 offset is the low 64-bit half first, then the high half,
  each half as `serialize_bits(half, 64)` (STANDARD.md uint128, int128).
- `flush()` writes out the partial word. Flush is required: the writer's
  buffer is unspecified until it (IMPLEMENTING.md U11). `bytesProcessed()` is
  `(bitsProcessed() + 7) // 8`, the meaningful length.
- Trailing bits: the writer writes zero (the flushed scratch beyond the bit
  index is zero by construction); a reader never looks at them (STANDARD.md,
  Reader Obligations, Trailing bits).
- `alignBits()` is `(8 - bit_index % 8) % 8`; an aligned align writes
  nothing.

## (c) THE NUMBER MODEL

Restated from the companion Luau port's design notes, 64-BIT AND 128-BIT
INTEGERS, with no change of substance:

- Luau numbers are doubles. A value of 32 bits or fewer (bits, int, uint8,
  uint16, uint32, int_relative, a quantized compressed float, a length) is a
  number holding an exact integer.
- A 64-bit value is Luau 0.741's native `integer`: a value, not an object, holding
  every 64-bit pattern, with `i`-suffixed literals (`5i`, `0xffffffffffffffffi`
  is the pattern of -1). Arithmetic operators do NOT apply to integers; the
  `integer` library does (`add sub mul div udiv rem urem band bor bxor bnot lshift rshift arshift lt le ult ule gt ge ugt uge tonumber create ...`). A
  shift count is itself an integer (`integer.rshift(v, 32i)`). An unsigned
  64-bit value (uint64, `serializeBits64`, the raw lanes) is its bit pattern in
  an integer, compared with `ult`/`ule`; signed values (int64, fixed raw) use
  `lt`/`le`. Never spell an unsigned value in decimal: `integer.fromstring`
  saturates at int64's maximum; use the hex pattern.
- A 128-bit value is the pair `{ lo: integer, hi: integer }`, the two's
  complement halves, bits 0..63 and 64..127 (Go's `{Lo, Hi}`, schema's
  `Int128`, the wire's own order). Int128 and Uint128 are the same pair read
  signed and unsigned, so `serialize.Int128` and `serialize.Uint128` take and
  return the one type `Int128` (src/serialize_stream.luau exports it).
- A Luau without the `integer` type refuses at require time, by name
  (`serialize: this Luau has no integer type ...`), never later as a wrong
  value. Whether Roblox's shipped Luau has it is not measured here, as in
  schema's page.

## (d) BYTES

Restated from the companion Luau port's design notes, BYTE BUFFERS: bytes are Luau's
`buffer`, fixed-size, mutable, 0-based, little-endian by definition. The
library uses `buffer.create`, `len`, `readu8 ... readu32`, `writeu8 ... writeu32`, `readinteger`/`writeinteger` (the 64-bit words), `readf32`,
`readf64`, `writef32`, `writef64`, `copy`, `fill`, `readstring`/`writestring`
and `fromstring`/`tostring` at the edges. A write buffer's length is a
multiple of 8 (the writer stores whole words). A string's payload is its
bytes: `#s` is its byte length; a string holder moves through
`buffer.fromstring` and `buffer.readstring`.

## (e) FLOAT32

Restated from the companion Luau port's design notes, BYTE BUFFERS (the
coordinator's float32 ruling, 2026-10-17):

- Floats are FINITE (STANDARD.md, "Finite values only, every one bit
  exact"): a pattern whose exponent field is all ones (NaN with any payload,
  either infinity) is refused as `NonFiniteFloat`. The read tests the RAW
  BITS off the wire, before any conversion and before the holder is written;
  the write tests the bits after the narrowing below, so a finite double past
  float32's range, which narrows to an infinity, is caught too: on write and
  measure a non-finite value is write misuse and traps (IMPLEMENTING.md U9,
  U6), never latched. Every finite
  pattern, negative zero and the subnormals included, is bit exact.
- A float32 holder stores a double. A write handed a double that is not
  exactly a float32 converts it THE WAY serialize.go's caller does,
  `float32(v)`: round to nearest, ties to even. Luau's `buffer.writef32` is
  that conversion; `fround(x)` (write with `writef32`, read back) exposes it.
  No write traps on a double for having more precision than a float32.
- A float32 read is `writeu32` then `readf32`: a finite float32 widens to a
  double exactly, subnormals included. (Format 1.1 carried NaN payloads, and
  this port moved them by bit surgery; format 2.0 refuses them, and the
  surgery is gone.)
- A double moves by bits: `writef64` then two `readu32`, and back.
- The same rule narrows the float32 PARAMETERS of compressed_float (`min`,
  `max`, `resolution`, `delta`): each is `fround`ed on entry, as Go's float32
  parameters are.
- compressed_float's arithmetic is float32, emulated by `fround` after every
  float32 operation, in serialize.go's order. Write: `n = fround(fround(v - min) / delta)`, clamped with the `not (n >= 0)` / `not (n <= 1)` form, then
  `math.floor(fround(fround(n * fround(maxIntegerValue)) + 0.5))`, then the
  integer clamp to `maxIntegerValue`. The `+ 0.5` is a float32 add: serialize.go
  v1.15.1 write_stream.go:386 (the reference keeps it) is `uint32(math.Floor(float64(float32(n*float32(m))
  + 0.5)))`, and STANDARD.md, compressed_float, says the product rounds to float32 before 0.5 is added and "that sum rounds to float32 before the floor" (two roundings, so a float64 add is wrong: m = 16777215, n = 8388609/16777215 writes 8388610 in Go, 8388609 with a float64 add). A non-finite input value (NaN, +inf, -inf) RAISES on write, `serialize:
  compressed float value must be finite`, before the latch check and before any arithmetic: STANDARD.md, compressed_float, Non-finite inputs are non-conforming ("should assert out on write too"), the same rule in the Luau, Lua and Squirrel ports. Go clamps a NaN to 0 here; this port does not, the one deliberate deviation from serialize.go's write arm, for STANDARD.md's ruling. The measure arm makes the same check, by the same trap (U6); the read arm never sees the value. A declaration whose `delta` or `delta / resolution` is not finite in float32, or whose top integer decodes past FLT_MAX (`fround(min + delta)` not finite), traps on write and measure (IMPLEMENTING.md, "The check model"; U9), and `compressedFloatParams` traps on the first two as the reference's `compressed_float_params` asserts them. The read path is untouched by both: it clamps the declaration and refuses a non-finite decode at runtime. Read: `fround(fround(fround(i) /
  fround(maxIntegerValue)) * delta)` then `fround(that + min)`, and a decode that is not finite is refused as `NonFiniteFloat`, the holder unwritten, whatever the declaration (STANDARD.md, "The decode must be finite"). Params:
  `delta = fround(max - min)`, `values = fround(delta / resolution)`, clamped
  to `[1, 4294967040]`, `maxIntegerValue = math.ceil(values)`. Each fround of
  a double operation on float32 operands equals the float32 operation (a double
  carries more than 2p+2 bits), so this is exact; and because the product is
  rounded by its own fround call before anything is added, no multiply-add can
  fuse across it.

## (f) LOADING

Restated from the companion Luau port's design notes, THE RUNTIME LAYOUT, the
Security paragraph:

- The unit directory REPLACES the module search path; it is never prepended
  to it. Luau's `require` has no search path: a bare name is refused by the
  interpreter, and a `./` path resolves relative to the requiring FILE, never
  the working directory.
- Every require in this library is `"./serialize_<name>"`, naming a module in
  the same directory: never a bare name, never `../`, never an `@alias` (an
  alias comes from a `.luaurc` the unit does not own). The entry requires
  `"./serialize_stream"` as a literal; a family module requires another family
  as a literal `require("./serialize_<name>")`.
- The ONE non-literal require is the stream's family loader
  (src/serialize_stream.luau, `family`): its path is always `"./serialize_" .. name`, with `name` matched against `^[a-z][a-z0-9_]*$` before require is
  called, so it cannot spell `../` or an alias. It goes through an `any` cast
  because luau-analyze refuses a require it cannot resolve, and a family file
  is absent until its card lands.
- No native modules load: the pinned interpreter has no `package`, `dofile`,
  `loadfile` or `io` and no C module loader. An embedding host (a game engine,
  an application runtime, or a scripting host) resolves `./` against the unit
  directory alone and refuses everything else.
- test/smoke holds it: a shadowing `serialize_stream.luau` planted in the
  working directory, one level above the unit, raises if loaded; the entry
  loads its own, and the control requires the shadow through `../` and sees it
  raise.

## (g) WRITER AND READER

**The writer is STRICT.** It writes exactly the reference's bytes for
the same values. Every write misuse traps (a; IMPLEMENTING.md U9), where
the reference's WriteStream returned a reason or panicked, and latches
nothing. It writes nothing on a trap: every bounds check is of the whole
operation's width before any bit moves (a trapped wide write leaves no
dangling low dword). `serializeString` traps on a payload a reader would
refuse, naming the reason a reader would give, NUL first (`EmbeddedNul`, then
`InvalidUtf8`): a writer is handed well-formed UTF-8 with no zero byte
(STANDARD.md string). serialize.go writes such a payload as given; this port
refuses it, so it can never emit a packet the far side refuses.

**Reads forgive nothing.** Every value has exactly one encoding (STANDARD.md,
Reader Obligations): set padding, an out-of-range value, a non-canonical tier,
a non-finite float, text that is not text and anything after the end (read by
`serializeEnd`) are all refused.

**Security trumps** (STANDARD.md, Reader Obligations and Implementation Law):

- Every refusal STANDARD.md and serialize.go state is made, for its stated
  reason: past the end, a decoded value outside `[min,max]`, an offset outside
  its range, nonzero align padding, an int_relative reconstruction outside
  `[0,2147483647]` or not greater than previous (checked first), an absolute
  tier carrying a difference of 69909 or less (`NonCanonical`), a float or
  double that is not finite, a compressed float decode that is not finite, a
  string with a NUL (scanned over the whole payload BEFORE the encoding is
  checked) or malformed UTF-8 (a hand-written check equal to Go's
  `utf8.Valid`: overlong forms, surrogates D800-DFFF and values past U+10FFFF
  refused; Luau's `utf8.len` is not used, it is not that check), and at the
  end, trailing data before padding.
- Where two rules meet, the order is the standard's: align padding before a
  bytes or string payload's length (`NonzeroPadding`, not `PastEnd`); NUL
  before UTF-8; trailing data before padding; the int_relative domain before
  the canonical rule.
- A length off the wire is checked against the bytes left before anything that
  size is allocated.
- A refused primitive read leaves its holder unwritten: the value is
  checked, then assigned. A read into a caller's buffer (`serializeBytes`)
  leaves the buffer unspecified, as STANDARD.md allows.
- The stream is terminal after a refusal: the latch (a).
- A read never raises (IMPLEMENTING.md U7): hostile bytes refuse with
  their reason, and caller misuse on a read stream (a bad declaration, a
  holder or parameter of the wrong type) refuses `ValueOutOfRange` (a). A
  raise is write or measure misuse only, decided by the caller's own
  arguments, never by data. (BitReader, the primitive under the stream, keeps
  Go's BitReader panics; the stream never lets data reach one.)
- No read goes past the data's end: every read checks `bit_index + n > 8 * bytes` before it loads, so the reader never indexes a buffer past its
  length (Luau would raise there).

## (h) THE FILE LAYOUT

| file | holds | card |
|---|---|---|
| `src/serialize.luau` | the entry: the API table (a) | serialize-luau-design (this card) |
| `src/serialize_stream.luau` | the three streams: latch, terminality, bit accounting, fixed-width read and measure gates, align, object, Continue, Until, the dispatch and the family loader | serialize-luau-design (this card) |
| `src/serialize_bitpacker.luau` | `BitWriter`, `BitReader` | serialize-luau-bitpacker |
| `src/serialize_bits.luau` | bits, bits64, uint8/16/32/64, bool; `bitsRequired`, `bitsRequired64`, zig-zag | serialize-luau-bits |
| `src/serialize_int.luau` | int, int64 | serialize-luau-int |
| `src/serialize_int128.luau` | int128, uint128; `Int128`, `Uint128`, `bitsRequired128` | serialize-luau-int |
| `src/serialize_fixed.luau` | fixed64, fixed128 | serialize-luau-fixed |
| `src/serialize_int_relative.luau` | int_relative | serialize-luau-int-relative |
| `src/serialize_float.luau` | float, double; `fround` and the float32 surgery | serialize-luau-float |
| `src/serialize_compressed_float.luau` | compressed_float, precomputed; `compressedFloatParams` | serialize-luau-compressed-float |
| `src/serialize_bytes.luau` | bytes, string | serialize-luau-strings |

Each card adds its tests in its own `test/<name>/` (one directory per card)
and any make target in its own `make/<card>.mk`; no two cards edit one file.
Every family module is `--!strict`, returns a frozen table, cites the
STANDARD.md section (and this page's section) from each function that
implements a rule, and requires only `"./serialize_<name>"` literals of the
families it names below.

### What the stream gives a family arm

An arm receives the stream object `s` and uses only these (all implemented in
src/serialize_stream.luau):

| primitive | stream | what |
|---|---|---|
| `s:_latched(): boolean` | all | an error is latched |
| `s:_fail(kind): false` | read | latch kind (first sticks), return false; on a write or a measure it traps, as write misuse never latches (U9) |
| `s:_misuse(message): false` | all | caller misuse: refuse `ValueOutOfRange` on a read (U7), trap with `message` on a write or a measure (U9) |
| `s:_available(): number` | all | bits left: `8*len - bit_index` (measure: `math.huge`) |
| `s:_alignBits(): number` | all | `(8 - bit_index % 8) % 8` |
| `s:_writeBits(value: number, bits)` | write, measure | bits in [1,32], value masked, already checked (a measure counts them) |
| `s:_writeBits64(value: integer, bits)` | write, measure | bits in [1,64], value masked, already checked; low 32 first (a measure counts them) |
| `s:_writeBytes(src: buffer, offset, count)` | write | an aligned run, already checked |
| `s:_readBits(bits): number` | read | bits in [1,32], already checked |
| `s:_readBits64(bits): integer` | read | bits in [1,64], already checked; low 32 first |
| `s:_readBytes(dst: buffer, offset, count)` | read | an aligned run, already checked |
| `s:_measure(bits): boolean` | measure | add bits; false when latched |
| `s:serializeX(...)` | all | an arm may call the stream's own methods (int_relative's bool and int, string's int and align), exactly as serialize.go does |

### The arms each family exports

For a DISPATCHED method the stream calls `family.write<X>(s, ...)`,
`family.read<X>(s, ...)` or `family.measure<X>(s, ...)` with the method's own
arguments, and returns what the arm returns. The arm does the whole operation
in serialize.go's order: misuse first (a trap on write and measure, a
`ValueOutOfRange` refusal on read), refuse on a latched stream, the refusals
(read only), the bounds check of the whole width (a trap on write), then the
bits; a read assigns its holder last.

| family | dispatched arms |
|---|---|
| bits | `writeBits(s, h, bits)`, `readBits`, `measureBits`; `writeBits64(s, h, bits)`, `readBits64`, `measureBits64` |
| int | `writeInt(s, h, min, max)`, `readInt`, `measureInt`; `writeInt64(s, h, min, max)`, `readInt64`, `measureInt64` |
| int128 | `writeInt128(s, h, min, max)`, `readInt128`, `measureInt128` |
| fixed | `writeFixed64(s, h, integerBits, fractionBits, min, max)`, `readFixed64`, `measureFixed64`; the same for `Fixed128` |
| int_relative | `writeIntRelative(s, previous, h)`, `readIntRelative`, `measureIntRelative` |
| compressed_float | `writeCompressedFloat(s, h, min, max, resolution)`, `readCompressedFloat`, `measureCompressedFloat`; `writeCompressedFloatPrecomputed(s, h, maxIntegerValue, bits, delta, min)`, `readCompressedFloatPrecomputed`, `measureCompressedFloatPrecomputed` |
| bytes | `writeBytes(s, data)`, `readBytes`, `measureBytes`; `writeString(s, h, bufferSize)`, `readString`, `measureString` |

For a FIXED-WIDTH method (no parameters, its width the operation's own) the
split is different. The WRITE arm is the family's, whole:
`family.write<X>(s, h)`. The READ gate is the stream's: refuse when latched,
refuse past the end with `PastEnd`, and only then call `family.read<X>(s, h)`,
which reads exactly the width with `_readBits`/`_readBits64`, stores the
value and returns true. The MEASURE arm is the family's WRITE arm, run over
the measure's counting `_writeBits`/`_writeBits64`, so a measure makes
exactly the write's checks (IMPLEMENTING.md U6); the family exports no
fixed-width measure arm.

| method | family | arms | width |
|---|---|---|---|
| `serializeBool` | bits | `writeBool`, `readBool` | 1 |
| `serializeUint8`, `16`, `32` | bits | `writeUint8`, `readUint8`, ... | 8, 16, 32 |
| `serializeUint64` | bits | `writeUint64`, `readUint64` | 64 |
| `serializeFloat` | float | `writeFloat`, `readFloat` | 32 |
| `serializeDouble` | float | `writeDouble`, `readDouble` | 64 |
| `serializeUint128` | int128 | `writeUint128`, `readUint128` | 128 |

The stream itself implements `serializeAlign`, `serializeEnd`,
`serializeObject`, `Continue` and `Until`; no family is needed for them.

### The other exports

| family | exports beside the arms |
|---|---|
| bitpacker | `BitWriter`: `new(buffer)`, `reset(buffer)`, `writeBits(value, bits)` (masks, like Go), `writeAlign()`, `writeBytes(data, offset?, count?)`, `flushBits()`, `alignBits()`, `bitsWritten()`, `bitsAvailable()`, `bytesWritten()`, `data()`; `BitReader`: `new(data)`, `reset(data)`, `wouldReadPastEnd(bits)`, `readBits(bits)`, `readAlign()`, `readBytes(data, offset?, count?)`, `alignBits()`, `bitsRead()`, `bitsRemaining()`. Misuse (bits outside [1,32], past the end, unaligned bytes) raises with serialize.go's panic text, as Go's do. `offset` and `count` extend Go's `[]byte` because a buffer has no slices; omitted they are 0 and the buffer's length. The stream calls `new`, `writeBits`, `writeBytes`, `flushBits`, `readBits` and `readBytes` only. |
| bits | `bitsRequired(min, max)` (numbers, the unsigned domain), `bitsRequired64(min, max)` (integers), `signedToUnsigned(n)`, `unsignedToSigned(n)` |
| int128 | `Int128`, `Uint128` (a), `bitsRequired128(min, max)` |
| float | `fround(x)`, `f32bits(x): number` and `f32frombits(u: number): number` ((e)), `floatBitsAreFinite(u: number): boolean` |
| compressed_float | `compressedFloatParams(min, max, resolution): (maxIntegerValue, bits, delta)` |

### Dependencies between families

A literal require of an absent file fails luau-analyze, so a family that
requires another depends on that card: compressed_float requires bits and
float, and fixed requires bits (`bitsRequired64`) and int128 (the Uint128 pair
arithmetic). int, int128, bits and int_relative require no family module: int
carries `bitsRequired`/`bitsRequired64` inline, int128 its own pair arithmetic
and `bitsRequired128`, and bits defines its helpers directly. float,
compressed_float and bytes require stream. Every family's tests need bitpacker at run time (the stream
packs through it), so every family card depends on serialize-luau-bitpacker.

## (i) THE RUNNER

- `make dist-luau` fetches the luau-lang release `luau-ubuntu.zip`
  (https://github.com/luau-lang/luau/releases/download/0.741/luau-ubuntu.zip),
  REFUSES by name any archive whose sha256 is not
  `134dc762ad26232af83e43f98dec03ff6030dd3a4452f9408b9d50ccea025503`, before
  anything is unpacked, and unpacks it into `dist/luau-0.741/` (`luau`,
  `luau-analyze`, `luau-ast`, `luau-compile`). dist/ and build/ are gitignored.
  It is setup, run once, never from a test.
- `$LUAU` overrides the interpreter and `$LUAU_ANALYZE` the analyzer;
  `make toolchain-luau` refuses by name a pin that does not resolve.
- `make test` runs `luau-analyze` over `src/*.luau` (every src file is
  `--!strict`) and fails on any error, then runs every `test/*/`;
  `make test T=<name>` runs `test/<name>/` only.
- The `luau` CLI has no `io`, so the runner is a host shim,
  `tools/luaurun` (Go, standard library only, its own go.mod). For each
  `test/<name>/` it builds `build/run/<name>/`: the working directory the
  interpreter runs in, holding every file of `test/<name>/plant/` (planted one
  level above the unit, for the loading tests) and the unit `src/`, which holds
  a copy of `src/*.luau`, the `.luau` files of `test/<name>/`, `inputs.luau`
  (every `conformance/*.txt` as a string, keyed by base name:
  `require("./inputs").bool` is conformance/bool.txt) and the driver
  `_luaurun.luau`. It runs the pinned interpreter there and passes its stdout
  through.
- A test file is `test/<name>/<x>_test.luau`, `--!strict`, returning a table
  of functions named `Test<Name>`; a test fails by raising. The driver runs
  each in sorted order and prints `RUN Test<Name>`, then `--- PASS Test<Name>` or `--- FAIL Test<Name>` with the raise indented below. The
  runner exits nonzero on a FAIL, on an interpreter that exits nonzero, on a
  directory that runs no test, and on a missing or empty `test/<name>/`,
  naming it (`FAIL test/nosuch/ is missing`): never a skip. Its last line is
  `ok N test directories` or `FAIL k of N test directories`.
- Tests use no real time, no sockets, no network and no outside services; a
  test clock, where one is ever needed, is an argument starting at 1000.0.
- Conformance: test/conformance reads the vectors from `inputs.luau` and
  checks every record, byte for byte and refusal for refusal, against this
  library (STANDARD.md, The vector format, What a runner checks): a refused
  vector must state a reason from the closed list (else the vector is
  malformed and the run red) and must refuse for exactly that reason, the
  stream's FIRST; a `writer_input` record hands the writer that float32 and
  requires the record's bytes; names are unique across the corpus. Each
  record runs on its own and every failing record is reported by name.
- THE NEGATIVE CONTROLS: `make controls` (`tools/luaurun -controls`) runs every
  control of `tools/controls/controls.tsv`, all 19 the reference names. Each
  builds the conformance unit with ONE refusal rule deleted from a copy of the
  source (each needle must occur exactly once, else the control is red; a rule
  kept in several places, the ranged offset and its reconstruction in
  serialize_int, int_relative's bounded tiers and the string length, is
  deleted from each) and requires the corpus run to fail EXACTLY the vectors
  of `conformance-controls/<name>.expected`; `unknown-operation` instead adds
  `conformance-controls/unknown-operation.txt` to the corpus, whose one vector
  must fail.
- A vector with a key the runner does not know, a refusal with no reason or a
  reason off the list, or no expect line is malformed, and the run is red. A
  refused read's destination starts at a marker no reader would write, and
  the read after a refusal must fail, consume no bits and write nothing.
