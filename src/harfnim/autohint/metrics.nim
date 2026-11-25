## Latin metrics: widths, blues, scaled metrics.
## Ported from skrifa `outline/autohint/metrics/{mod,blues,widths,scale}.rs`
## (Default script group only).

import std/options
import std/unicode
import std/strutils
import ./types
import ./style
import ./outline
import ./topo
import ../draw
import ../buffer
import ../font

type
  WidthMetrics* = object
    edgeDistThresh*: int32
    standardWidth*: int32
    isExtraLight*: bool

  ScaledWidth* = object
    scaled*: int32
    fitted*: int32

  BlueZonesU* = BlueZoneKind

  UnscaledBlue* = object
    position*: int32
    overshoot*: int32
    ascender*: int32
    descender*: int32
    zones*: BlueZoneKind

  ScaledBlue* = object
    posScaled*: int32
    posFitted*: int32
    shootScaled*: int32
    shootFitted*: int32
    zones*: BlueZoneKind
    active*: bool

  UnscaledAxisMetrics* = object
    dim*: Dimension
    widths*: seq[int32]
    widthMetrics*: WidthMetrics
    blues*: seq[UnscaledBlue]

  ScaledAxisMetrics* = object
    dim*: Dimension
    scale*: int32
    delta*: int32
    widths*: seq[ScaledWidth]
    widthMetrics*: WidthMetrics
    blues*: seq[ScaledBlue]

  UnscaledStyleMetrics* = object
    digitsSameWidth*: bool
    axes*: array[2, UnscaledAxisMetrics]

  ScaledStyleMetrics* = object
    scale*: HintScale
    axes*: array[2, ScaledAxisMetrics]

proc maxWidth*(a: UnscaledAxisMetrics): int32 =
  if a.widths.len == 0: 0 else: a.widths[^1]

proc sortQuantizeWidths*(w: var seq[int32], thresh: int32) =
  if w.len <= 1:
    return
  # insertion sort (tiny)
  for i in 1 ..< w.len:
    var j = i
    while j > 0 and w[j] < w[j-1]:
      swap(w[j], w[j-1])
      dec j
  var outw = newSeq[int32]()
  var i = 0
  var cur = w[0]
  var sum = 0i64
  var cnt = 0
  # cluster values within thresh, replace by mean
  var j = 0
  while j < w.len:
    if j == 0:
      cur = w[0]
      sum = w[0]
      cnt = 1
    else:
      if w[j] - cur > thresh or j == w.len - 1:
        var last = j
        if w[j] - cur <= thresh and j == w.len - 1:
          sum += w[j]
          inc cnt
          last = j + 1
        else:
          last = j
        outw.add(int32(sum div int64(cnt)))
        if last < w.len:
          cur = w[last]
          sum = w[last]
          cnt = 1
          j = last
          continue
        break
      else:
        sum += w[j]
        inc cnt
    inc j
  # compress (outw already compact)
  w = outw

proc outlineOf*(f: ShaperFont, cp: uint32): tuple[ok: bool, o: GlyphOutline] =
  let gid = f.nominalGlyph(cp)
  if gid.isNone:
    return (false, GlyphOutline())
  let o = f.glyphOutline(gid.get)
  if o.isNone:
    return (false, GlyphOutline())
  (true, o.get)

proc computeWidths*(f: ShaperFont, upem: int32): tuple[h, v: tuple[
    m: WidthMetrics, w: seq[int32]]] =
  ## Stem widths from the first available std char ("o O 0").
  var glyph: GlyphOutline
  var found = false
  for cp in [uint32('o'), uint32('O'), uint32('0')]:
    let (ok, o) = outlineOf(f, cp)
    if ok and o.contours.len > 0:
      glyph = o
      found = true
      break
  result.h = (WidthMetrics(), @[])
  result.v = (WidthMetrics(), @[])
  if not found:
    let fb = derivedConstant(upem, 50)
    result.h[0] = WidthMetrics(edgeDistThresh: fb div 5,
      standardWidth: fb)
    result.v[0] = result.h[0]
    return
  var ah = AhOutline()
  let adv = 0i32
  for dim in [dimHorizontal, dimVertical]:
    ah.fillFromGlyph(glyph, upem, adv)
    var ax = Axis()
    ax.resetAxis(dim, ah.orientation)
    ah.assignUVs(dim)
    discard ah.computeSegments(ax)
    ah.linkSegments(ax, 0)
    var ws = newSeq[int32]()
    for i, s in ax.segments:
      let li = s.linkIx
      if li < 0:
        continue
      if li > i and ax.segments[li].linkIx == i:
        let d = abs(int32(s.pos) - int32(ax.segments[li].pos))
        if ws.len < 16:
          ws.add(d)
    if ws.len == 0:
      ws.add(0)
    sortQuantizeWidths(ws, upem div 100)
    if dim == dimHorizontal:
      result.h[1] = ws
    else:
      result.v[1] = ws
  for (m, ws, slot) in [(addr result.h[0], result.h[1], 0),
      (addr result.v[0], result.v[1], 1)]:
    let stdw =
      if ws.len > 0: ws[0]
      else: derivedConstant(upem, 50)
    m.standardWidth = stdw
    m.edgeDistThresh = stdw div 5
    m.isExtraLight = false

# --- blues ---

proc contourPoints(o: GlyphOutline, ci: int): seq[tuple[x, y: int32,
    onCurve: bool]] =
  result = @[]
  for p in o.contours[ci].points:
    result.add((p.x, p.y, p.onCurve))

proc findExtreme(o: GlyphOutline, wantTop: bool,
    asc, desc: var int32): tuple[ci, pi, y: int, ok: bool] =
  var bestY: int32
  var has = false
  var bci = -1
  var bpi = -1
  for ci, c in o.contours:
    if c.points.len <= 2:
      continue
    for pi, p in c.points:
      asc = max(asc, p.y)
      desc = min(desc, p.y)
      if not has:
        bestY = p.y
        bci = ci
        bpi = pi
        has = true
      elif wantTop and p.y > bestY:
        bestY = p.y
        bci = ci
        bpi = pi
      elif not wantTop and p.y < bestY:
        bestY = p.y
        bci = ci
        bpi = pi
  if not has:
    return (0, 0, 0, false)
  # "last contour" rule: skrifa keeps the last contour holding the
  # extremum; our scan already prefers later hits on strict >/ <,
  # matching it for single-extremum glyphs.
  (bci, bpi, int(bestY), true)

proc computeDefaultBlues*(f: ShaperFont,
    upem: int32): seq[UnscaledBlue] =
  let flatThresh = upem div 14
  result = @[]
  for (bstr, zones) in latinBlues:
    var asc = low(int32)
    var desc = high(int32)
    var flats = newSeq[int32]()
    var rounds = newSeq[int32]()
    for cluster in strutils.split(bstr, " "):
      if cluster.len == 0:
        continue
      var bestY = 0i32
      var hasBest = false
      var bestRound = false
      for r in cluster.runes:
        let (ok, o) = outlineOf(f, uint32(r))
        if not ok:
          continue
        if o.contours.len == 0:
          continue
        var anyPts = 0
        for c in o.contours:
          anyPts += c.points.len
        if anyPts <= 2:
          continue
        let wantTop = hasZone(zones, bzTop)
        var cAsc = asc
        var cDesc = desc
        let (ci, pi, y, ok2) = findExtreme(o, wantTop, cAsc, cDesc)
        asc = max(asc, cAsc)
        desc = min(desc, cDesc)
        if not ok2:
          continue
        let pts = contourPoints(o, ci)
        let n = pts.len
        let bx = pts[pi].x
        var by = pts[pi].y
        # walk neighbours to classify flat vs round
        var segFirst = pi
        var segLast = pi
        var onFirst = -1
        var onLast = -1
        if pts[pi].onCurve:
          onFirst = pi
          onLast = pi
        var ix = (pi - 1 + n) mod n
        var guard = 0
        while guard < n:
          inc guard
          let d = abs(pts[ix].y - by)
          if d > 5 and abs(pts[ix].x - bx) <= 20 * d:
            break
          segFirst = ix
          if pts[ix].onCurve:
            onFirst = ix
            if onLast < 0:
              onLast = ix
          if ix == pi:
            break
          ix = (ix - 1 + n) mod n
        ix = (pi + 1) mod n
        guard = 0
        while guard < n:
          inc guard
          let d = abs(pts[ix].y - by)
          if d > 5 and abs(pts[ix].x - bx) <= 20 * d:
            break
          segLast = ix
          if pts[ix].onCurve:
            onLast = ix
            if onFirst < 0:
              onFirst = ix
          if ix == pi:
            break
          ix = (ix + 1) mod n
        var isRound = false
        if onFirst >= 0 and onLast >= 0:
          let flat = abs(pts[onLast].x - pts[onFirst].x)
          if flat <= flatThresh:
            # need off-curve inside?
            var hasOff = false
            var k = segFirst
            var g2 = 0
            while g2 <= n:
              inc g2
              if not pts[k].onCurve:
                hasOff = true
                break
              if k == segLast:
                break
              k = (k + 1) mod n
            if hasOff or not pts[segFirst].onCurve or
                not pts[segLast].onCurve:
              isRound = true
          else:
            isRound = false
        else:
          isRound = not pts[segFirst].onCurve or
            not pts[segLast].onCurve
        if isRound and hasZone(zones, bzNeutral):
          continue
        if not hasBest:
          bestY = by
          bestRound = isRound
          hasBest = true
        else:
          if wantTop:
            if by > bestY:
              bestY = by
              bestRound = isRound
          else:
            if by < bestY:
              bestY = by
              bestRound = isRound
      if hasBest:
        if bestRound:
          rounds.add(bestY)
        else:
          flats.add(bestY)
    if flats.len == 0 and rounds.len == 0:
      continue
    # insertion sort
    for i in 1 ..< flats.len:
      var j = i
      while j > 0 and flats[j] < flats[j-1]:
        swap(flats[j], flats[j-1])
        dec j
    for i in 1 ..< rounds.len:
      var j = i
      while j > 0 and rounds[j] < rounds[j-1]:
        swap(rounds[j], rounds[j-1])
        dec j
    var bRef, bShoot: int32
    if flats.len == 0:
      bRef = rounds[rounds.len div 2]
      bShoot = bRef
    elif rounds.len == 0:
      bRef = flats[flats.len div 2]
      bShoot = bRef
    else:
      bRef = flats[flats.len div 2]
      bShoot = rounds[rounds.len div 2]
    if bShoot != bRef:
      let overRef = bShoot > bRef
      if hasZone(zones, bzTop) xor overRef:
        let v = (bShoot + bRef) div 2
        bRef = v
        bShoot = v
    var keep = zones and (bzTop or bzSubTop or bzNeutral)
    if hasZone(zones, bzXHeight):
      keep = keep or bzAdjustment
    result.add(UnscaledBlue(position: bRef, overshoot: bShoot,
      ascender: asc, descender: desc, zones: keep))
    if result.len >= 8:
      break
  # sort bottom-to-top, adjust tops (ports blues.rs)
  let n = result.len
  if n == 0:
    return
  var order = newSeq[int](n)
  for i in 0 ..< n:
    order[i] = i
  for i in 1 ..< n:
    var j = i
    while j > 0:
      let a = result[order[j-1]]
      let b = result[order[j]]
      let av = if hasZone(a.zones, bzTop) or
          hasZone(a.zones, bzSubTop): a.position else: a.overshoot
      let bv = if hasZone(b.zones, bzTop) or
          hasZone(b.zones, bzSubTop): b.position else: b.overshoot
      if bv >= av:
        break
      swap(order[j], order[j-1])
      dec j
  var sorted = newSeq[UnscaledBlue](n)
  for i, oi in order:
    sorted[i] = result[oi]
  result = sorted
  for i in 0 ..< n - 1:
    let a = result[i]
    let b = result[i+1]
    let av = if hasZone(a.zones, bzTop) or
        hasZone(a.zones, bzSubTop): a.overshoot else: a.position
    let bv = if hasZone(b.zones, bzTop) or
        hasZone(b.zones, bzSubTop): b.overshoot else: b.position
    if av > bv:
      if hasZone(a.zones, bzTop) or hasZone(a.zones, bzSubTop):
        result[i].overshoot = bv
      else:
        result[i].position = bv

proc computeUnscaled*(f: ShaperFont): UnscaledStyleMetrics =
  let upem = int32(f.unitsPerEm)
  let (hw, vw) = (computeWidths(f, upem).h, computeWidths(f, upem).v)
  # computeWidths called twice; cheap enough for now (few glyphs).
  let blues = computeDefaultBlues(f, upem)
  var digits = newSeq[int32]()
  var same = true
  var first = 0i32
  var hasFirst = false
  for ch in "0123456789":
    let gid = f.nominalGlyph(uint32(ord(ch)))
    if gid.isNone:
      continue
    let adv = f.font.hAdvance(gid.get.value) +
      f.font.hAdvanceDelta(gid.get.value, f.varCoords)
    if not hasFirst:
      first = adv
      hasFirst = true
    elif adv != first:
      same = false
      break
  result = UnscaledStyleMetrics(digitsSameWidth: same,
    axes: [
      UnscaledAxisMetrics(dim: dimHorizontal, widths: hw[1],
        widthMetrics: hw[0], blues: @[]),
      UnscaledAxisMetrics(dim: dimVertical, widths: vw[1],
        widthMetrics: vw[0], blues: blues),
    ])

proc scaleAxis*(dim: Dimension, widths: seq[int32],
    wm: WidthMetrics, blues: seq[UnscaledBlue],
    s: var HintScale): ScaledAxisMetrics =
  result = ScaledAxisMetrics(dim: dim)
  if dim == dimHorizontal:
    result.scale = s.xScale
    result.delta = s.xDelta
  else:
    result.scale = s.yScale
    result.delta = s.yDelta
  result.widthMetrics = wm
  if widths.len == 0:
    let sc = fixedMul(result.scale, wm.standardWidth)
    result.widths.add(ScaledWidth(scaled: sc, fitted: sc))
  else:
    for w in widths:
      let sc = fixedMul(result.scale, w)
      result.widths.add(ScaledWidth(scaled: sc, fitted: sc))
  result.widthMetrics.isExtraLight =
    fixedMul(wm.standardWidth, result.scale) < 40
  if dim == dimVertical:
    for b in blues:
      let sp = fixedMul(result.scale, b.position) + result.delta
      let so = fixedMul(result.scale, b.overshoot) + result.delta
      var sb = ScaledBlue(posScaled: sp, posFitted: sp,
        shootScaled: so, shootFitted: so, zones: b.zones,
        active: false)
      let dist = fixedMul(b.position - b.overshoot, result.scale)
      if dist >= -48 and dist <= 48:
        var d = abs(dist)
        if d < 32: d = 0
        elif d < 48: d = 32
        else: d = 64
        if dist < 0: d = -d
        sb.posFitted = pixRound(sp)
        sb.shootFitted = sb.posFitted - d
        sb.active = true
      result.blues.add(sb)
    for i in 0 ..< result.blues.len:
      let b = result.blues[i]
      if not hasZone(b.zones, bzSubTop) or not b.active:
        continue
      for b2 in result.blues:
        if hasZone(b2.zones, bzSubTop) or not b2.active:
          continue
        if b2.posFitted <= b.shootFitted and
            b2.shootFitted >= b.posFitted:
          result.blues[i].active = false
          break

proc scaleStyle*(u: UnscaledStyleMetrics,
    s: HintScale): ScaledStyleMetrics =
  var sc = s
  # y-scale blue adjustment (ports scale_default_axis_metrics)
  for b in u.axes[1].blues:
    if hasZone(b.zones, bzAdjustment):
      let scaled = fixedMul(sc.yScale, b.overshoot)
      let fitted = (scaled + 40) and (not 63)
      if scaled != fitted:
        let ns = fixedMulDiv(sc.yScale, fitted, scaled)
        var maxH = sc.unitsPerEm
        for b2 in u.axes[1].blues:
          maxH = max(maxH, b2.ascender)
          maxH = max(maxH, -b2.descender)
        var dist = abs(fixedMul(maxH, ns - sc.yScale))
        dist = dist and (not 127)
        if dist == 0:
          sc.yScale = ns
      break
  result = ScaledStyleMetrics(scale: sc)
  result.axes[0] = scaleAxis(dimHorizontal, u.axes[0].widths,
    u.axes[0].widthMetrics, u.axes[0].blues, sc)
  result.axes[1] = scaleAxis(dimVertical, u.axes[1].widths,
    u.axes[1].widthMetrics, u.axes[1].blues, sc)

# --- edge computation (needs scaled metrics) ---

proc computeEdges*(a: var Axis, m: ScaledAxisMetrics,
    topToBottom: bool, yScale: int32) =
  a.edges = @[]
  let sc = m.scale
  let segLenThresh =
    if a.dim == dimHorizontal: fixedDiv(64, yScale) else: 0
  let segWidthThresh = fixedDiv(32, sc)
  var initThresh = m.widthMetrics.edgeDistThresh
  const maxE = 64 div 4
  var edgeDist: int32
  let t = fixedMul(initThresh, sc)
  if t > maxE:
    edgeDist = fixedDiv(maxE, sc)
  else:
    edgeDist = initThresh
  for si in 0 ..< a.segments.len:
    let seg = a.segments[si]
    if int32(seg.height) < segLenThresh or
        int32(seg.delta) > segWidthThresh or seg.dir == adNone:
      continue
    if seg.serifIx >= 0 and 2 * int32(seg.height) < 3 * segLenThresh:
      continue
    var best = -1
    for ei in 0 ..< a.edges.len:
      let e = a.edges[ei]
      if abs(int32(seg.pos) - int32(e.fpos)) < edgeDist and
          e.dir == seg.dir:
        best = ei
        break
    if best >= 0:
      a.appendSegToEdge(si, best)
    else:
      let opos = fixedMul(int32(seg.pos), sc)
      let e = Edge(fpos: seg.pos, opos: opos, pos: opos,
        dir: seg.dir, firstIx: si, lastIx: si)
      var ttb = topToBottom
      if a.dim == dimHorizontal:
        ttb = false
      a.insertEdge(e, ttb)
      a.segments[si].edgeNextIx = si
  # single-point directionless segments
  for si in 0 ..< a.segments.len:
    if a.segments[si].dir != adNone:
      continue
    for ei in 0 ..< a.edges.len:
      if abs(int32(a.segments[si].pos) -
          int32(a.edges[ei].fpos)) < edgeDist:
        a.appendSegToEdge(si, ei)
        break
  # link segments to edges
  for ei in 0 ..< a.edges.len:
    var ix = a.edges[ei].firstIx
    let last = a.edges[ei].lastIx
    while true:
      a.segments[ix].edgeIx = ei
      if ix == last:
        break
      ix = a.segments[ix].edgeNextIx
  # edge properties
  for ei in 0 ..< a.edges.len:
    var roundN = 0
    var straightN = 0
    var six = a.edges[ei].firstIx
    let last = a.edges[ei].lastIx
    while true:
      let seg = a.segments[six]
      if (seg.flags and tfRound) != 0: inc roundN
      else: inc straightN
      var isSerif = false
      if seg.serifIx >= 0:
        let sr = a.segments[seg.serifIx]
        if sr.edgeIx >= 0 and sr.edgeIx != ei:
          isSerif = true
      if isSerif or (seg.linkIx >= 0 and
          a.segments[seg.linkIx].edgeIx >= 0):
        if isSerif:
          let se = seg.serifIx
          let ee = a.segments[se].edgeIx
          a.edges[ei].serifIx = ee
          if ee >= 0:
            a.edges[ee].flags = a.edges[ee].flags or tfSerif
        else:
          let se = seg.linkIx
          let ee = a.segments[se].edgeIx
          # choose nearer of segment/edge delta
          var use = ee
          if ee >= 0 and se >= 0:
            let ed = abs(int32(a.edges[ei].fpos) -
              int32(a.edges[ee].fpos))
            let sd = abs(int32(seg.pos) - int32(a.segments[se].pos))
            if sd >= ed:
              use = ee
            else:
              use = a.segments[se].edgeIx
          a.edges[ei].linkIx = use
      if six == last:
        break
      six = a.segments[six].edgeNextIx
    a.edges[ei].flags = tfNormal
    if roundN > 0 and roundN >= straightN:
      a.edges[ei].flags = a.edges[ei].flags or tfRound
    if a.edges[ei].serifIx >= 0 and a.edges[ei].linkIx >= 0:
      a.edges[ei].serifIx = -1
  for e in a.edges.mitems:
    if e.linkIx < -1: e.linkIx = -1
    if e.serifIx < -1: e.serifIx = -1

proc computeBlueEdges*(a: var Axis, s: HintScale,
    ublues: seq[UnscaledBlue], sblues: seq[ScaledBlue]) =
  if a.dim != dimVertical:
    return
  let axScale = s.yScale
  let initBest = min(fixedMul(s.unitsPerEm div 40, axScale), 32)
  for e in a.edges.mitems:
    var best = -1
    var bestShoot = false
    var bestNeutral = false
    var bestDist = initBest
    for bi in 0 ..< ublues.len:
      let ub = ublues[bi]
      let sb = sblues[bi]
      if not sb.active:
        continue
      let isTop = isTopLike(ub.zones)
      let isNeutral = hasZone(ub.zones, bzNeutral)
      let isMajor = e.dir == a.majorDir
      if isTop xor isMajor or isNeutral:
        let dist = abs(fixedMul(int32(e.fpos) - ub.position,
          axScale))
        if dist < bestDist:
          bestDist = dist
          best = bi
          bestNeutral = isNeutral
          bestShoot = false
        if (e.flags and tfRound) != 0 and dist != 0 and
            not isNeutral:
          let under = int32(e.fpos) < ub.position
          if isTop xor under:
            let d2 = abs(fixedMul(int32(e.fpos) - ub.overshoot,
              axScale))
            if d2 < bestDist:
              bestDist = d2
              best = bi
              bestNeutral = isNeutral
              bestShoot = true
    if best >= 0:
      e.hasBlue = true
      e.blueIx = best
      e.blueIsShoot = bestShoot
      if bestShoot:
        e.bluePos = sblues[best].shootFitted
      else:
        e.bluePos = sblues[best].posFitted
      if bestNeutral:
        e.flags = e.flags or tfNeutral
