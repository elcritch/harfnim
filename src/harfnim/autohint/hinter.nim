## Latin grid-fitting, ported from skrifa
## `outline/autohint/hint/{mod,edges,outline}.rs` (Default group only).
##
## `hintOutline` runs the full FreeType latin pipeline per dimension:
## blues -> stems -> serifs -> edge-point snap -> strong interpolation
## -> weak interpolation. Advances are left alone (paint-only).

import ./types
import ./outline
import ./topo
import ./metrics

type
  EdgeMetrics* = object
    leftOpos*, leftPos*: int32
    rightOpos*, rightPos*: int32
    has*: bool

  HintedMetrics* = object
    xScale*: int32
    edgeMetrics*: EdgeMetrics

proc snapWidth*(widths: seq[ScaledWidth], w: int32): int32 =
  var bestDist = 64 + 32 + 2
  var refW = w
  for c in widths:
    let d = abs(w - c.scaled)
    if d < bestDist:
      bestDist = d
      refW = c.scaled
  let sc = pixRound(refW)
  if w >= refW:
    if w < sc + 48: refW else: w
  else:
    if w > sc - 48: refW else: w

proc stemWidth*(m: ScaledAxisMetrics, s: HintScale, w: int32,
    baseDelta: int32, baseFlags, stemFlags: TopoFlags): int32 =
  if not s.hasFlag(sfStemAdjust):
    return w
  if m.widthMetrics.isExtraLight:
    return w
  let isVert = m.dim == dimVertical
  let sign: int32 = if w < 0: -1 else: 1
  var dist = abs(w)
  if (isVert and not s.hasFlag(sfVerticalSnap)) or
      (not isVert and not s.hasFlag(sfHorizontalSnap)):
    if (stemFlags and tfSerif) != 0 and isVert and dist < 3 * 64:
      return dist * sign
    elif (baseFlags and tfRound) != 0:
      if dist < 80:
        dist = 64
    elif dist < 56:
      dist = 56
    if m.widths.len > 0:
      let minW = m.widths[0].scaled
      if abs(dist - minW) < 40:
        dist = max(minW, 48)
        return dist * sign
      if dist < 3 * 64:
        let d = dist and 63
        dist = dist and (not 63)
        if d < 10: dist += d
        elif d < 32: dist += 10
        elif d < 54: dist += 54
        else: dist += d
      else:
        var nb = 0i32
        if (w > 0 and baseDelta > 0) or (w < 0 and baseDelta < 0):
          if s.size < 10.0:
            nb = baseDelta
          elif s.size < 30.0:
            nb = int32(float64(baseDelta) *
              (30.0 - float64(s.size)) / 20.0)
        dist = (dist - abs(nb) + 32) and (not 63)
    return dist * sign
  else:
    let orig = dist
    dist = snapWidth(m.widths, dist)
    if isVert:
      if dist >= 64: dist = (dist + 16) and (not 63)
      else: dist = 64
    elif s.hasFlag(sfMono):
      if dist < 64: dist = 64
      else: dist = (dist + 32) and (not 63)
    else:
      if dist < 48:
        dist = (dist + 64) shr 1
      elif dist < 128:
        dist = (dist + 22) and (not 63)
        let dd = abs(dist - orig)
        if dd >= 16:
          dist = orig
          if dist < 48:
            dist = (dist + 64) shr 1
      else:
        dist = (dist + 32) and (not 63)
    return dist * sign

proc alignLinked(a: var Axis, m: ScaledAxisMetrics, s: HintScale,
    baseIx, stemIx: int) =
  let base = a.edges[baseIx]
  let stem = a.edges[stemIx]
  let w = stem.opos - base.opos
  let bd = base.pos - base.opos
  let fw = stemWidth(m, s, w, bd, base.flags, stem.flags)
  a.edges[stemIx].pos = base.pos + fw

proc alignSerif(a: var Axis, baseIx, serifIx: int) =
  a.edges[serifIx].pos =
    a.edges[baseIx].pos +
    (a.edges[serifIx].opos - a.edges[baseIx].opos)

type LinkDir = enum ldPrev, ldNext

proc adjustLink(a: var Axis, dim: Dimension, eix: int,
    dir: LinkDir, ttb: bool) =
  if dir == ldNext:
    if eix + 1 >= a.edges.len:
      return
    if (a.edges[eix+1].flags and tfDone) == 0:
      return
    if eix == 0:
      return
    let p1 = a.edges[eix].pos
    let p2 = a.edges[eix+1].pos
    let need =
      if ttb: p1 > p2 else: p1 < p2
    if not need:
      return
    let li = a.edges[eix].linkIx
    if li < 0:
      return
    if abs(a.edges[li].pos - a.edges[eix-1].pos) > 16:
      a.edges[eix].pos = p2
  else:
    if eix == 0:
      return
    let p1 = a.edges[eix].pos
    let p2 = a.edges[eix-1].pos
    let need =
      if ttb: p1 > p2 else: p1 < p2
    # prev-edge case in FreeType compares edge[eix] vs edge[eix-1]
    # with the same order check; mirror the Next logic.
    if not need:
      # For Prev, FreeType checks pos1 < pos2 (non-ttb) etc. using
      # edge[eix] vs edge[eix-1]; keep symmetric.
      return
    let li = a.edges[eix].linkIx
    if li < 0:
      return
    if abs(a.edges[li].pos - a.edges[eix-1].pos) > 16:
      a.edges[eix].pos = a.edges[eix-1].pos

proc alignEdgesToBlues(a: var Axis, m: ScaledAxisMetrics,
    s: HintScale): int =
  ## Returns anchor edge index or -1.
  result = -1
  for eix in 0 ..< a.edges.len:
    if (a.edges[eix].flags and tfDone) != 0:
      continue
    let link = a.edges[eix].linkIx
    if link >= 0 and a.edges[eix].hasBlue and
        a.edges[link].hasBlue:
      if (a.edges[link].flags and tfNeutral) != 0:
        a.edges[link].hasBlue = false
        a.edges[link].flags =
          a.edges[link].flags and (not tfNeutral)
      elif (a.edges[eix].flags and tfNeutral) != 0:
        a.edges[eix].hasBlue = false
        a.edges[eix].flags =
          a.edges[eix].flags and (not tfNeutral)
    var bluePos = 0i32
    var hasB = false
    var e1 = -1
    var e2 = -1
    if a.edges[eix].hasBlue:
      bluePos = a.edges[eix].bluePos
      hasB = true
      e1 = eix
      e2 = link
    elif link >= 0 and a.edges[link].hasBlue:
      bluePos = a.edges[link].bluePos
      hasB = true
      e1 = link
      e2 = eix
    if not hasB:
      continue
    let wasDone = (a.edges[e1].flags and tfDone) != 0
    a.edges[e1].pos = bluePos
    a.edges[e1].flags = a.edges[e1].flags or tfDone
    if e2 >= 0 and not a.edges[e2].hasBlue:
      a.edges[e2].flags = a.edges[e2].flags or tfDone
      alignLinked(a, m, s, e1, e2)
    if result < 0:
      result = eix

proc alignStemEdges(a: var Axis, m: ScaledAxisMetrics, s: HintScale,
    ttb: bool, anchor: var int): int =
  var serifs = 0
  for eix in 0 ..< a.edges.len:
    if (a.edges[eix].flags and tfDone) != 0:
      continue
    let link = a.edges[eix].linkIx
    if link < 0:
      inc serifs
      continue
    if link >= a.edges.len:
      inc serifs
      continue
    # linked blue case
    if a.edges[link].hasBlue:
      alignLinked(a, m, s, link, eix)
      a.edges[eix].flags = a.edges[eix].flags or tfDone
      continue
    if anchor >= 0:
      let anch = a.edges[anchor]
      let e = a.edges[eix]
      let e2 = a.edges[link]
      let origPos = anch.pos + (e.opos - anch.opos)
      let origLen = e2.opos - e.opos
      let origCtr = origPos + (origLen shr 1)
      let curLen = stemWidth(m, s, origLen, 0, e.flags,
        e2.flags)
      if (e2.flags and tfDone) != 0:
        a.edges[eix].pos = e2.pos - curLen
      elif curLen < 96:
        let curC = pixRound(origCtr)
        let (uo, dof) =
          if curLen <= 64: (32i32, 32i32) else: (38i32, 26i32)
        let d1 = abs(origCtr - (curC - uo))
        let d2 = abs(origCtr - (curC + dof))
        let cc = if d1 < d2: curC - uo else: curC + dof
        a.edges[eix].pos = cc - curLen div 2
        a.edges[link].pos = cc + curLen - curLen div 2
        # cc +/- curLen/2; keep symmetric
        a.edges[eix].pos = cc - curLen div 2
        a.edges[link].pos = a.edges[eix].pos + curLen
      else:
        let c1 = pixRound(origPos)
        let d1 = abs(c1 + (curLen shr 1) - origCtr)
        let c2 = pixRound(origPos + origLen) - curLen
        let d2 = abs(c2 + (curLen shr 1) - origCtr)
        let np = if d1 < d2: c1 else: c2
        a.edges[eix].pos = np
        a.edges[link].pos = np + curLen
      a.edges[eix].flags = a.edges[eix].flags or tfDone
      a.edges[link].flags = a.edges[link].flags or tfDone
      if eix > 0:
        a.adjustLink(a.dim, eix, ldPrev, ttb)
    else:
      let e = a.edges[eix]
      let e2 = a.edges[link]
      let origLen = e2.opos - e.opos
      let curLen = stemWidth(m, s, origLen, 0, e.flags,
        e2.flags)
      if curLen < 96:
        let origC = e.opos + (origLen shr 1)
        var c1 = pixRound(origC)
        let (uo, dof) =
          if curLen <= 64: (32i32, 32i32) else: (38i32, 26i32)
        let e1 = abs(origC - (c1 - uo))
        let e2e = abs(origC - (c1 + dof))
        if e1 < e2e: c1 -= uo
        else: c1 += dof
        a.edges[eix].pos = c1 - curLen div 2
        a.edges[link].pos = a.edges[eix].pos + curLen
      else:
        a.edges[eix].pos = pixRound(e.opos)
      a.edges[eix].flags = a.edges[eix].flags or tfDone
      alignLinked(a, m, s, eix, link)
      anchor = eix
  serifs

proc hintLowercaseM(a: var Axis) =
  if a.dim != dimHorizontal:
    return
  if a.edges.len != 6 and a.edges.len != 12:
    return
  let (i1, i2, i3) =
    if a.edges.len == 6: (0, 2, 4) else: (1, 5, 9)
  let d1 = a.edges[i2].opos - a.edges[i1].opos
  let d2 = a.edges[i3].opos - a.edges[i2].opos
  if abs(d1 - d2) < 8:
    let delta = a.edges[i3].pos -
      (2 * a.edges[i2].pos - a.edges[i1].pos)
    a.edges[i3].pos -= delta
    a.edges[i3].flags = a.edges[i3].flags or tfDone
    let li = a.edges[i3].linkIx
    if li >= 0:
      a.edges[li].pos -= delta
      a.edges[li].flags = a.edges[li].flags or tfDone
    if a.edges.len == 12:
      a.edges[8].pos -= delta
      a.edges[11].pos -= delta

proc findBounds(a: Axis, ix: int): tuple[before, after: int] =
  var b = -1
  var af = -1
  for j in countdown(ix - 1, 0):
    if (a.edges[j].flags and tfDone) != 0:
      b = j
      break
  for j in ix + 1 ..< a.edges.len:
    if (a.edges[j].flags and tfDone) != 0:
      af = j
      break
  (b, af)

proc alignRemaining(a: var Axis, ttb: bool, serifs: int,
    anchor: var int) =
  for eix in 0 ..< a.edges.len:
    if (a.edges[eix].flags and tfDone) != 0:
      continue
    var delta = 1000i32
    let se = a.edges[eix].serifIx
    if se >= 0:
      delta = abs(a.edges[se].opos - a.edges[eix].opos)
    if delta < 64 + 16 and se >= 0:
      alignSerif(a, se, eix)
    elif anchor >= 0:
      let (b, af) = a.findBounds(eix)
      if b >= 0 and af >= 0:
        let be = a.edges[b]
        let ae = a.edges[af]
        if ae.opos == be.opos:
          a.edges[eix].pos = be.pos
        else:
          a.edges[eix].pos = be.pos + fixedMulDiv(
            a.edges[eix].opos - be.opos, ae.pos - be.pos,
            ae.opos - be.opos)
      else:
        let anch = a.edges[anchor]
        a.edges[eix].pos =
          anch.pos + ((a.edges[eix].opos - anch.opos + 16) and
            (not 31))
    else:
      anchor = eix
      a.edges[eix].pos = pixRound(a.edges[eix].opos)
    a.edges[eix].flags = a.edges[eix].flags or tfDone
    a.adjustLink(a.dim, eix, ldPrev, ttb)
    a.adjustLink(a.dim, eix, ldNext, ttb)

proc hintEdges*(a: var Axis, m: ScaledAxisMetrics, s: HintScale,
    ttb: bool) =
  var ttb2 = ttb
  if a.dim != dimVertical:
    ttb2 = false
  var anchor = alignEdgesToBlues(a, m, s)
  let (serifs, _) =
    block:
      var an = anchor
      let se = alignStemEdges(a, m, s, ttb2, an)
      anchor = an
      (se, an)
  if a.dim == dimHorizontal and
      (a.edges.len == 6 or a.edges.len == 12):
    hintLowercaseM(a)
  if serifs > 0 or anchor < 0:
    alignRemaining(a, ttb2, serifs, anchor)

# --- apply to outline ---

proc alignEdgePoints*(o: var AhOutline, a: Axis, s: HintScale) =
  let snap =
    a.dim == dimHorizontal or
    (a.dim == dimVertical and true)
  # For latin-only smooth targets we always snap vertical bars to
  # the edge; horizontal follows blues/stems already fitted.
  for seg in a.segments:
    if seg.edgeIx < 0:
      continue
    let e = a.edges[seg.edgeIx]
    let d = e.pos - e.opos
    var ix = seg.firstIx
    let last = seg.lastIx
    while true:
      if a.dim == dimHorizontal:
        if snap:
          o.points[ix].x = e.pos
        else:
          o.points[ix].x += d
        o.points[ix].markers =
          o.points[ix].markers or mkTouchedX
      else:
        o.points[ix].y = e.pos
        o.points[ix].markers =
          o.points[ix].markers or mkTouchedY
      if ix == last:
        break
      ix = o.points[ix].nextIx

proc storePt(p: var AhPoint, dim: Dimension, v: int32) =
  if dim == dimHorizontal:
    p.x = v
    p.markers = p.markers or mkTouchedX
  else:
    p.y = v
    p.markers = p.markers or mkTouchedY

proc storePtAt(o: var AhOutline, ix: int, dim: Dimension,
    v: int32)

proc alignStrong*(o: var AhOutline, a: var Axis) =
  if a.edges.len == 0:
    return
  let dim = a.dim
  let touch: uint8 =
    if dim == dimHorizontal: mkTouchedX else: mkTouchedY
  for pi in 0 ..< o.points.len:
    let p = o.points[pi]
    if (p.markers and (touch or mkWeak)) != 0:
      continue
    let (u, ou) =
      if dim == dimVertical: (p.fy, p.oy) else: (p.fx, p.ox)
    # before first?
    if u - int32(a.edges[0].fpos) <= 0 and
        int32(a.edges[0].fpos) - u >= 0:
      # u <= first fpos
      if u <= int32(a.edges[0].fpos):
        # actually first check: delta = fpos - u >= 0
        o.storePtAt(pi, dim,
          a.edges[0].pos - (a.edges[0].opos - ou))
        continue
    if u >= int32(a.edges[^1].fpos):
      o.storePtAt(pi, dim,
        a.edges[^1].pos + (ou - a.edges[^1].opos))
      continue
    # linear search (few edges)
    var found = false
    for mi in 0 ..< a.edges.len:
      if int32(a.edges[mi].fpos) == u:
        o.storePtAt(pi, dim, a.edges[mi].pos)
        found = true
        break
      if int32(a.edges[mi].fpos) > u:
        if mi > 0:
          let b = a.edges[mi-1]
          var sc = b.scale
          if sc == 0:
            let af = a.edges[mi]
            sc = fixedDiv(af.pos - b.pos,
              int32(af.fpos) - int32(b.fpos))
            a.edges[mi-1].scale = sc
          o.storePtAt(pi, dim,
            b.pos + fixedMul(u - int32(b.fpos), sc))
        found = true
        break
    if not found:
      discard

proc storePtAt(o: var AhOutline, ix: int, dim: Dimension,
    v: int32) =
  if dim == dimHorizontal:
    o.points[ix].x = v
    o.points[ix].markers = o.points[ix].markers or mkTouchedX
  else:
    o.points[ix].y = v
    o.points[ix].markers = o.points[ix].markers or mkTouchedY

proc iupShift(pts: var seq[AhPoint], p1, p2, rf: int) =
  let d = pts[rf].u - pts[rf].v
  if d == 0:
    return
  for i in p1 ..< rf:
    pts[i].u = pts[i].v + d
  for i in rf + 1 .. p2 + 1:
    if i >= 0 and i < pts.len:
      pts[i].u = pts[i].v + d

proc iupInterp(pts: var seq[AhPoint], p1, p2, r1, r2: int) =
  if p1 > p2:
    return
  var a = pts[r1]
  var b = pts[r2]
  if a.v > b.v:
    swap(a, b)
  let (u1, v1) = (a.u, a.v)
  let (u2, v2) = (b.u, b.v)
  let d1 = u1 - v1
  let d2 = u2 - v2
  if u1 == u2 or v1 == v2:
    for i in p1 .. p2:
      if pts[i].v <= v1: pts[i].u = pts[i].v + d1
      elif pts[i].v >= v2: pts[i].u = pts[i].v + d2
      else: pts[i].u = u1
  else:
    let sc = fixedDiv(u2 - u1, v2 - v1)
    for i in p1 .. p2:
      if pts[i].v <= v1: pts[i].u = pts[i].v + d1
      elif pts[i].v >= v2: pts[i].u = pts[i].v + d2
      else: pts[i].u = u1 + fixedMul(pts[i].v - v1, sc)

proc alignWeak*(o: var AhOutline, dim: Dimension) =
  let touch: uint8 =
    if dim == dimHorizontal: mkTouchedX else: mkTouchedY
  if dim == dimHorizontal:
    for p in o.points.mitems:
      p.u = p.x
      p.v = p.ox
  else:
    for p in o.points.mitems:
      p.u = p.y
      p.v = p.oy
  for c in o.contours:
    # find first touched
    var first = -1
    for ix in c.firstIx .. c.lastIx:
      if (o.points[ix].markers and touch) != 0:
        first = ix
        break
    if first < 0:
      continue
    var cur = first
    var lastT = first
    # walk contour linearly (contours are stored linearly here)
    var ix = first
    var done = false
    var touchedAfter: seq[int] = @[]
    for jx in c.firstIx .. c.lastIx:
      if (o.points[jx].markers and touch) != 0:
        touchedAfter.add(jx)
    if touchedAfter.len == 1:
      let t = touchedAfter[0]
      let d = o.points[t].u - o.points[t].v
      if d != 0:
        for jx in c.firstIx .. c.lastIx:
          if jx == t:
            continue
          o.points[jx].u = o.points[jx].v + d
    else:
      for ti in 0 ..< touchedAfter.len - 1:
        let a = touchedAfter[ti]
        let b = touchedAfter[ti+1]
        if b > a + 1:
          iupInterp(o.points, a + 1, b - 1, a, b)
      # wrap: last -> first across contour ends
      let lastT2 = touchedAfter[^1]
      let firstT2 = touchedAfter[0]
      if lastT2 < c.lastIx:
        # interpolate lastT2+1..lastIx between lastT2 and firstT2?
        # FreeType wraps; approximate by shifting with nearest.
        discard
      if firstT2 > c.firstIx:
        discard
  if dim == dimHorizontal:
    for p in o.points.mitems:
      p.x = p.u
  else:
    for p in o.points.mitems:
      p.y = p.u

proc hintOutline*(o: var AhOutline, u: UnscaledStyleMetrics,
    sm: ScaledStyleMetrics): HintedMetrics =
  result = HintedMetrics(xScale: sm.scale.xScale)
  var axH = Axis()
  var axV = Axis()
  axH.resetAxis(dimHorizontal, o.orientation)
  axV.resetAxis(dimVertical, o.orientation)
  # horizontal (x)
  o.assignUVs(dimHorizontal)
  discard o.computeSegments(axH)
  o.linkSegments(axH, u.axes[0].maxWidth())
  axH.computeEdges(sm.axes[0], false, sm.scale.yScale)
  # vertical (y)
  o.assignUVs(dimVertical)
  discard o.computeSegments(axV)
  o.linkSegments(axV, u.axes[1].maxWidth())
  axV.computeEdges(sm.axes[1], false, sm.scale.yScale)
  axV.computeBlueEdges(sm.scale, u.axes[1].blues,
    sm.axes[1].blues)
  # hint horizontal
  if not sm.scale.hasFlag(sfNoHorizontal):
    axH.hintEdges(sm.axes[0], sm.scale, false)
    o.alignEdgePoints(axH, sm.scale)
    o.alignStrong(axH)
    o.alignWeak(dimHorizontal)
    if axH.edges.len > 1:
      result.edgeMetrics = EdgeMetrics(
        leftOpos: axH.edges[0].opos, leftPos: axH.edges[0].pos,
        rightOpos: axH.edges[^1].opos,
        rightPos: axH.edges[^1].pos, has: true)
  # hint vertical
  axV.hintEdges(sm.axes[1], sm.scale, false)
  o.alignEdgePoints(axV, sm.scale)
  o.alignStrong(axV)
  o.alignWeak(dimVertical)
  result.xScale = sm.axes[0].scale
