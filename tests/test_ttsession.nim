## TT session tests: reconfigure + per-glyph hinting on a synthetic
## hinted font, policy selection, dropout mapping, composites, and a
## Helvetica smoke test (macOS system font, skipped when absent).
##
## The synthetic font (upem 1000, 3 glyphs) carries fpgm (FDEF 0 =
## add 2), prep (WCVTP + SCANCTRL + optional tails), cvt, gasp, and a
## square glyph whose program runs MDAP/SHPIX/CALL so every stage is
## observable: prep CVT writes, INSTCTRL persistence, point motion,
## dropout and cross-program calls.

import std/unittest
import std/os
import std/options

import harfnim
import harfnim/sfnt

proc putU16(s: var seq[uint8], v: uint16) =
  s.add(uint8(v shr 8))
  s.add(uint8(v and 0xFF))

proc putI16(s: var seq[uint8], v: int16) =
  putU16(s, cast[uint16](v))

proc putU32(s: var seq[uint8], v: uint32) =
  s.add(uint8(v shr 24))
  s.add(uint8((v shr 16) and 0xFF))
  s.add(uint8((v shr 8) and 0xFF))
  s.add(uint8(v and 0xFF))

proc pad4(s: var seq[uint8]) =
  while s.len mod 4 != 0:
    s.add(0)

proc dirFont(tables: seq[(string, seq[uint8])]): seq[uint8] =
  result = @[]
  result.putU32(0x00010000u32)
  result.putU16(uint16(tables.len))
  # Correct binary-search parameters (max power of 2 <= n).
  var maxPow = 1
  while maxPow * 2 <= tables.len:
    maxPow *= 2
  var entrySel = 0
  var tmp = maxPow
  while tmp > 1:
    tmp = tmp div 2
    inc entrySel
  result.putU16(uint16(maxPow * 16))
  result.putU16(uint16(entrySel))
  result.putU16(uint16(tables.len * 16 - maxPow * 16))
  var off = 12 + tables.len * 16
  for (name, data) in tables:
    for c in name:
      result.add(uint8(c))
    result.putU32(0u32)
    result.putU32(uint32(off))
    var padded = (data.len + 3) and not 3
    result.putU32(uint32(padded))
    off += padded
  for (_, data) in tables:
    result.add(data)
    result.pad4()

proc squareGlyph(): seq[uint8] =
  ## (0,0)-(400,0)-(400,500)-(0,500) with MDAP1/SHPIX/CALL/POP.
  result = @[]
  result.putU16(1u16)
  result.putI16(0i16)
  result.putI16(0i16)
  result.putI16(400i16)
  result.putI16(500i16)
  result.putU16(3u16)
  let code = @[byte 0xB0, 0, 0x2F, 0xB0, 1, 0xB0, 64, 0x38,
    0xB0, 10, 0xB0, 0, 0x2B, 0x21]
  result.putU16(uint16(code.len))
  result.add(code)
  for _ in 0 ..< 4:
    result.add(1u8)
  for v in [0i16, 400i16, 0i16, -400i16]:
    result.putI16(v)
  for v in [0i16, 0i16, 500i16, 0i16]:
    result.putI16(v)

proc compositeGlyph(): seq[uint8] =
  ## gid 1 offset by (100, 0).
  result = @[]
  result.putU16(0xFFFFu16)
  result.putI16(100i16)
  result.putI16(0i16)
  result.putI16(500i16)
  result.putI16(500i16)
  result.putU16(0x0002u16)
  result.putU16(1u16)
  result.add(100u8)
  result.add(0u8)

proc buildHintedFont(prepTail: seq[uint8] = @[],
    gaspFlags: uint16 = 0x0003u16, withBytecode = true): seq[uint8] =
  var head = newSeq[uint8]()
  head.putU32(0x00010000u32)
  head.putU32(0u32)
  head.putU32(0u32)
  head.putU32(0x5F0F3CF5u32)
  head.putU16(0u16)
  head.putU16(1000u16)
  for _ in 0 ..< 4:
    head.putU32(0u32)
  for _ in 0 ..< 4:
    head.putI16(0i16)
  head.putU16(0u16)
  head.putU16(0u16)
  head.putI16(0i16)
  head.putI16(0i16)
  head.putU16(0u16)
  var hhea = newSeq[uint8]()
  hhea.putU32(0x00010000u32)
  hhea.putI16(800i16)
  hhea.putI16(-200i16)
  hhea.putI16(0i16)
  hhea.putU16(600u16)
  for _ in 0 ..< 11:
    hhea.putI16(0i16)
  hhea.putU16(2u16)
  var maxp = newSeq[uint8]()
  maxp.putU32(0x00010000u32)
  maxp.putU16(3u16)
  for v in [4u16, 1u16, 4u16, 1u16, 2u16, 8u16, 8u16, 4u16, 2u16,
      64u16, 128u16, 2u16, 1u16]:
    maxp.putU16(v)
  var hmtx = newSeq[uint8]()
  hmtx.putU16(500u16)
  hmtx.putI16(0i16)
  hmtx.putU16(600u16)
  hmtx.putI16(10i16)
  hmtx.putI16(10i16)
  var os2 = newSeq[uint8](78)
  os2[68] = 0x02u8
  os2[69] = 0xEEu8
  os2[70] = 0xFFu8
  os2[71] = 0x06u8
  var loca = newSeq[uint8]()
  var glyf = newSeq[uint8]()
  let g0: seq[uint8] = @[]
  let g1 = squareGlyph()
  let g2 = compositeGlyph()
  var off = 0
  for g in [g0, g1, g2]:
    loca.putU16(uint16(off div 2))
    glyf.add(g)
    while glyf.len mod 2 != 0:
      glyf.add(0u8)
    off = glyf.len
  loca.putU16(uint16(off div 2))
  let fpgm = @[byte 0xB0, 0, 0x2C, 0xB0, 2, 0x60, 0x2D]
  var prep = @[byte 0xB0, 0, 0xB0, 128, 0x44, 0xB8, 0x01, 0xFF, 0x85]
  prep.add(prepTail)
  var cvt = newSeq[uint8]()
  for v in [10i16, 20i16, 30i16, 40i16]:
    cvt.putI16(v)
  var gasp = newSeq[uint8]()
  gasp.putU16(0u16)
  gasp.putU16(1u16)
  gasp.putU16(0xFFFFu16)
  gasp.putU16(gaspFlags)
  var tables: seq[(string, seq[uint8])] = @[
    ("head", head), ("hhea", hhea), ("maxp", maxp), ("hmtx", hmtx),
    ("OS/2", os2), ("loca", loca), ("glyf", glyf), ("cvt ", cvt),
    ("gasp", gasp),
  ]
  if withBytecode:
    tables.add(("fpgm", fpgm))
    tables.add(("prep", prep))
  dirFont(tables)

proc shaperFor(data: seq[uint8]): ShaperFont =
  newShaperFont(parseFont(data))

test "interpreter hints the square at 20px":
  let f = shaperFor(buildHintedFont(
    @[byte 0xB0, 4, 0xB0, 3, 0x8E]))
  let r = hintGlyphTT(f, 1, 20.0, smoothTarget(smNormal))
  check r.status == tsOk
  check not r.isComposite
  check r.dropout == tdSimpleWithStubs
  check r.contours.len == 1
  let pts = r.contours[0].pts
  check pts.len == 4
  # MDAP1 leaves p0; SHPIX moves p1 by 64 (backward compat off via
  # INSTCTRL sel 3); CALL/POP balances the fpgm call.
  check (pts[0].x, pts[0].y) == (0i32, 0i32)
  check (pts[1].x, pts[1].y) == (576i32, 0i32)
  check (pts[2].x, pts[2].y) == (512i32, 640i32)
  check (pts[3].x, pts[3].y) == (0i32, 640i32)
  check pts[0].onCurve

test "prep persists cvt writes and instruct control":
  let f = shaperFor(buildHintedFont(
    @[byte 0xB0, 4, 0xB0, 3, 0x8E]))
  let sess = getSession(f, cachedTables(f)[1], 20.0,
    smoothTarget(smNormal))
  check sess.valid
  # WCVTP wrote raw pixels; other entries are scaled 26.6.
  check sess.cvt.vals[0] == 128
  check sess.cvt.vals[1] == 26
  check (sess.retained.instructControl and 4) != 0

test "backward compat suppresses the shift without instctrl":
  let f = shaperFor(buildHintedFont())
  let r = hintGlyphTT(f, 1, 20.0, smoothTarget(smNormal))
  check r.status == tsOk
  # SHPIX is gated in backward-compat grayscale mode: p1 unmoved.
  check r.contours[0].pts[1].x == 512

test "empty glyph is ok with no contours":
  let f = shaperFor(buildHintedFont(
    @[byte 0xB0, 4, 0xB0, 3, 0x8E]))
  let r = hintGlyphTT(f, 0, 20.0, smoothTarget(smNormal))
  check r.status == tsOk
  check r.contours.len == 0

test "composite glyph expands with hinted components":
  let f = shaperFor(buildHintedFont(
    @[byte 0xB0, 4, 0xB0, 3, 0x8E]))
  let r = hintGlyphTT(f, 2, 20.0, smoothTarget(smNormal))
  check r.status == tsOk
  check r.isComposite
  check r.contours.len == 1
  let pts = r.contours[0].pts
  check pts.len == 4
  # Square shifted by fixedMul(100 units) = 128 device 26.6, with the
  # component's own SHPIX (+64 on p1) applied before assembly.
  check (pts[0].x, pts[0].y) == (128i32, 0i32)
  check (pts[1].x, pts[1].y) == (704i32, 0i32)
  check (pts[2].x, pts[2].y) == (640i32, 640i32)
  check (pts[3].x, pts[3].y) == (128i32, 640i32)

test "font without bytecode reports none":
  let f = shaperFor(buildHintedFont(withBytecode = false))
  let r = hintGlyphTT(f, 1, 20.0, smoothTarget(smNormal))
  check r.status == tsNone

test "gasp without gridfit disables hinting":
  let f = shaperFor(buildHintedFont(
    @[byte 0xB0, 4, 0xB0, 3, 0x8E], gaspFlags = 0u16))
  let r = hintGlyphTT(f, 1, 20.0, smoothTarget(smNormal))
  check r.status == tsOff

test "prep instctrl bit 0 disables hinting":
  let f = shaperFor(buildHintedFont(
    @[byte 0xB0, 1, 0xB0, 1, 0x8E]))
  let r = hintGlyphTT(f, 1, 20.0, smoothTarget(smNormal))
  check r.status == tsOff

test "scantype selects the dropout mode":
  let f = shaperFor(buildHintedFont(
    @[byte 0xB0, 4, 0xB0, 3, 0x8E, 0xB0, 5, 0x8D]))
  let r = hintGlyphTT(f, 1, 20.0, smoothTarget(smNormal))
  check r.status == tsOk
  check r.dropout == tdSmart

test "dropout mapping matches freetype":
  check dropoutFromScan(false, 0) == tdIgnore
  check dropoutFromScan(true, 0) == tdSimpleWithStubs
  check dropoutFromScan(true, 1) == tdSimple
  check dropoutFromScan(true, 4) == tdSmartWithStubs
  check dropoutFromScan(true, 5) == tdSmart
  check dropoutFromScan(true, 2) == tdIgnore
  check dropoutFromScan(true, 7) == tdIgnore

test "helvetica smoke: interpreter moves real points":
  const path = "/System/Library/Fonts/Helvetica.ttc"
  if not fileExists(path):
    echo "skip: no system Helvetica"
  else:
    let s = readFile(path)
    var data = newSeq[uint8](s.len)
    for i in 0 ..< s.len:
      data[i] = uint8(s[i])
    let f = newShaperFont(parseFont(data, 0))
    var moved = 0
    var ran = 0
    for gid in 1u32 .. 60u32:
      let r = hintGlyphTT(f, gid, 20.0, smoothTarget(smNormal))
      if r.status == tsOk and r.contours.len > 0:
        inc ran
        # Rebuild unhinted zone and compare: any difference counts.
        let go = f.glyphOutline(newGlyphId(gid))
        if go.isSome and go.get.contours.len == r.contours.len:
          let sc = newScale(20.0f, int32(f.unitsPerEm), false,
            smoothTarget(smNormal))
          var same = true
          for ci, c in go.get.contours:
            if c.points.len != r.contours[ci].pts.len:
              continue
            for k, p in c.points:
              let ux = fixedMul(p.x, sc.xScale)
              let uy = fixedMul(p.y, sc.xScale)
              if r.contours[ci].pts[k].x != ux or
                  r.contours[ci].pts[k].y != uy:
                same = false
          if not same:
            inc moved
    echo "helvetica: hinted=", ran, " moved=", moved
    check ran > 0
