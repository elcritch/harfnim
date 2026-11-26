## TrueType zones (Phase A2).
##
## Ports the data model of skrifa `outline/glyf/hint/zone.rs`: one
## point array holding unscaled, original-scaled and current positions
## plus touch flags, with four FreeType phantom points appended after
## the outline points. Contours are end-point indices; phantoms sit
## outside all contours at indices n..n+3.
##
## Units: ux/uy are font units; x/y/ox/oy are 26.6 device pixels.

import ./errors
import ./fixed
import ./graphics
import ../autohint/types
import ../draw

const
  phantomCount* = 4
  zpTwilight* = 0
  zpGlyph* = 1

type
  TtPoint* = object
    ux*, uy*: int32
      ## Unscaled font units.
    x*, y*: int32
      ## Current 26.6 position (hinted by the A3 engine).
    ox*, oy*: int32
      ## Original scaled 26.6 position (pre-instruction).
    onCurve*: bool
    touchX*, touchY*: bool

  TtZone* = object
    pts*: seq[TtPoint]
    contours*: seq[int]
      ## Inclusive end-point index per contour (phantoms excluded).

proc pointCount*(z: TtZone): int = z.pts.len

proc contourStart*(z: TtZone, ci: int): int =
  if ci <= 0: 0 else: z.contours[ci - 1] + 1

proc contourEnd*(z: TtZone, ci: int): int =
  z.contours[ci]

proc checkPoint*(z: TtZone, ix: int) =
  if ix < 0 or ix >= z.pts.len:
    var e = newException(TtError, "point index out of range")
    e.kind = teInvalidPointIndex
    raise e

proc touch*(z: var TtZone, ix: int, axis: TtAxis) =
  z.checkPoint(ix)
  case axis
  of axX: z.pts[ix].touchX = true
  of axY: z.pts[ix].touchY = true
  of axBoth:
    z.pts[ix].touchX = true
    z.pts[ix].touchY = true

proc untouch*(z: var TtZone, ix: int, axis: TtAxis) =
  z.checkPoint(ix)
  case axis
  of axX: z.pts[ix].touchX = false
  of axY: z.pts[ix].touchY = false
  of axBoth:
    z.pts[ix].touchX = false
    z.pts[ix].touchY = false

proc isTouched*(z: TtZone, ix: int, axis: TtAxis): bool =
  z.checkPoint(ix)
  case axis
  of axX: z.pts[ix].touchX
  of axY: z.pts[ix].touchY
  of axBoth: z.pts[ix].touchX or z.pts[ix].touchY

proc buildZone*(glyph: GlyphOutline, xScale, yScale: int32,
    lsb, advance, tsb, vadvance: int32): TtZone =
  ## Scales an outline into a glyph zone and appends the four FreeType
  ## phantom points (unscaled: pp0=(xMin-lsb,0), pp1=(pp0.x+advance,0),
  ## pp2=(0,yMax+tsb), pp3=(0,pp2.y-vadvance)).
  result = TtZone()
  var xMin, yMax = 0i32
  var first = true
  for c in glyph.contours:
    for p in c.points:
      if first:
        xMin = p.x
        yMax = p.y
        first = false
      else:
        xMin = min(xMin, p.x)
        yMax = max(yMax, p.y)
  for c in glyph.contours:
    for p in c.points:
      let x = fixedMul(p.x, xScale)
      let y = fixedMul(p.y, yScale)
      result.pts.add(TtPoint(ux: p.x, uy: p.y, x: x, y: y,
        ox: x, oy: y, onCurve: p.onCurve))
    result.contours.add(result.pts.len - 1)
  if first:
    xMin = 0
    yMax = 0
  let phUX = [xMin - lsb, xMin - lsb + advance, 0i32, 0i32]
  let phUY = [0i32, 0i32, yMax + tsb, yMax + tsb - vadvance]
  for i in 0 ..< phantomCount:
    let x = fixedMul(phUX[i], xScale)
    let y = fixedMul(phUY[i], yScale)
    # Current points round to whole pixels (mirrors skrifa's scaler,
    # which rounds phantoms before hinting); originals keep fractions.
    result.pts.add(TtPoint(ux: phUX[i], uy: phUY[i], x: ttRound(x),
      y: ttRound(y), ox: x, oy: y, onCurve: false))

proc flipOnCurve*(z: var TtZone, ix: int) =
  ## Toggles the on-curve flag (FLIPPT[] core).
  z.checkPoint(ix)
  z.pts[ix].onCurve = not z.pts[ix].onCurve

proc setOnCurve*(z: var TtZone, lo, hi: int, on: bool) =
  ## Sets the on-curve flag over the half-open range [lo..hi)
  ## (FLIPRGON/FLIPRGOFF core; hi is exclusive, matching the engine's
  ## `high+1` call convention).
  if lo < 0 or hi < lo or hi > z.pts.len:
    var e = newException(TtError, "point range out of bounds")
    e.kind = teInvalidPointRange
    raise e
  for i in lo ..< hi:
    z.pts[i].onCurve = on

proc iupShift*(z: var TtZone, axis: TtAxis, p1, p2, rf: int) =
  ## Shifts points in [p1..p2] by the ref point's delta, skipping the
  ## ref itself (ports skrifa `iup_shift`, including the out-of-order
  ## guard).
  if p1 > p2 or p1 > rf or rf > p2:
    return
  template uu(i: int): int32 =
    (if axis == axX: z.pts[i].x else: z.pts[i].y)
  template vv(i: int): int32 =
    (if axis == axX: z.pts[i].ox else: z.pts[i].oy)
  template setU(i: int, v: int32) =
    (if axis == axX: z.pts[i].x = v else: z.pts[i].y = v)
  let d = uu(rf) - vv(rf)
  if d == 0:
    return
  for i in p1 .. p2:
    if i != rf and i >= 0 and i < z.pts.len:
      setU(i, vv(i) + d)

proc iupInterpolate*(z: var TtZone, axis: TtAxis, p1, p2, r1, r2: int) =
  ## Interpolates untouched points in [p1..p2] between refs r1 and r2.
  ## Reference ordering uses unscaled (font-unit) coordinates and the
  ## blend scale is a 16.16 `fixedDiv` over unscaled deltas, exactly
  ## like skrifa `iup_interpolate`.
  if p1 > p2:
    return
  if r1 < 0 or r1 >= z.pts.len or r2 < 0 or r2 >= z.pts.len:
    return
  template uu(i: int): int32 =
    (if axis == axX: z.pts[i].x else: z.pts[i].y)
  template vv(i: int): int32 =
    (if axis == axX: z.pts[i].ox else: z.pts[i].oy)
  template ww(i: int): int32 =
    (if axis == axX: z.pts[i].ux else: z.pts[i].uy)
  template setU(i: int, v: int32) =
    (if axis == axX: z.pts[i].x = v else: z.pts[i].y = v)
  var a1 = r1
  var a2 = r2
  if ww(a1) > ww(a2):
    swap(a1, a2)
  let (u1, v1) = (uu(a1), vv(a1))
  let (u2, v2) = (uu(a2), vv(a2))
  let (o1, o2) = (ww(a1), ww(a2))
  let d1 = u1 - v1
  let d2 = u2 - v2
  if u1 == u2 or o1 == o2:
    for i in p1 .. p2:
      if vv(i) <= v1: setU(i, vv(i) + d1)
      elif vv(i) >= v2: setU(i, vv(i) + d2)
      else: setU(i, u1)
  else:
    let sc = fixedDiv(u2 - u1, o2 - o1)
    for i in p1 .. p2:
      if vv(i) <= v1: setU(i, vv(i) + d1)
      elif vv(i) >= v2: setU(i, vv(i) + d2)
      else: setU(i, u1 + fixedMul(ww(i) - o1, sc))

proc iupContour*(z: var TtZone, ci: int, axis: TtAxis) =
  ## Interpolates all untouched points of one contour (IUP[] core).
  let first = z.contourStart(ci)
  let last = z.contourEnd(ci)
  var touched: seq[int] = @[]
  for j in first .. last:
    if z.isTouched(j, axis):
      touched.add(j)
  if touched.len == 0:
    return
  if touched.len == 1:
    z.iupShift(axis, first, last, touched[0])
    return
  for k in 0 ..< touched.len - 1:
    let a = touched[k]
    let b = touched[k + 1]
    if b > a + 1:
      z.iupInterpolate(axis, a + 1, b - 1, a, b)
  # Wrap: interpolate the tail past the last touch and the head
  # before the first touch between the two edge touches.
  let lastT = touched[^1]
  let firstT = touched[0]
  if lastT < last:
    z.iupInterpolate(axis, lastT + 1, last, lastT, firstT)
  if firstT > first:
    z.iupInterpolate(axis, first, firstT - 1, lastT, firstT)
