## Autohinter segment extraction over harfnim outlines (font units).
##
## Analysis only: no vertex is moved, no shaping state is touched.
## Square glyphs yield two segments per axis; diagonals and curves
## yield none.

import std/unittest

import harfnim

proc square(): GlyphOutline =
  var b = OutlineBuilder()
  discard b.collectInto(proc(cb: proc(op: DrawOp) {.closure.}): bool =
    cb(DrawOp(kind: moveTo, to: (0i32, 0i32)))
    cb(DrawOp(kind: lineTo, to: (400i32, 0i32)))
    cb(DrawOp(kind: lineTo, to: (400i32, 500i32)))
    cb(DrawOp(kind: lineTo, to: (0i32, 500i32)))
    cb(DrawOp(kind: closePath))
    true)
  b.finish()

test "direction follows the long arm":
  check hintDir(100, 0) == hdRight
  check hintDir(-100, 0) == hdLeft
  check hintDir(0, 100) == hdUp
  check hintDir(0, -100) == hdDown
  check hintDir(10, 10) == hdNone
  check hintDir(100, 5) == hdRight
  check hintDir(5, 100) == hdUp
  check isOpposite(hdUp, hdDown)
  check isOpposite(hdLeft, hdRight)
  check not isOpposite(hdUp, hdRight)

test "square yields two segments per axis":
  let ax = extractSegments(square())
  check ax.horizontal.len == 2
  check ax.vertical.len == 2
  # Vertical stems: x = 0 and x = 400, spanning the full height.
  check ax.horizontal[0].pos == 400
  check ax.horizontal[0].minCoord == 0
  check ax.horizontal[0].maxCoord == 500
  check ax.horizontal[0].height == 500
  check ax.horizontal[1].pos == 0
  # Horizontal bars: y = 0 and y = 500, spanning the full width.
  check ax.vertical[0].pos == 0
  check ax.vertical[0].minCoord == 0
  check ax.vertical[0].maxCoord == 400
  check ax.vertical[1].pos == 500

test "triangle diagonals yield no segments":
  var b = OutlineBuilder()
  discard b.collectInto(proc(cb: proc(op: DrawOp) {.closure.}): bool =
    cb(DrawOp(kind: moveTo, to: (0i32, 0i32)))
    cb(DrawOp(kind: lineTo, to: (500i32, 0i32)))
    cb(DrawOp(kind: lineTo, to: (250i32, 700i32)))
    cb(DrawOp(kind: closePath))
    true)
  let ax = extractSegments(b.finish())
  # Only the base bar qualifies; the two diagonals are skipped.
  check ax.horizontal.len == 0
  check ax.vertical.len == 1
  check ax.vertical[0].pos == 0
  check ax.vertical[0].height == 500

test "curves never form segments":
  var b = OutlineBuilder()
  discard b.collectInto(proc(cb: proc(op: DrawOp) {.closure.}): bool =
    cb(DrawOp(kind: moveTo, to: (0i32, 0i32)))
    cb(DrawOp(kind: quadraticTo, qCtrl: (200i32, 300i32),
      qTo: (400i32, 0i32)))
    cb(DrawOp(kind: closePath))
    true)
  let ax = extractSegments(b.finish())
  # The curve halves touch off-curve controls, so neither qualifies;
  # the straight close (400,0)->(0,0) is a genuine bar and is kept.
  check ax.horizontal.len == 0
  check ax.vertical.len == 1
  check ax.vertical[0].pos == 0
  check ax.vertical[0].height == 400
