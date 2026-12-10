import std/options

import ../buildmode
import ../sfnt

type
  GlyphDigest* = object
    ## Conservative summary of glyph IDs. Disjoint masks prove a miss.
    words: array[3, uint64]

  InputFilter* = object
    ## First-glyph coverage of one parsed lookup. A default value accepts all.
    built: bool
    first, last: uint32
    digest: GlyphDigest
    bits: seq[uint64]

  CoverageRange* = tuple[first, last, index: uint32]
    ## One coverage range with its starting index.

  Coverage* = object ## Glyph coverage set.
    glyphs*: seq[uint32]
    ## Sorted glyph list for formats 1 and 3.
    ranges*: seq[CoverageRange]
    ## Sorted ranges for formats 2 and 4.
    present*: bool ## False for the empty sentinel.

  ClassRange* = tuple[first, last, classId: uint32] ## One class definition range.

  ClassDef* = object ## Glyph class assignment.
    start*: uint32
    ## First glyph id for the values list.
    classes*: seq[uint32]
    ## Per glyph classes for formats 1 and 3.
    ranges*: seq[ClassRange]
    ## Class ranges for formats 2 and 4.
    isNone*: bool ## True for the empty sentinel.

const DigestShifts = [4, 0, 6]

when uncheckedShaping:
  # Wrapping signed overflow, not C undefined behavior, in position math.
  {.localPassC: "-fwrapv".}
  {.push checks: off.}
func addGlyph*(d: var GlyphDigest, gid: uint32) {.inline.} =
  for i, shift in DigestShifts:
    let bit = (gid shr shift) and 63
    d.words[i] = d.words[i] or (1'u64 shl bit)
when uncheckedShaping:
  {.pop.}

func addGlyphRange*(d: var GlyphDigest, first, last: uint32) =
  ## Adds an inclusive range in constant time, including wide glyph IDs.
  if first > last:
    return
  if first == last:
    d.addGlyph(first)
    return
  for i, shift in DigestShifts:
    let a = first shr shift
    let b = last shr shift
    if b - a >= 63:
      d.words[i] = high(uint64)
    else:
      let lo = a and 63
      let hi = b and 63
      let left = high(uint64) shl lo
      let right = high(uint64) shr (63 - hi)
      let bits =
        if lo <= hi:
          left and right
        else:
          left or right
      d.words[i] = d.words[i] or bits

when uncheckedShaping:
  {.push checks: off.}
func mayHave*(d: GlyphDigest, gid: uint32): bool {.inline.} =
  ## False only when `gid` was never added.
  for i, shift in DigestShifts:
    if (d.words[i] and (1'u64 shl ((gid shr shift) and 63))) == 0:
      return false
  true
when uncheckedShaping:
  {.pop.}

when uncheckedShaping:
  {.push checks: off.}
func mayIntersect*(a, b: GlyphDigest): bool {.inline.} =
  for i in 0 ..< DigestShifts.len:
    if (a.words[i] and b.words[i]) == 0:
      return false
  true
when uncheckedShaping:
  {.pop.}

func addGlyphs*(d: var GlyphDigest, other: GlyphDigest) {.inline.} =
  ## Adds every glyph summarized by another digest.
  for i in 0 ..< DigestShifts.len:
    d.words[i] = d.words[i] or other.words[i]

iterator coverageRanges(c: Coverage): tuple[first, last: uint32] =
  if c.present:
    for gid in c.glyphs:
      yield (gid, gid)
    for r in c.ranges:
      if r.first <= r.last:
        yield (r.first, r.last)

proc buildInputFilter*[L](lookup: L): InputFilter =
  ## Summarizes the first-glyph coverages of a lookup; `L` provides a
  ## `firstCoverages` iterator.
  mixin firstCoverages
  result.built = true
  result.first = high(uint32)
  var count = 0'u64
  for coverage in lookup.firstCoverages:
    for first, last in coverage.coverageRanges:
      result.first = min(result.first, first)
      result.last = max(result.last, last)
      count += uint64(last) - first + 1
      result.digest.addGlyphRange(first, last)
  if count == 0:
    return
  let span = uint64(result.last) - result.first + 1
  # Cap exact sets at 512 bytes per lookup. Wider coverages fall back to
  # the digest for per-glyph rejection.
  if span > 4096:
    return
  result.bits = newSeq[uint64](int((span + 63) div 64))
  for coverage in lookup.firstCoverages:
    for first, last in coverage.coverageRanges:
      let lo = first - result.first
      let hi = last - result.first
      for word in lo shr 6 .. hi shr 6:
        var bits = high(uint64)
        if word == lo shr 6:
          bits = bits shl (lo and 63)
        if word == hi shr 6:
          bits = bits and (high(uint64) shr (63 - (hi and 63)))
        result.bits[word] = result.bits[word] or bits

let unfilteredInput* = InputFilter()
  ## Accepts every glyph; used for lookups without a cached filter.

when uncheckedShaping:
  {.push checks: off.}
func mayCover*(filter: InputFilter, gid: uint32): bool {.inline.} =
  ## False only when no first-glyph coverage can contain `gid`.
  if not filter.built:
    return true
  if gid < filter.first or gid > filter.last:
    return false
  if filter.bits.len == 0:
    return filter.digest.mayHave(gid)
  let offset = gid - filter.first
  (filter.bits[offset shr 6] and (1'u64 shl (offset and 63))) != 0
when uncheckedShaping:
  {.pop.}

func mayCover*(filter: InputFilter, glyphs: GlyphDigest): bool {.inline.} =
  ## False only when no glyph in the digest can start a match.
  not filter.built or filter.digest.mayIntersect(glyphs)

proc noCoverage*(): Coverage {.inline.} =
  ## Returns the empty coverage sentinel.
  Coverage(glyphs: @[], ranges: @[], present: false)

proc noClassDef*(): ClassDef {.inline.} =
  ## Returns the empty class definition sentinel.
  ClassDef(start: 0u32, classes: @[], ranges: @[], isNone: true)

const MaxFlatClassSpan = 4096
  ## Range class definitions spanning at most this many glyphs also get
  ## a direct per-glyph table, turning `classOf` into one array read.

proc rangeClassDef(ranges: sink seq[ClassRange]): ClassDef =
  # Range-based class definition, flattened when the span is small.
  result = ClassDef(start: 0u32, classes: @[], ranges: ranges, isNone: false)
  var first = high(uint32)
  var last = 0u32
  for r in result.ranges:
    if r.first <= r.last:
      first = min(first, r.first)
      last = max(last, r.last)
  if first > last or last - first >= MaxFlatClassSpan:
    return
  var classes = newSeq[uint32](int(last - first) + 1)
  # Fill in reverse so the first matching range wins on overlaps.
  for k in countdown(result.ranges.high, 0):
    let r = result.ranges[k]
    if r.first <= r.last:
      for g in r.first .. r.last:
        classes[int(g - first)] = r.classId
  result.start = first
  result.classes = move(classes)

proc parseClassDef*(bytes: openArray[uint8], off: int): ClassDef =
  ## Parses formats 1 to 4, yielding empty on malformed input.
  if off <= 0 or off + 2 > bytes.len:
    return noClassDef()
  let format = readU16(bytes, off)
  if format == 1u16:
    if off + 6 > bytes.len:
      return noClassDef()
    let start = uint32(readU16(bytes, off + 2))
    let count = int(readU16(bytes, off + 4))
    if off + 6 + count * 2 > bytes.len:
      return noClassDef()
    var cls = newSeq[uint32](count)
    for i in 0 ..< count:
      cls[i] = uint32(readU16(bytes, off + 6 + i * 2))
    ClassDef(start: start, classes: cls, ranges: @[], isNone: false)
  elif format == 2u16:
    if off + 4 > bytes.len:
      return noClassDef()
    let rangeCount = int(readU16(bytes, off + 2))
    if off + 4 + rangeCount * 6 > bytes.len:
      return noClassDef()
    var ranges = newSeq[ClassRange](rangeCount)
    for i in 0 ..< rangeCount:
      let base = off + 4 + i * 6
      ranges[i] = (
        uint32(readU16(bytes, base)),
        uint32(readU16(bytes, base + 2)),
        uint32(readU16(bytes, base + 4)),
      )
    rangeClassDef(ranges)
  elif format == 3u16:
    # 24-bit glyphs and classes: start u24, count u24, classes u24[].
    if off + 8 > bytes.len:
      return noClassDef()
    let start = readU24(bytes, off + 2)
    let count = int(readU24(bytes, off + 5))
    if count < 0 or off + 8 + count * 3 > bytes.len:
      return noClassDef()
    var cls = newSeq[uint32](count)
    for i in 0 ..< count:
      cls[i] = readU24(bytes, off + 8 + i * 3)
    ClassDef(start: start, classes: cls, ranges: @[], isNone: false)
  elif format == 4u16:
    # 24-bit ranges with 16-bit classes.
    if off + 5 > bytes.len:
      return noClassDef()
    let rangeCount = int(readU24(bytes, off + 2))
    if rangeCount < 0 or off + 5 + rangeCount * 8 > bytes.len:
      return noClassDef()
    var ranges = newSeq[ClassRange](rangeCount)
    for i in 0 ..< rangeCount:
      let base = off + 5 + i * 8
      ranges[i] = (
        readU24(bytes, base), readU24(bytes, base + 3), uint32(readU16(bytes, base + 6))
      )
    rangeClassDef(ranges)
  else:
    noClassDef()

when uncheckedShaping:
  {.push checks: off.}
proc classOf*(c: ClassDef, gid: uint32): uint32 =
  ## Looks up the class, defaulting to zero.
  if c.isNone or gid > 0xFFFFFFu32:
    return 0u32
  if c.classes.len > 0 or c.ranges.len == 0:
    if gid < c.start:
      return 0u32
    let idx = int(gid - c.start)
    if idx < 0 or idx >= c.classes.len:
      return 0u32
    return c.classes[idx]
  var lo = 0
  var hi = c.ranges.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    let r = c.ranges[mid]
    if r.last < gid:
      lo = mid + 1
    elif r.first > gid:
      hi = mid
    else:
      return r.classId
  0u32

when uncheckedShaping:
  {.pop.}

proc parseCoverage*(bytes: openArray[uint8], off: int): Coverage =
  ## Parses formats 1 to 4, yielding empty on malformed input.
  if off < 0 or off + 4 > bytes.len:
    return noCoverage()
  let format = readU16(bytes, off)
  if format == 1u16:
    let count = int(readU16(bytes, off + 2))
    if off + 4 + count * 2 > bytes.len:
      return noCoverage()
    var glyphs = newSeq[uint32](count)
    for i in 0 ..< count:
      glyphs[i] = uint32(readU16(bytes, off + 4 + i * 2))
    Coverage(glyphs: glyphs, ranges: @[], present: true)
  elif format == 2u16:
    let count = int(readU16(bytes, off + 2))
    if off + 4 + count * 6 > bytes.len:
      return noCoverage()
    var ranges = newSeq[CoverageRange](count)
    for i in 0 ..< count:
      let base = off + 4 + i * 6
      ranges[i] = (
        uint32(readU16(bytes, base)),
        uint32(readU16(bytes, base + 2)),
        uint32(readU16(bytes, base + 4)),
      )
    Coverage(glyphs: @[], ranges: ranges, present: true)
  elif format == 3u16:
    if off + 5 > bytes.len:
      return noCoverage()
    let count = int(readU24(bytes, off + 2))
    if count < 0 or off + 5 + count * 3 > bytes.len:
      return noCoverage()
    var glyphs = newSeq[uint32](count)
    for i in 0 ..< count:
      glyphs[i] = readU24(bytes, off + 5 + i * 3)
    Coverage(glyphs: glyphs, ranges: @[], present: true)
  elif format == 4u16:
    if off + 5 > bytes.len:
      return noCoverage()
    let count = int(readU24(bytes, off + 2))
    if count < 0 or off + 5 + count * 9 > bytes.len:
      return noCoverage()
    var ranges = newSeq[CoverageRange](count)
    for i in 0 ..< count:
      let base = off + 5 + i * 9
      ranges[i] =
        (readU24(bytes, base), readU24(bytes, base + 3), readU24(bytes, base + 6))
    Coverage(glyphs: @[], ranges: ranges, present: true)
  else:
    noCoverage()

when uncheckedShaping:
  {.push checks: off.}
proc coverageIndexRaw*(c: Coverage, gid: uint32): int =
  ## Hot-path coverage lookup without Option overhead.
  ## Returns coverage index, or -1 on miss.
  if not c.present or gid > 0xFFFFFFu32:
    return -1
  if c.glyphs.len > 0 or c.ranges.len == 0:
    var lo = 0
    var hi = c.glyphs.len
    while lo < hi:
      let mid = (lo + hi) shr 1
      if c.glyphs[mid] < gid:
        lo = mid + 1
      elif c.glyphs[mid] > gid:
        hi = mid
      else:
        return mid
    return -1
  var lo = 0
  var hi = c.ranges.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    let r = c.ranges[mid]
    if r.last < gid:
      lo = mid + 1
    elif r.first > gid:
      hi = mid
    else:
      return int(r.index + (gid - r.first))
  -1

when uncheckedShaping:
  {.pop.}

proc coverageIndex*(c: Coverage, gid: uint32): Option[uint32] =
  ## Coverage index, none on miss.
  let idx = c.coverageIndexRaw(gid)
  if idx < 0:
    none(uint32)
  else:
    some(uint32(idx))

when uncheckedShaping:
  {.push checks: off.}
proc covers*(c: Coverage, gid: uint32): bool {.inline.} =
  ## True when the glyph is covered.
  c.coverageIndexRaw(gid) >= 0

when uncheckedShaping:
  {.pop.}
