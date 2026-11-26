## TrueType round state (Phase A2).
##
## Ports skrifa `outline/glyf/hint/round.rs`: the eight rounding modes
## plus period/phase/threshold for the super-rounders. All arithmetic
## wraps like FreeType.

import ./fixed

type
  TtRoundMode* = enum
    rmGrid
    rmHalfGrid
    rmDoubleGrid
    rmDownToGrid
    rmUpToGrid
    rmOff
    rmSuper
    rmSuper45

  TtRoundState* = object
    mode*: TtRoundMode
    threshold*: int32
    phase*: int32
    period*: int32

proc defaultRoundState*(): TtRoundState =
  TtRoundState(mode: rmGrid, threshold: 0, phase: 0, period: 64)

proc roundDist*(s: TtRoundState, d: int32): int32 =
  ## Rounds a 26.6 distance per the current mode.
  let bias = wsub(s.threshold, s.phase)
  let neg = wneg(d)
  case s.mode
  of rmHalfGrid:
    if d >= 0: max(ttFloor(d) +% 32, 0)
    else: min(wneg(ttFloor(neg) +% 32), 0)
  of rmGrid:
    if d >= 0: max(ttRound(d), 0)
    else: min(wneg(ttRound(neg)), 0)
  of rmDoubleGrid:
    if d >= 0: max(roundPad(d, 32), 0)
    else: min(wneg(roundPad(neg, 32)), 0)
  of rmDownToGrid:
    if d >= 0: max(ttFloor(d), 0)
    else: min(wneg(ttFloor(neg)), 0)
  of rmUpToGrid:
    if d >= 0: max(ttCeil(d), 0)
    else: min(wneg(ttCeil(neg)), 0)
  of rmSuper:
    if d >= 0:
      let v = wadd((wadd(d, bias) and wneg(s.period)), s.phase)
      if v < 0: s.phase else: v
    else:
      let v = wsub(wneg((wsub(bias, d) and wneg(s.period))), s.phase)
      if v > 0: wneg(s.phase) else: v
  of rmSuper45:
    if d >= 0:
      let v = wadd(wmul(wdiv(wadd(d, bias), s.period), s.period),
        s.phase)
      if v < 0: s.phase else: v
    else:
      let v = wsub(wneg(wmul(wdiv(wsub(bias, d), s.period), s.period)),
        s.phase)
      if v > 0: wneg(s.phase) else: v
  of rmOff:
    d
