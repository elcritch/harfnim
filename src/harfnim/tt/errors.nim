## TrueType interpreter errors (Phase A2).
##
## Mirrors skrifa `HintErrorKind` (reported by read-fonts as
## `HintError`). Only variants reachable from the execution core and
## state setup live here; the dispatch loop (A3) extends this enum.

type
  TtErrorKind* = enum
    teValueStackOverflow
    teValueStackUnderflow
    teInvalidStackValue
    teInvalidDefinition
    teTooManyDefinitions
    teDefinitionInGlyphProgram
    teCallStackOverflow
    teCallStackUnderflow
    teInvalidStorageIndex
    teInvalidCvtIndex
    teInvalidPointIndex
    teInvalidContourIndex
    teInvalidZonePointer
    teInvalidReference
    teNestedDefinition
    teExceededMaxCallDepth
    teExceededMaxFunctionDefs
    teInvalidOpcode
    teMissingProgram
    teNoVariationData

  TtError* = object of CatchableError
    kind*: TtErrorKind

proc ttFail*(kind: TtErrorKind): ref TtError =
  ## Raises interpreter faults (engine maps them to outline state
  ## per pedantic mode at program boundaries in A3).
  var e = newException(TtError, "truetype interpreter fault")
  e.kind = kind
  e
