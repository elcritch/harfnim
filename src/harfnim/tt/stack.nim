## Interpreter stacks (Phase A2).
##
## Ports skrifa `value_stack.rs` (operand stack with pedantic
## underflow rules plus PUSH/DUP/SWAP/CINDEX/MINDEX/ROLL/CLEAR) and
## `call_stack.rs` (32-deep FDEF/IDEF invocation records).

import ./errors

type
  ValueStack* = object
    ## Bounded operand stack. Underflow pushes 0 outside pedantic
    ## mode; overflow always faults.
    buf*: seq[int32]
    len*: int
    pedantic*: bool

proc newValueStack*(cap: int, pedantic: bool): ValueStack =
  ValueStack(buf: newSeq[int32](cap), len: 0, pedantic: pedantic)

proc depth*(s: ValueStack): int = s.len

proc push*(s: var ValueStack, v: int32) =
  if s.len >= s.buf.len:
    raise ttFail(teValueStackOverflow)
  s.buf[s.len] = v
  inc s.len

proc peek*(s: ValueStack): tuple[has: bool, v: int32] =
  if s.len > 0: (true, s.buf[s.len - 1]) else: (false, 0)

proc pop*(s: var ValueStack): int32 =
  if s.len > 0:
    dec s.len
    s.buf[s.len]
  elif s.pedantic:
    raise ttFail(teValueStackUnderflow)
  else:
    0

proc clear*(s: var ValueStack) =
  s.len = 0

proc dup*(s: var ValueStack) =
  let (has, v) = s.peek()
  if has:
    s.push(v)
  elif s.pedantic:
    raise ttFail(teValueStackUnderflow)
  else:
    s.push(0)

proc swap*(s: var ValueStack) =
  let a = s.pop()
  let b = s.pop()
  s.push(a)
  s.push(b)

proc copyIndex*(s: var ValueStack) =
  ## CINDEX: copy the indexed element to the top (consuming the count
  ## slot, mirroring skrifa `copy_index`).
  if s.len == 0:
    raise ttFail(teValueStackUnderflow)
  let top = s.len - 1
  let ix = s.buf[top]
  if ix < 0 or top - int(ix) < 0:
    raise ttFail(teValueStackUnderflow)
  s.buf[top] = s.buf[top - int(ix)]

proc moveIndex*(s: var ValueStack) =
  ## MINDEX: move the indexed element to the top (consuming the count).
  if s.len == 0:
    raise ttFail(teValueStackUnderflow)
  let top = s.len - 1
  let ix = s.buf[top]
  if ix < 0 or top - int(ix) < 0:
    raise ttFail(teValueStackUnderflow)
  if top == 0:
    # Single-element stack: new_top - 1 underflows (matches skrifa).
    raise ttFail(teValueStackUnderflow)
  let el = top - int(ix)
  let v = s.buf[el]
  for i in el + 1 ..< s.len:
    s.buf[i - 1] = s.buf[i]
  s.buf[top - 1] = v
  dec s.len

proc popUsize*(s: var ValueStack): int =
  ## Pops an index operand (negative values stay negative; callers
  ## bounds-check, mirroring skrifa `pop_usize` + `in_bounds`).
  int(s.pop())

proc popCountChecked*(s: var ValueStack): int =
  ## Pops a loop/delta count: negative is an error in pedantic mode,
  ## clamped to zero otherwise (fuzzer-hardened, see skrifa).
  let v = s.pop()
  if v < 0 and s.pedantic:
    raise ttFail(teInvalidStackValue)
  max(v, 0)

proc applyUnary*(s: var ValueStack, op: proc(a: int32): int32) =
  ## Pops one value, pushes `op(value)` (underflow yields zero outside
  ## pedantic mode, mirroring skrifa `apply_unary`).
  let a = s.pop()
  s.push(op(a))

proc applyBinary*(s: var ValueStack, op: proc(a, b: int32): int32) =
  ## Pops `b` then `a`, pushes `op(a, b)` (mirrors `apply_binary`).
  let b = s.pop()
  let a = s.pop()
  s.push(op(a, b))

proc pushOps*(s: var ValueStack, ops: openArray[int32]) =
  ## Pushes decoded PUSHB/PUSHW/NPUSHB/NPUSHW operands atomically:
  ## overflow faults before pushing anything (mirrors skrifa
  ## `push_inline_operands` slice semantics).
  if s.len + ops.len > s.buf.len:
    raise ttFail(teValueStackOverflow)
  for v in ops:
    s.buf[s.len] = v
    inc s.len

proc roll*(s: var ValueStack) =
  let a = s.pop()
  let b = s.pop()
  let c = s.pop()
  s.push(b)
  s.push(a)
  s.push(c)

const maxCallDepth* = 32

type
  CallRecord* = object
    callerProgram*: int
    returnPc*: int
    count*: int
    defProgram*: int
    defStart*: int
    defEnd*: int
    defKey*: int32

  CallStack* = object
    records*: array[maxCallDepth, CallRecord]
    len*: int

proc clear*(s: var CallStack) =
  s.len = 0

proc pushCall*(s: var CallStack, r: CallRecord) =
  if s.len >= maxCallDepth:
    raise ttFail(teCallStackOverflow)
  s.records[s.len] = r
  inc s.len

proc peekCall*(s: CallStack): tuple[has: bool, r: CallRecord] =
  if s.len > 0: (true, s.records[s.len - 1])
  else: (false, CallRecord())

proc popCall*(s: var CallStack): CallRecord =
  if s.len == 0:
    raise ttFail(teCallStackUnderflow)
  dec s.len
  s.records[s.len]
