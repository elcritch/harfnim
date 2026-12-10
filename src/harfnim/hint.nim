## Autohinter outline analysis over harfnim outlines.
##
## Ported from skrifa `outline/autohint` (itself a port of FreeType's
## autofit): segments are runs of consecutive contour points sharing one
## dominant direction, later linked into stems and edges for
## grid-fitting. This module holds the analysis types plus segment
## extraction in font units. Fitting (moving vertices) lives in a later
## step; shaping (`shape.nim`, `ot/*`) is untouched — this only reads
## decoded `GlyphOutline`s.
##
## References: `axis.rs` (Segment/Edge), `outline.rs` (Direction),
## `latin/segments.rs` (extraction/linking) in
## `references/cosmic-text`'s swash/skrifa sources.

import ./draw

type
  HintDir* = enum
    ## Dominant direction of an outline run. Values mirror skrifa so
    ## opposite directions sum to zero (Right + Left == 0).
    hdNone
    hdRight = 1
    hdLeft = -1
    hdUp = 2
    hdDown = -2

proc hintDir*(dx, dy: int32): HintDir =
  ## Dominant direction of a `(dx, dy)` vector: the long arm must
  ## exceed 14x the short arm, else the run is directionless.
  ## Ports skrifa `Direction::new` (`outline.rs`).
  let (dir, longArm, shortArm) =
    if dy >= dx:
      if dy >= -dx: (hdUp, dy, dx)
      else: (hdLeft, -dx, dy)
    elif dy >= -dx:
      (hdRight, dx, dy)
    else:
      (hdDown, -dy, dx)
  if longArm <= 14 * abs(shortArm):
    hdNone
  else:
    dir

const
  hsNormal* = 0u8
  hsRound* = 1u8
  hsSerif* = 2u8
  hsDone* = 4u8
  hsNeutral* = 8u8

type
  HintSegment* = object
    ## One axis-aligned run: positions in font units.
    flags*: uint8
    dir*: HintDir
    pos*: int32
      ## Representative coordinate across the run (first point's).
    delta*: int32
      ## Max deviation across the run.
    minCoord*: int32
      ## Minimum coordinate along the run.
    maxCoord*: int32
      ## Maximum coordinate along the run.
    height*: int32
      ## Run length along its axis.
    firstIx*: int
      ## Index of first point in the flattened contour.
    lastIx*: int
      ## Index of last point in the flattened contour.

  HintAxis* = object
    ## One dimension of an outline: `horizontal` holds x coordinates
    ## (vertical stems/edges), `vertical` holds y coordinates.
    horizontal*: seq[HintSegment]
    vertical*: seq[HintSegment]

proc isOpposite*(a, b: HintDir): bool {.inline.} =
  ## True when two directions oppose (Up/Down, Left/Right).
  (a == hdUp and b == hdDown) or (a == hdDown and b == hdUp) or
    (a == hdRight and b == hdLeft) or (a == hdLeft and b == hdRight)

proc flatPoints(c: OutlineContour): seq[tuple[x, y: int32,
    onCurve: bool]] =
  ## Contour points as coordinate pairs (off-curve flags kept so curve
  ## controls never pose as segment vertices).
  result = @[]
  for p in c.points:
    result.add((p.x, p.y, p.onCurve))

proc extractAxis(pts: seq[tuple[x, y: int32, onCurve: bool]],
    alongX: bool, base: int): seq[HintSegment] =
  ## Collect straight runs measuring one axis: `alongX` gathers x
  ## coordinates (vertical stems, direction Up/Down, edges with
  ## `dx == 0`), otherwise y coordinates (horizontal bars, direction
  ## Left/Right, edges with `dy == 0`). Only on-curve line edges join
  ## runs; curves and diagonals are skipped, never forced in.
  result = @[]
  if pts.len < 2:
    return
  let n = pts.len
  var i = 0
  while i < n:
    let a = pts[i]
    let b = pts[(i + 1) mod n]
    if not a.onCurve or not b.onCurve:
      inc i
      continue
    let dx = b.x - a.x
    let dy = b.y - a.y
    let d = hintDir(dx, dy)
    let want =
      if alongX: d == hdUp or d == hdDown
      else: d == hdLeft or d == hdRight
    if not want:
      inc i
      continue
    if alongX and dx != 0:
      inc i
      continue
    if not alongX and dy != 0:
      inc i
      continue
    # Extend the run while on-curve edges stay axis-aligned in this
    # direction.
    var j = i
    var across = if alongX: a.x else: a.y
    var lo = if alongX: a.y else: a.x
    var hi = lo
    while j < i + n:
      let p = pts[j mod n]
      let q = pts[(j + 1) mod n]
      if not p.onCurve or not q.onCurve:
        break
      let ex = q.x - p.x
      let ey = q.y - p.y
      if alongX:
        if ex != 0 or hintDir(ex, ey) != d:
          break
        lo = min(lo, min(p.y, q.y))
        hi = max(hi, max(p.y, q.y))
        across = p.x
      else:
        if ey != 0 or hintDir(ex, ey) != d:
          break
        lo = min(lo, min(p.x, q.x))
        hi = max(hi, max(p.x, q.x))
        across = p.y
      inc j
    # Points i..j inclusive form the run (j is first non-member edge).
    result.add(HintSegment(flags: hsNormal, dir: d, pos: across,
      delta: 0i32, minCoord: lo, maxCoord: hi, height: hi - lo,
      firstIx: base + i, lastIx: base + (j mod n)))
    if j <= i:
      inc i
    else:
      i = j

proc extractSegments*(o: GlyphOutline): HintAxis =
  ## Split every contour into straight axis-aligned runs (font units).
  ## Curves and diagonals are skipped, never forced into segments —
  ## the hinter only fits true stems and bars.
  result = HintAxis(horizontal: @[], vertical: @[])
  var base = 0
  for c in o.contours:
    let pts = flatPoints(c)
    for s in extractAxis(pts, true, base):
      result.horizontal.add(s)
    for s in extractAxis(pts, false, base):
      result.vertical.add(s)
    base += pts.len
