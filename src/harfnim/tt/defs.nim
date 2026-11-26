## Function and instruction definitions (Phase A2).
##
## Ports skrifa `definition.rs`: FDEF/IDEF entries mapping a key
## (function number or opcode) to a code range in the font program.
## `mutable` mirrors DefinitionMap::Ref/Mut: the glyph program may
## never define functions.

import ./errors

type
  TtDef* = object
    start*, stop*: int
    key*: int32
    program*: int
      ## 0 = font, 1 = control value, 2 = glyph.
    active*: bool

  DefMap* = object
    defs*: seq[TtDef]
    mutable*: bool

proc newDefMap*(cap: int, mutable: bool): DefMap =
  result.defs = newSeq[TtDef](cap)
  result.mutable = mutable

proc reset*(m: var DefMap) =
  if m.mutable:
    for d in m.defs.mitems:
      d = TtDef()

proc allocate*(m: var DefMap, key: int32): int =
  ## Returns the slot index for a new definition with `key`, reusing
  ## an active entry with the same key (override is legal). Raises on
  ## a read-only map or when no slot is free.
  if not m.mutable:
    raise ttFail(teDefinitionInGlyphProgram)
  if key >= 0 and int(key) < m.defs.len:
    let d = addr m.defs[int(key)]
    if not d.active or d.key == key:
      d[] = TtDef(start: 0, stop: 0, key: key, program: 0,
        active: true)
      return int(key)
  var fallback = -1
  for i in countdown(m.defs.high, 0):
    if m.defs[i].active and m.defs[i].key == key:
      fallback = i
      break
    if not m.defs[i].active and fallback < 0:
      fallback = i
  if fallback < 0:
    raise ttFail(teTooManyDefinitions)
  m.defs[fallback] = TtDef(start: 0, stop: 0, key: key, program: 0,
    active: true)
  fallback

proc lookup*(m: DefMap, key: int32): int =
  ## Returns the slot index holding `key`, else raises.
  if key >= 0 and int(key) < m.defs.len:
    let d = m.defs[int(key)]
    if d.active and d.key == key:
      return int(key)
  for i in countdown(m.defs.high, 0):
    if m.defs[i].active and m.defs[i].key == key:
      return i
  raise ttFail(teInvalidDefinition)
