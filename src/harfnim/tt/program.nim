## TrueType programs and the instruction cursor (Phase A2).
##
## Ports skrifa `program.rs`: the three programs (font, control value,
## glyph), the active-program program counter, and FDEF/IDEF enter/leave
## with loop counts. Raw byte readers and PUSH operand decoding live
## here for the A3 dispatch loop.

import ./errors
import ./stack
import ./defs

type
  TtProgram* = enum
    tpFont = 0
    tpControl = 1
    tpGlyph = 2

  TtCursor* = object
    code*: seq[uint8]
    pc*: int

  TtProgramState* = object
    code*: array[3, seq[uint8]]
    current*: TtProgram
    initial*: TtProgram
    cursor*: TtCursor
    calls*: CallStack

proc pc*(s: TtProgramState): int = s.cursor.pc

proc resetProgram*(s: var TtProgramState, p: TtProgram) =
  s.initial = p
  s.current = p
  s.cursor = TtCursor(code: s.code[ord(p)], pc: 0)
  s.calls.clear()

proc newProgramState*(fontCode, cvCode, glyphCode: seq[uint8],
    initial: TtProgram): TtProgramState =
  result.code[ord(tpFont)] = fontCode
  result.code[ord(tpControl)] = cvCode
  result.code[ord(tpGlyph)] = glyphCode
  result.resetProgram(initial)

proc readByte*(c: var TtCursor): uint8 =
  if c.pc < 0 or c.pc >= c.code.len:
    raise ttFail(teMissingProgram)
  result = c.code[c.pc]
  inc c.pc

proc readI8*(c: var TtCursor): int32 =
  cast[int8](c.readByte()).int32

proc readU16*(c: var TtCursor): int =
  let hi = int(c.readByte())
  let lo = int(c.readByte())
  hi shl 8 or lo

proc readI16*(c: var TtCursor): int32 =
  let u = c.readU16()
  if u >= 0x8000: int32(u - 0x10000) else: int32(u)

proc enterDef*(s: var TtProgramState, def: TtDef, count: int) =
  ## Jumps into a definition `count` times (mirrors
  ## `ProgramState::enter`; FDEF/LOOPCALL call sites pass the looked
  ## up definition).
  s.calls.pushCall(CallRecord(callerProgram: ord(s.current),
    returnPc: s.cursor.pc, count: count, defProgram: def.program,
    defStart: def.start, defEnd: def.stop, defKey: def.key))
  s.current = TtProgram(def.program)
  s.cursor = TtCursor(code: s.code[def.program], pc: def.start)

proc leaveDef*(s: var TtProgramState) =
  ## Returns from a definition, restarting it while loop iterations
  ## remain (mirrors `ProgramState::leave`).
  var rec = s.calls.popCall()
  if rec.count > 1:
    dec rec.count
    s.cursor.pc = rec.defStart
    s.calls.pushCall(rec)
  else:
    s.current = TtProgram(rec.callerProgram)
    s.cursor = TtCursor(code: s.code[rec.callerProgram],
      pc: rec.returnPc)
