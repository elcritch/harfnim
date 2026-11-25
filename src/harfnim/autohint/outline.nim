## Autohint outline: point/context analysis ported from skrifa
## `outline/autohint/outline.rs`.
##
## Built from a decoded `GlyphOutline` (font units, y-up). Analysis
## never touches shaping; it only classifies points so segment/edge
## detection can find stems and bars.

import ./types
import ../draw

type
  AhDir* = enum
    adNone = 4
    adRight = 1
    adLeft = -1
    adUp = 2
    adDown = -2

proc ahDirNew*(dx, dy: int32): AhDir =
  let (dir, longArm, shortArm) =
    if dy >= dx:
      if dy >= -dx: (adUp, dy, dx)
      else: (adLeft, -dx, dy)
    elif dy >= -dx:
      (adRight, dx, dy)
    else:
      (adDown, -dy, dx)
  if longArm <= 14 * abs(shortArm): adNone else: dir

proc isOpposite*(a, b: AhDir): bool =
  (ord(a) + ord(b)) == 0 and a != adNone

proc isSameAxis*(a, b: AhDir): bool =
  abs(ord(a)) == abs(ord(b))

proc normalize*(d: AhDir): AhDir =
  case d
  of adLeft: adRight
  of adDown: adUp
  else: d

const
  mkNear* = 1u8
  mkWeak* = 2u8
  mkTouchedX* = 4u8
  mkTouchedY* = 8u8

type
  AhPoint* = object
    onCurve*: bool
    fx*, fy*: int32
    ox*, oy*: int32
    x*, y*: int32
    inDir*, outDir*: AhDir
    u*, v*: int32
    nextIx*, prevIx*: int
    markers*: uint8

  AhContour* = object
    firstIx*, lastIx*: int

  Orientation* = enum
    orNone, orClockwise, orCounterClockwise

  AhOutline* = object
    unitsPerEm*: int32
    points*: seq[AhPoint]
    contours*: seq[AhContour]
    orientation*: Orientation
    advance*: int32

proc contourRange*(c: AhContour): tuple[a, b: int] = (c.firstIx, c.lastIx)
proc contourLen*(c: AhContour): int = c.lastIx - c.firstIx + 1
proc nextIn*(c: AhContour, ix: int): int =
  if ix >= c.lastIx: c.firstIx else: ix + 1
proc prevIn*(c: AhContour, ix: int): int =
  if ix <= c.firstIx: c.lastIx else: ix - 1

proc clampCoord*(v: int32): int32 =
  const M = (1 shl 24)
  if v > M: M elif v < -M: -M else: v

proc analyze*(o: var AhOutline)
proc fillFromGlyph*(o: var AhOutline, g: GlyphOutline, upem: int32,
    advance: int32) =
  o.unitsPerEm = upem
  o.advance = advance
  o.points = @[]
  o.contours = @[]
  o.orientation = orNone
  for c in g.contours:
    if c.points.len == 0:
      continue
    let first = o.points.len
    for p in c.points:
      o.points.add(AhPoint(onCurve: p.onCurve, fx: clampCoord(p.x),
        fy: clampCoord(p.y)))
    o.contours.add(AhContour(firstIx: first,
      lastIx: o.points.len - 1))
  o.analyze()

proc linkPoints(o: var AhOutline) =
  for c in o.contours:
    let first = c.firstIx
    var prev = c.lastIx
    for ix in c.firstIx .. c.lastIx:
      o.points[ix].prevIx = prev
      prev = ix
      o.points[ix].nextIx = ix + 1
    o.points[c.lastIx].nextIx = first

proc markNear(o: var AhOutline, nearLimit: int32) =
  for c in o.contours:
    var prevIx = c.lastIx
    for ix in c.firstIx .. c.lastIx:
      let dx = o.points[ix].fx - o.points[prevIx].fx
      let dy = o.points[ix].fy - o.points[prevIx].fy
      if abs(dx) + abs(dy) < nearLimit:
        o.points[prevIx].markers =
          o.points[prevIx].markers or mkNear
      prevIx = ix

proc computeDirections(o: var AhOutline, nearLimit: int32) =
  let near2 = 2 * nearLimit - 1
  for c in o.contours:
    var firstIx = c.firstIx
    var ix = firstIx
    var prevIx = c.prevIn(firstIx)
    var pt = o.points[firstIx]
    while prevIx != firstIx:
      let prev = o.points[prevIx]
      let ox = pt.fx - prev.fx
      let oy = pt.fy - prev.fy
      if abs(ox) + abs(oy) >= near2:
        break
      pt = prev
      ix = prevIx
      prevIx = c.prevIn(prevIx)
    firstIx = ix
    o.points[firstIx].u = int32(firstIx)
    o.points[firstIx].v = int32(firstIx)
    var nextIx = firstIx
    ix = firstIx
    var outX, outY = 0i32
    while true:
      let pIx = nextIx
      nextIx = c.nextIn(pIx)
      let p = o.points[pIx]
      let nxt = addr o.points[nextIx]
      outX += nxt.fx - p.fx
      outY += nxt.fy - p.fy
      if abs(outX) + abs(outY) < nearLimit:
        nxt.markers = nxt.markers or mkWeak
        if nextIx == firstIx:
          break
        continue
      let d = ahDirNew(outX, outY)
      o.points[nextIx].inDir = d
      o.points[nextIx].v = int32(ix)
      o.points[ix].u = int32(nextIx)
      o.points[ix].outDir = d
      var inter = c.nextIn(ix)
      while inter != nextIx:
        o.points[inter].inDir = d
        o.points[inter].outDir = d
        inter = c.nextIn(inter)
      ix = nextIx
      o.points[ix].u = int32(firstIx)
      o.points[firstIx].v = int32(ix)
      outX = 0
      outY = 0
      if nextIx == firstIx:
        break

proc simplify(o: var AhOutline) =
  for i in 0 ..< o.points.len:
    let p = o.points[i]
    if (p.markers and mkWeak) != 0:
      continue
    if p.inDir == adNone and p.outDir == adNone:
      let u = int(p.u)
      let v = int(p.v)
      if u < 0 or u >= o.points.len or v < 0 or v >= o.points.len:
        continue
      let nu = o.points[u]
      let pv = o.points[v]
      let inX = p.fx - pv.fx
      let inY = p.fy - pv.fy
      let outX = nu.fx - p.fx
      let outY = nu.fy - p.fy
      if (inX xor outX) >= 0 and (inY xor outY) >= 0:
        o.points[i].markers = o.points[i].markers or mkWeak
        o.points[v].u = int32(u)
        o.points[u].v = int32(v)

proc isCornerFlatJit(inX, inY, outX, outY: int32): bool =
  proc hypot(x, y: int32): int32 =
    let ax = abs(x)
    let ay = abs(y)
    if ax > ay: ax + ((3 * ay) shr 3)
    else: ay + ((3 * ax) shr 3)
  let ax = inX + outX
  let ay = inY + outY
  let dIn = hypot(inX, inY)
  let dOut = hypot(outX, outY)
  let dH = hypot(ax, ay)
  (dIn + dOut - dH) < (dH shr 4)

proc checkWeak(o: var AhOutline) =
  for i in 0 ..< o.points.len:
    let p = o.points[i]
    if (p.markers and mkWeak) != 0:
      continue
    var makeWeak = false
    if not p.onCurve:
      makeWeak = true
    elif p.outDir == p.inDir:
      if p.outDir != adNone:
        makeWeak = true
      else:
        let u = int(p.u)
        let v = int(p.v)
        if u >= 0 and u < o.points.len and v >= 0 and
            v < o.points.len:
          let nu = o.points[u]
          let pv = o.points[v]
          if isCornerFlatJit(p.fx - pv.fx, p.fy - pv.fy,
              nu.fx - p.fx, nu.fy - p.fy):
            makeWeak = true
            o.points[v].u = int32(u)
            o.points[u].v = int32(v)
    elif p.inDir.isOpposite(p.outDir):
      makeWeak = true
    if makeWeak:
      o.points[i].markers = o.points[i].markers or mkWeak

proc computeOrientation(o: var AhOutline) =
  o.orientation = orNone
  if o.points.len == 0:
    return
  var area = 0i64
  for c in o.contours:
    var (px, py) = (int64(o.points[c.lastIx].fx),
      int64(o.points[c.lastIx].fy))
    for ix in c.firstIx .. c.lastIx:
      let (x, y) = (int64(o.points[ix].fx), int64(o.points[ix].fy))
      area += (y - py) * (x + px)
      px = x
      py = y
  if area < 0: o.orientation = orCounterClockwise
  elif area > 0: o.orientation = orClockwise

proc analyze*(o: var AhOutline) =
  let nearLimit = 20 * o.unitsPerEm div 2048
  o.linkPoints()
  o.markNear(nearLimit)
  o.computeDirections(nearLimit)
  o.simplify()
  o.checkWeak()
  o.computeOrientation()

proc scaleOutline*(o: var AhOutline, s: HintScale) =
  for p in o.points.mitems:
    p.ox = fixedMul(p.fx, s.xScale) + s.xDelta
    p.x = p.ox
    p.oy = fixedMul(p.fy, s.yScale) + s.yDelta
    p.y = p.oy
