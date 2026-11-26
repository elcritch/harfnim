## Round-state differential tests (vectors from skrifa).

import std/unittest

import harfnim/tt/round

proc checkMode(mode: TtRoundMode, cases: openArray[(int32, int32)]) =
  var s = defaultRoundState()
  s.mode = mode
  for (v, expected) in cases:
    check roundDist(s, v) == expected

test "round to grid":
  checkMode(rmGrid, [(0i32, 0i32), (32, 64), (-32, -64), (64, 64),
    (50, 64)])

test "round to half grid":
  checkMode(rmHalfGrid, [(0i32, 32i32), (32, 32), (-32, -32), (64, 96),
    (50, 32)])

test "round to double grid":
  checkMode(rmDoubleGrid, [(0i32, 0i32), (32, 32), (-32, -32), (64, 64),
    (50, 64)])

test "round down to grid":
  checkMode(rmDownToGrid, [(0i32, 0i32), (32, 0), (-32, 0), (64, 64),
    (50, 0)])

test "round up to grid":
  checkMode(rmUpToGrid, [(0i32, 0i32), (32, 64), (-32, -64), (64, 64),
    (50, 64)])

test "round off":
  checkMode(rmOff, [(0i32, 0i32), (32, 32), (-32, -32), (64, 64),
    (50, 50)])

test "extreme values do not fault":
  for mode in [rmGrid, rmHalfGrid, rmDoubleGrid, rmDownToGrid,
      rmUpToGrid, rmOff]:
    var s = defaultRoundState()
    s.mode = mode
    discard roundDist(s, low(int32))
  var sup = TtRoundState(mode: rmSuper, threshold: high(int32),
    phase: low(int32), period: low(int32))
  discard roundDist(sup, high(int32))
  discard roundDist(sup, low(int32))
  var sup45 = TtRoundState(mode: rmSuper45, threshold: high(int32),
    phase: low(int32), period: -1)
  discard roundDist(sup45, high(int32))
  discard roundDist(sup45, low(int32))
