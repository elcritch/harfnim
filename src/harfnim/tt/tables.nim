## TrueType bytecode table plumbing (Phase A1).
##
## Decodes the tables a bytecode hinter needs — `maxp` interpreter
## limits, `gasp` grid-fit ranges, raw `fpgm`/`prep` programs and the
## `cvt` — without executing anything. Mirrors the table layer behind
## skrifa `outline/glyf/hint/{program,instance}.rs`. Execution core,
## graphics state and opcodes arrive in later steps; this unit only
## answers "what hinting data does this font carry".

import ../font
import ../tag

type
  MaxpLimits* = object
    ## Interpreter resource limits from `maxp` version 1.0. v0.5 fonts
    ## carry only `numGlyphs`; the rest stay zero (interpreted as
    ## "unknown", never as a hard cap by callers).
    version*: uint32
    numGlyphs*: uint16
    maxPoints*: uint16
    maxContours*: uint16
    maxCompositePoints*: uint16
    maxCompositeContours*: uint16
    maxZones*: uint16
    maxTwilightPoints*: uint16
    maxStorage*: uint16
    maxFunctionDefs*: uint16
    maxInstructionDefs*: uint16
    maxStackElements*: uint16
    maxSizeOfInstructions*: uint16
    maxComponentElements*: uint16
    maxComponentDepth*: uint16

  GaspRange* = object
    ## One `gasp` record: behavior flags apply up to `maxPpem`.
    maxPpem*: uint16
    flags*: uint16

  BytecodeTables* = object
    ## Raw hinting data for one font. Byte slices borrow nothing: they
    ## are copies taken at load so later variation changes cannot alias
    ## mutated program state.
    present*: bool
      ## True when `maxp` parsed (gating everything else).
    limits*: MaxpLimits
    fpgm*: seq[uint8]
    prep*: seq[uint8]
    cvt*: seq[int16]
    gasp*: seq[GaspRange]

const
  gaspDogray* = 0x0001u16
    ## Grayscale/antialiased rendering for the range.
  gaspGridfit* = 0x0002u16
    ## Grid-fitting (hinting) for the range.
  gaspSymmetricGridfit* = 0x0004u16
    ## Symmetric grid-fitting (v1 fonts).
  gaspSymmetricSmoothing* = 0x0008u16
    ## Symmetric smoothing (v1 fonts).

proc rdU16(be: openArray[uint8], off: int): uint16 =
  (uint16(be[off]) shl 8) or uint16(be[off + 1])

proc parseMaxpLimits*(bytes: openArray[uint8]): tuple[ok: bool,
    lim: MaxpLimits] =
  ## Parses a `maxp` table image. Needs 6 bytes for v0.5 (numGlyphs
  ## only) and 32 for v1.0 (full profile).
  if bytes.len < 6:
    return (false, MaxpLimits())
  let version = (uint32(bytes[0]) shl 24) or (uint32(bytes[1]) shl 16) or
    (uint32(bytes[2]) shl 8) or uint32(bytes[3])
  var lim = MaxpLimits(version: version,
    numGlyphs: rdU16(bytes, 4))
  if version == 0x00010000u32:
    if bytes.len < 32:
      return (false, MaxpLimits())
    lim.maxPoints = rdU16(bytes, 6)
    lim.maxContours = rdU16(bytes, 8)
    lim.maxCompositePoints = rdU16(bytes, 10)
    lim.maxCompositeContours = rdU16(bytes, 12)
    lim.maxZones = rdU16(bytes, 14)
    lim.maxTwilightPoints = rdU16(bytes, 16)
    lim.maxStorage = rdU16(bytes, 18)
    lim.maxFunctionDefs = rdU16(bytes, 20)
    lim.maxInstructionDefs = rdU16(bytes, 22)
    lim.maxStackElements = rdU16(bytes, 24)
    lim.maxSizeOfInstructions = rdU16(bytes, 26)
    lim.maxComponentElements = rdU16(bytes, 28)
    lim.maxComponentDepth = rdU16(bytes, 30)
  (true, lim)

proc parseGasp*(bytes: openArray[uint8]): tuple[ok: bool,
    ranges: seq[GaspRange]] =
  ## Parses a `gasp` table image (4-byte header + 4-byte records).
  if bytes.len < 4:
    return (false, @[])
  let n = int(rdU16(bytes, 2))
  if bytes.len < 4 + 4 * n:
    return (false, @[])
  var ranges = newSeq[GaspRange](n)
  for i in 0 ..< n:
    ranges[i] = GaspRange(maxPpem: rdU16(bytes, 4 + 4 * i),
      flags: rdU16(bytes, 4 + 4 * i + 2))
  (true, ranges)

proc parseCvt*(bytes: openArray[uint8]): tuple[ok: bool,
    cvt: seq[int16]] =
  ## Parses a `cvt ` table image into control values (FUnits, big
  ## endian). Odd lengths are malformed.
  if bytes.len mod 2 != 0:
    return (false, @[])
  var cvt = newSeq[int16](bytes.len div 2)
  for i in 0 ..< cvt.len:
    cvt[i] = cast[int16](rdU16(bytes, 2 * i))
  (true, cvt)

proc loadBytecodeTables*(f: ShaperFont): tuple[ok: bool,
    t: BytecodeTables] =
  ## Extracts hinting tables from the font behind `f`. `fpgm`/`prep`
  ## may be absent (CFF or unhinted fonts); `maxp` is required.
  var t = BytecodeTables()
  let mp = f.font.tableData(tagFromStr("maxp").toU32())
  if not mp.ok or mp.len == 0:
    return (false, t)
  let (mok, lim) = parseMaxpLimits(
    f.font.bytes.toOpenArray(mp.offset, mp.offset + mp.len - 1))
  if not mok:
    return (false, t)
  t.present = true
  t.limits = lim
  template grab(tagStr: string, dest: untyped) =
    let d = f.font.tableData(tagFromStr(tagStr).toU32())
    if d.ok and d.len > 0:
      dest = f.font.bytes[d.offset ..< d.offset + d.len]
  grab("fpgm", t.fpgm)
  grab("prep", t.prep)
  let cv = f.font.tableData(tagFromStr("cvt ").toU32())
  if cv.ok and cv.len > 0:
    let (cok, vals) = parseCvt(
      f.font.bytes.toOpenArray(cv.offset, cv.offset + cv.len - 1))
    if cok:
      t.cvt = vals
  let gp = f.font.tableData(tagFromStr("gasp").toU32())
  if gp.ok and gp.len > 0:
    let (gok, ranges) = parseGasp(
      f.font.bytes.toOpenArray(gp.offset, gp.offset + gp.len - 1))
    if gok:
      t.gasp = ranges
  (true, t)

proc preferInterpreter*(t: BytecodeTables): bool =
  ## skrifa `prefer_interpreter` rule: run bytecode when the font
  ## ships a non-empty `fpgm` or `prep`, else fall back to the
  ## automatic hinter (or unhinted paint).
  t.fpgm.len > 0 or t.prep.len > 0

proc gaspBehavior*(t: BytecodeTables, ppem: int): uint16 =
  ## Behavior flags for `ppem` (first range whose maxPpem covers it,
  ## 0xFFFF-terminated per spec). Returns gridfit|dogray when the
  ## font has no `gasp` (FreeType default for missing gasp).
  if t.gasp.len == 0:
    return gaspGridfit or gaspDogray
  for r in t.gasp:
    if ppem <= int(r.maxPpem):
      return r.flags
  gaspGridfit or gaspDogray
