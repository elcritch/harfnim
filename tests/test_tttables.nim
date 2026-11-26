## Bytecode table plumbing: maxp profile, gasp ranges, cvt parsing,
## interpreter preference. Fully synthetic byte images, no font file.

import std/unittest

import harfnim

proc maxp10(): seq[uint8] =
  ## maxp v1.0 with distinctive limit values.
  @[0x00u8, 0x01, 0x00, 0x00,
    0x00, 0x0A, # numGlyphs = 10
    0x00, 0x64, # maxPoints = 100
    0x00, 0x08, # maxContours = 8
    0x00, 0xC8, # maxCompositePoints = 200
    0x00, 0x04, # maxCompositeContours = 4
    0x00, 0x02, # maxZones = 2
    0x00, 0x20, # maxTwilightPoints = 32
    0x00, 0x30, # maxStorage = 48
    0x00, 0x10, # maxFunctionDefs = 16
    0x00, 0x14, # maxInstructionDefs = 20
    0x01, 0x00, # maxStackElements = 256
    0x00, 0x40, # maxSizeOfInstructions = 64
    0x00, 0x05, # maxComponentElements = 5
    0x00, 0x03] # maxComponentDepth = 3

test "maxp v1.0 profile parses":
  let (ok, lim) = parseMaxpLimits(maxp10())
  check ok
  check lim.numGlyphs == 10
  check lim.maxPoints == 100
  check lim.maxZones == 2
  check lim.maxTwilightPoints == 32
  check lim.maxStorage == 48
  check lim.maxFunctionDefs == 16
  check lim.maxStackElements == 256
  check lim.maxComponentDepth == 3

test "maxp v0.5 carries numGlyphs only":
  let (ok, lim) = parseMaxpLimits(
    @[0x00u8, 0x00, 0x50, 0x00, 0x00, 0x07])
  check ok
  check lim.numGlyphs == 7
  check lim.maxStorage == 0

test "short maxp is rejected":
  check not parseMaxpLimits(@[0x00u8, 0x01, 0x00]).ok
  check not parseMaxpLimits(@[]).ok
  # v1.0 header but truncated profile
  check not parseMaxpLimits(
    @[0x00u8, 0x01, 0x00, 0x00, 0x00, 0x01, 0x00]).ok

test "gasp ranges parse":
  let (ok, ranges) = parseGasp(@[
    0x00u8, 0x01, 0x00, 0x02, # v1, 2 records
    0x00, 0x0A, 0x00, 0x0F, # <=10: gridfit|symmetric smoothing
    0xFF, 0xFF, 0x00, 0x03]) # else: dogray|gridfit
  check ok
  check ranges.len == 2
  check ranges[0].maxPpem == 10
  check ranges[0].flags == 0x000F
  check ranges[1].maxPpem == 0xFFFF
  check parseGasp(@[0x00u8, 0x01]).ok == false

test "cvt needs even length":
  let (ok, cvt) = parseCvt(@[0x00u8, 0x64, 0xFF, 0x9C])
  check ok
  check cvt == @[100i16, -100i16]
  check not parseCvt(@[0x00u8]).ok
  check parseCvt(@[]).ok

test "interpreter preference follows fpgm/prep":
  var t = BytecodeTables()
  check not preferInterpreter(t)
  t.prep = @[0xB0u8] # PUSHB_0, content irrelevant here
  check preferInterpreter(t)
  t.prep = @[]
  t.fpgm = @[0xB1u8]
  check preferInterpreter(t)

test "gasp behavior resolves ranges":
  var t = BytecodeTables(gasp: @[
    GaspRange(maxPpem: 10, flags: 0x000F),
    GaspRange(maxPpem: 0xFFFF, flags: 0x0003)])
  check gaspBehavior(t, 8) == 0x000F
  check gaspBehavior(t, 72) == 0x0003
  # Missing gasp defaults to gridfit + grayscale (FreeType rule).
  check gaspBehavior(BytecodeTables(), 16) ==
    (gaspGridfit or gaspDogray)
