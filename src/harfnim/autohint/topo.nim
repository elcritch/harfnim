## Segment/edge topology, ported from skrifa
## `outline/autohint/topo/{mod,segments,edges}.rs` (Latin/Default only).
##
## Segments are colinear runs sharing one dominant direction; edges
## group segments within the stem-width threshold. Linking finds
## opposite-direction pairs with span overlap (stems) and serif links.

import ./types
import ./outline

type
  Dimension* = enum
    dimHorizontal = 0
    dimVertical = 1

  TopoFlags* = uint8

const
  tfNormal*: TopoFlags = 0
  tfRound*: TopoFlags = 1
  tfSerif*: TopoFlags = 2
  tfDone*: TopoFlags = 4
  tfNeutral*: TopoFlags = 8

type
  Segment* = object
    flags*: TopoFlags
    dir*: AhDir
    pos*: int16
    delta*: int16
    minCoord*: int16
    maxCoord*: int16
    height*: int16
    score*: int32
    len*: int32
    linkIx*: int
    serifIx*: int
    firstIx*, lastIx*: int
    edgeIx*: int
    edgeNextIx*: int

  Edge* = object
    fpos*: int16
    opos*: int32
    pos*: int32
    flags*: TopoFlags
    dir*: AhDir
    bluePos*: int32
    hasBlue*: bool
    blueIx*: int
    blueIsShoot*: bool
    linkIx*: int
    serifIx*: int
    scale*: int32
    firstIx*, lastIx*: int

  Axis* = object
    dim*: Dimension
    majorDir*: AhDir
    segments*: seq[Segment]
    edges*: seq[Edge]

proc hasLink*(s: Segment): bool = s.linkIx >= 0
proc hasSerif*(s: Segment): bool = s.serifIx >= 0
proc hasEdge*(s: Segment): bool = s.edgeIx >= 0
proc hasLinkE*(e: Edge): bool = e.linkIx >= 0
proc hasSerifE*(e: Edge): bool = e.serifIx >= 0

proc resetAxis*(a: var Axis, dim: Dimension, o: Orientation) =
  a.dim = dim
  if dim == dimHorizontal:
    a.majorDir = if o == orClockwise: adDown else: adUp
  else:
    a.majorDir = if o == orClockwise: adRight else: adLeft
  a.segments = @[]
  a.edges = @[]

proc insertEdge*(a: var Axis, e: Edge, topToBottom: bool) =
  a.edges.add(e)
  if a.edges.len == 1:
    return
  var ix = a.edges.len - 1
  while ix > 0:
    let prev = ix - 1
    if (topToBottom and a.edges[prev].fpos > e.fpos) or
        (not topToBottom and a.edges[prev].fpos < e.fpos):
      break
    if a.edges[prev].fpos == e.fpos and e.dir == a.majorDir:
      break
    a.edges[ix] = a.edges[prev]
    dec ix
  a.edges[ix] = e

proc appendSegToEdge*(a: var Axis, segIx, edgeIx: int) =
  let first = a.edges[edgeIx].firstIx
  let last = a.edges[edgeIx].lastIx
  a.edges[edgeIx].lastIx = segIx
  a.segments[segIx].edgeNextIx = first
  a.segments[last].edgeNextIx = segIx

# --- segment building ---

const maxScore = 32000i32

type SegState = object
  minPos, maxPos: int32
  minCoord, maxCoord: int32
  minOn, maxOn: int32
  minOnOk, maxOnOk: bool

proc applyState(s: SegState, seg: var Segment, flatThresh: int32,
    pts: seq[AhPoint]) =
  seg.pos = int16((s.minPos + s.maxPos) shr 1)
  seg.delta = int16((s.maxPos - s.minPos) shr 1)
  var isRound = false
  # Round when an end is off-curve and on-curve span is small.
  var hasOff = false
  # endpoints are outline points at first/last; check flags via pts
  if seg.firstIx >= 0 and seg.lastIx >= 0:
    if not pts[seg.firstIx].onCurve or not pts[seg.lastIx].onCurve:
      hasOff = true
  let span =
    if s.minOnOk and s.maxOnOk: s.maxOn - s.minOn
    else: high(int32)
  if hasOff and span < flatThresh:
    isRound = true
  if isRound:
    seg.flags = seg.flags or tfRound
  seg.minCoord = int16(s.minCoord)
  seg.maxCoord = int16(s.maxCoord)
  seg.height = int16(s.maxCoord - s.minCoord)

proc computeSegments*(o: var AhOutline, a: var Axis): bool =
  ## Latin segment pass. Returns false when the outline is degenerate.
  let flatThresh = o.unitsPerEm div 14
  a.segments = @[]
  let major = a.majorDir.normalize()
  var segDir = major
  for c in o.contours:
    if c.firstIx > c.lastIx:
      continue
    let single = c.firstIx == c.lastIx
    var pointIx = c.firstIx
    var lastIx = o.points[pointIx].prevIx
    var prevSegIx = -1
    var prevState: SegState
    var hasPrev = false
    # If we start mid-edge, rewind to its beginning.
    if not single and o.points[pointIx].outDir.isSameAxis(major) and
        o.points[lastIx].outDir.isSameAxis(major):
      lastIx = pointIx
      while true:
        pointIx = o.points[pointIx].prevIx
        if not o.points[pointIx].outDir.isSameAxis(major):
          pointIx = o.points[pointIx].nextIx
          break
        if pointIx == lastIx:
          break
    lastIx = pointIx
    var onEdge = false
    var passed = false
    var segIx = -1
    var st: SegState
    var loopGuard = 0
    while true:
      inc loopGuard
      if loopGuard > o.points.len + 8:
        break
      if onEdge:
        let p = o.points[pointIx]
        st.minPos = min(st.minPos, p.u)
        st.maxPos = max(st.maxPos, p.u)
        if p.v < st.minCoord: st.minCoord = p.v
        if p.v > st.maxCoord: st.maxCoord = p.v
        if p.onCurve:
          if not st.minOnOk or p.v < st.minOn:
            st.minOn = p.v
            st.minOnOk = true
          if not st.maxOnOk or p.v > st.maxOn:
            st.maxOn = p.v
            st.maxOnOk = true
        if p.outDir != segDir or pointIx == lastIx:
          if prevSegIx >= 0 and
              a.segments[segIx].firstIx == a.segments[prevSegIx].lastIx:
            # Merge colinear continuations (simplified FreeType merge:
            # keep the longer span).
            discard
          else:
            a.segments[segIx].lastIx = pointIx
            applyState(st, a.segments[segIx], flatThresh, o.points)
            prevSegIx = segIx
            prevState = st
            hasPrev = true
          onEdge = false
      if pointIx == lastIx:
        if passed:
          break
        passed = true
      let p = o.points[pointIx]
      if not onEdge and (p.outDir.isSameAxis(major) or single):
        if a.segments.len > 1000:
          a.segments = @[]
          return false
        segDir = p.outDir
        segIx = a.segments.len
        a.segments.add(Segment(flags: tfNormal, dir: segDir,
          firstIx: pointIx, lastIx: pointIx, score: maxScore,
          linkIx: -1, serifIx: -1, edgeIx: -1, edgeNextIx: -1))
        st = SegState(minPos: p.u, maxPos: p.u, minCoord: p.v,
          maxCoord: p.v, minOnOk: false, maxOnOk: false)
        if p.onCurve:
          st.minOn = p.v
          st.maxOn = p.v
          st.minOnOk = true
          st.maxOnOk = true
        else:
          st.minOn = maxScore
          st.maxOn = -maxScore
        onEdge = true
        if single:
          a.segments[segIx].pos = int16(p.u)
          if not p.onCurve:
            a.segments[segIx].flags =
              a.segments[segIx].flags or tfRound
          a.segments[segIx].minCoord = int16(p.v)
          a.segments[segIx].maxCoord = int16(p.v)
          a.segments[segIx].height = 0
          onEdge = false
      pointIx = o.points[pointIx].nextIx
  # Slightly grow heights to expose serifs (ports adjust_segment_heights).
  for s in a.segments.mitems:
    let f = o.points[s.firstIx]
    let l = o.points[s.lastIx]
    let pv = o.points[f.prevIx]
    let nx = o.points[l.nextIx]
    if f.v < l.v:
      if pv.v < f.v: s.height = s.height + int16((f.v - pv.v) shr 1)
      if nx.v > l.v: s.height = s.height + int16((nx.v - l.v) shr 1)
    else:
      if pv.v > f.v: s.height = s.height + int16((pv.v - f.v) shr 1)
      if nx.v < l.v: s.height = s.height + int16((l.v - nx.v) shr 1)
  true

proc linkSegments*(o: AhOutline, a: var Axis, maxWidth: int32) =
  ## O(n^2) stem matching with FreeType's demerit score.
  let lenThresh = max(derivedConstant(o.unitsPerEm, 8), 1)
  let lenScore = derivedConstant(o.unitsPerEm, 6000)
  const distScore = 3000i32
  for i in 0 ..< a.segments.len:
    if a.segments[i].dir != a.majorDir:
      continue
    let pos1 = int32(a.segments[i].pos)
    for k in 0 ..< a.segments.len:
      if k == i:
        continue
      let s1 = a.segments[i]
      let s2 = a.segments[k]
      if not s1.dir.isOpposite(s2.dir):
        continue
      let pos2 = int32(s2.pos)
      if pos2 <= pos1:
        continue
      let lo = max(s1.minCoord, s2.minCoord)
      let hi = min(s1.maxCoord, s2.maxCoord)
      let overlap = int32(hi) - int32(lo)
      if overlap < lenThresh:
        continue
      let dist = pos2 - pos1
      var demerit: int32
      if maxWidth != 0:
        let delta = (dist shl 10) div maxWidth - (1 shl 10)
        if delta > 10_000:
          demerit = maxScore
        elif delta > 0:
          demerit = delta * delta div distScore
        else:
          demerit = 0
      else:
        demerit = dist
      let score = demerit + lenScore div max(overlap, 1)
      if score < a.segments[i].score:
        a.segments[i].score = score
        a.segments[i].linkIx = k
      if score < a.segments[k].score:
        a.segments[k].score = score
        a.segments[k].linkIx = i
  for i in 0 ..< a.segments.len:
    let li = a.segments[i].linkIx
    if li < 0:
      continue
    if a.segments[li].linkIx != i:
      a.segments[i].linkIx = -1
      a.segments[i].serifIx = a.segments[li].linkIx

proc assignUVs*(o: var AhOutline, dim: Dimension) =
  if dim == dimHorizontal:
    for p in o.points.mitems:
      p.u = p.fx
      p.v = p.fy
  else:
    for p in o.points.mitems:
      p.u = p.fy
      p.v = p.fx
