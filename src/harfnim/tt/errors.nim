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
    teDefinitionTooLarge
    teCallStackOverflow
    teCallStackUnderflow
    teInvalidStorageIndex
    teInvalidCvtIndex
    teInvalidPointIndex
    teInvalidPointRange
    teInvalidContourIndex
    teInvalidZonePointer
    teInvalidZoneIndex
    teInvalidReference
    teNestedDefinition
    teExceededMaxCallDepth
    teExceededMaxFunctionDefs
    teInvalidOpcode
    teUnhandledOpcode
    teDivideByZero
    teNegativeLoopCounter
    teInvalidJump
    teExceededExecutionBudget
    teUnexpectedEndOfBytecode
    teMissingProgram
    teNoVariationData

  TtError* = object of CatchableError
    kind*: TtErrorKind
    pc*: int = -1
    opcode*: int = -1
    program*: int = -1

proc ttFail*(kind: TtErrorKind): ref TtError =
  ## Raises interpreter faults (engine maps them to outline state
  ## per pedantic mode at program boundaries in A3).
  var e = newException(TtError, "truetype interpreter fault")
  e.kind = kind
  e

proc failAt*(kind: TtErrorKind, pc = -1, opcode = -1,
    program = -1): ref TtError =
  ## Same fault with decode context attached (program/pc/opcode at
  ## the failing instruction, mirroring skrifa `HintError`).
  var e = newException(TtError, "truetype interpreter fault")
  e.kind = kind
  e.pc = pc
  e.opcode = opcode
  e.program = program
  e
