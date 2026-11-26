## Per-size TrueType instance state (Phase A2).
##
## Ports the state half of skrifa `HintInstance`: buffer sizing from
## `maxp` limits, CVT scaling to device pixels, default retained
## graphics. Running `fpgm`/`prep` and glyph programs needs the A3
## dispatch loop and arrives next; everything here is execution-free
## and fully testable in isolation.

import ./errors
import ./tables
import ./graphics
import ./store
import ./stack
import ./defs
import ../autohint/types

export tables
export graphics
export store
export stack
export defs

type
  TtInstance* = object
    funcs*: DefMap
      ## Mutable during fpgm/prep; frozen for glyph programs (A3).
    instrs*: DefMap
    cvt*: TtCvt
      ## Scaled to 26.6 device pixels at the instance ppem.
    storage*: TtStorage
    graphics*: TtRetained
    twilightPoints*: int
    maxStack*: int

proc setupInstance*(t: BytecodeTables, xScale, ppem: int32,
    target: Target): TtInstance =
  ## Sizes all per-size buffers and scales the CVT. Mirrors
  ## `HintInstance::setup` minus variations (cvar deltas arrive with
  ## the A3 engine; the default instance has no deltas).
  result.funcs = newDefMap(int(t.limits.maxFunctionDefs), true)
  result.instrs = newDefMap(int(t.limits.maxInstructionDefs), true)
  result.cvt = TtCvt(vals: scaleCvt(t.cvt, xScale))
  result.storage = newStorage(int(t.limits.maxStorage))
  result.graphics = defaultRetained(xScale, ppem, target)
  result.twilightPoints = int(t.limits.maxTwilightPoints)
  result.maxStack = int(t.limits.maxStackElements)
