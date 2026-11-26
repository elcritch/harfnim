## Storage area and control value table (Phase A2).
##
## Ports skrifa `storage.rs` / `cvt.rs`: bounds-checked int32 arrays.
## Copy-on-write sharing between instance and glyph runs arrives with
## the A3 engine; these are the plain owned backing stores plus the
## per-size CVT scaling from `HintInstance::setup`.

import ./errors
import ../autohint/types

type
  TtStorage* = object
    vals*: seq[int32]

  TtCvt* = object
    vals*: seq[int32]
      ## 26.6 device pixels at the instance ppem.

proc newStorage*(cap: int): TtStorage =
  TtStorage(vals: newSeq[int32](cap))

proc len*(s: TtStorage): int = s.vals.len

proc get*(s: TtStorage, ix: int): int32 =
  if ix < 0 or ix >= s.vals.len:
    raise ttFail(teInvalidStorageIndex)
  s.vals[ix]

proc set*(s: var TtStorage, ix: int, v: int32) =
  if ix < 0 or ix >= s.vals.len:
    raise ttFail(teInvalidStorageIndex)
  s.vals[ix] = v

proc newCvt*(cap: int): TtCvt =
  TtCvt(vals: newSeq[int32](cap))

proc len*(c: TtCvt): int = c.vals.len

proc get*(c: TtCvt, ix: int): int32 =
  if ix < 0 or ix >= c.vals.len:
    raise ttFail(teInvalidCvtIndex)
  c.vals[ix]

proc set*(c: var TtCvt, ix: int, v: int32) =
  if ix < 0 or ix >= c.vals.len:
    raise ttFail(teInvalidCvtIndex)
  c.vals[ix] = v

proc scaleCvt*(raw: openArray[int16], scale: int32): seq[int32] =
  ## Converts font-unit CVT entries to 26.6 device pixels:
  ## `cvt*64` then `* Fixed(scale>>6)`, mirroring FreeType's
  ## `Update_CVT` via `HintInstance::setup`.
  result = newSeq[int32](raw.len)
  let sc = scale shr 6
  for i, v in raw:
    result[i] = fixedMul(int32(v) * 64, sc)
