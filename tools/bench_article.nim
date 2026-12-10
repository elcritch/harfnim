## Compare article shaping with HarfNim and the HarfBuzz shared library.

import std/[algorithm, monotimes, options, parseopt, strformat, strutils, times]
import harfnim/[buffer, feature, font, language, sfnt, shape]

const
  DefaultHarfBuzzLib =
    when defined(windows): "(libharfbuzz-0|libharfbuzz|harfbuzz).dll"
    elif defined(macosx): "libharfbuzz(|.0).dylib"
    else: "libharfbuzz.so(|.0)"
  HarfBuzzLib {.strdefine.} = DefaultHarfBuzzLib
  DefaultArticle = staticRead("fixtures/bench_article.txt")
  WarmupRuns = 3
  Usage = "Usage: bench_article FONT [--article:FILE] [--runs:N]"

type
  HbBlob = ptr object
  HbFace = ptr object
  HbFont = ptr object
  HbBuffer = ptr object
  HbLanguage = ptr object
  HbMemoryMode = distinct cint
  Settings = object
    fontPath, articlePath: string
    runs: int
  Workload = object
    fontData: string
    paragraphs: seq[string]
    features: seq[Feature]
    harfNimLanguage: Language
    harfBuzzLanguage: HbLanguage
  Sample = object
    fontSetup, firstPass, warmPass: int64
    glyphs: int

const HbMemoryModeReadonly = HbMemoryMode(1)

{.push importc, cdecl, dynlib: HarfBuzzLib.}
proc hb_version_string(): cstring
proc hb_blob_create(data: cstring, length: cuint, mode: HbMemoryMode,
    userData: pointer, destroy: proc(data: pointer) {.cdecl.}): HbBlob
proc hb_blob_destroy(blob: HbBlob)
proc hb_face_create(blob: HbBlob, index: cuint): HbFace
proc hb_face_destroy(face: HbFace)
proc hb_face_get_glyph_count(face: HbFace): cuint
proc hb_font_create(face: HbFace): HbFont
proc hb_font_destroy(font: HbFont)
proc hb_ot_font_set_funcs(font: HbFont)
proc hb_language_from_string(text: cstring, length: cint): HbLanguage
proc hb_buffer_create(): HbBuffer
proc hb_buffer_destroy(buffer: HbBuffer)
proc hb_buffer_reset(buffer: HbBuffer)
proc hb_buffer_add_utf8(buffer: HbBuffer, text: cstring, textLength: cint,
    itemOffset: cuint, itemLength: cint)
proc hb_buffer_set_language(buffer: HbBuffer, language: HbLanguage)
proc hb_buffer_guess_segment_properties(buffer: HbBuffer)
proc hb_buffer_get_length(buffer: HbBuffer): cuint
proc hb_shape(font: HbFont, buffer: HbBuffer, features: pointer, featureCount: cuint)
{.pop.}

proc parseSettings(): Settings =
  result.runs = 10
  for kind, key, value in getopt():
    case kind
    of cmdArgument:
      if result.fontPath.len > 0:
        quit(Usage)
      result.fontPath = key
    of cmdLongOption, cmdShortOption:
      case key
      of "h", "help":
        quit(Usage, QuitSuccess)
      of "article":
        if value.len == 0:
          quit("--article requires a text file path")
        result.articlePath = value
      of "runs":
        result.runs = parseInt(value)
        if result.runs < 1:
          quit("--runs must be positive")
      else:
        quit("unknown option " & key & "\n" & Usage)
    of cmdEnd:
      break
  if result.fontPath.len == 0:
    quit(Usage)

proc loadWorkload(settings: Settings): Workload =
  result.fontData = readFile(settings.fontPath)
  if result.fontData.len == 0 or uint64(result.fontData.len) > uint64(high(cuint)):
    quit("unsupported font file size")
  let article =
    if settings.articlePath.len == 0: DefaultArticle
    else: readFile(settings.articlePath)
  for line in article.splitLines():
    let paragraph = line.strip()
    if paragraph.len > int(high(cint)):
      quit("article contains a paragraph too long for HarfBuzz")
    if paragraph.len > 0:
      result.paragraphs.add(paragraph)
  if result.paragraphs.len == 0:
    quit("article has no non-empty lines")
  result.features = withDefaultFeatures([])
  result.harfNimLanguage = parseLanguage("en")
  result.harfBuzzLanguage = hb_language_from_string("en", 2)

proc shapeArticle(font: ShaperFont, buffer: var Buffer, workload: Workload): int =
  for paragraph in workload.paragraphs:
    buffer.reset()
    buffer.pushStr(paragraph)
    buffer.language = some(workload.harfNimLanguage)
    font.shape(buffer, workload.features)
    result += buffer.length()

proc shapeArticle(font: HbFont, buffer: HbBuffer, workload: Workload): int =
  for paragraph in workload.paragraphs:
    hb_buffer_reset(buffer)
    let length = cint(paragraph.len)
    hb_buffer_add_utf8(buffer, paragraph.cstring, length, 0, length)
    hb_buffer_set_language(buffer, workload.harfBuzzLanguage)
    hb_buffer_guess_segment_properties(buffer)
    hb_shape(font, buffer, nil, 0)
    result += int(hb_buffer_get_length(buffer))

proc measureHarfNim(workload: Workload): Sample =
  let start = getMonoTime()
  let font = newShaperFont(parseFont(workload.fontData.toOpenArrayByte(0, workload.fontData.high)))
  let ready = getMonoTime()
  var buffer = newBuffer()
  let glyphs = shapeArticle(font, buffer, workload)
  let first = getMonoTime()
  let warmGlyphs = shapeArticle(font, buffer, workload)
  let warm = getMonoTime()
  if glyphs == 0 or warmGlyphs != glyphs:
    quit("HarfNim produced empty or inconsistent article output")
  result = Sample(fontSetup: (ready - start).inNanoseconds,
    firstPass: (first - ready).inNanoseconds, warmPass: (warm - first).inNanoseconds,
    glyphs: glyphs)

proc measureHarfBuzz(workload: Workload): Sample =
  let start = getMonoTime()
  let blob = hb_blob_create(workload.fontData.cstring, cuint(workload.fontData.len),
    HbMemoryModeReadonly, nil, nil)
  defer: hb_blob_destroy(blob)
  let face = hb_face_create(blob, 0)
  defer: hb_face_destroy(face)
  if hb_face_get_glyph_count(face) == 0:
    quit("HarfBuzz could not open the first font face")
  let font = hb_font_create(face)
  defer: hb_font_destroy(font)
  hb_ot_font_set_funcs(font)
  let ready = getMonoTime()
  let buffer = hb_buffer_create()
  defer: hb_buffer_destroy(buffer)
  let glyphs = shapeArticle(font, buffer, workload)
  let first = getMonoTime()
  let warmGlyphs = shapeArticle(font, buffer, workload)
  let warm = getMonoTime()
  if glyphs == 0 or warmGlyphs != glyphs:
    quit("HarfBuzz produced empty or inconsistent article output")
  result = Sample(fontSetup: (ready - start).inNanoseconds,
    firstPass: (first - ready).inNanoseconds, warmPass: (warm - first).inNanoseconds,
    glyphs: glyphs)

proc stats(values: var seq[int64]): string =
  values.sort()
  let middle = values.len div 2
  let median =
    if values.len mod 2 == 0: (float(values[middle - 1]) + float(values[middle])) / 2
    else: float(values[middle])
  &"{median / 1e6:.3f} ({float(values[0]) / 1e6:.3f}–{float(values[^1]) / 1e6:.3f})"

proc report(engine: string, samples: seq[Sample]) =
  var setup, first, warm: seq[int64]
  for sample in samples:
    setup.add(sample.fontSetup)
    first.add(sample.firstPass)
    warm.add(sample.warmPass)
  echo &"| {engine} | {stats(setup)} | {stats(first)} | {stats(warm)} | {samples[0].glyphs} |"

proc main() =
  let settings = parseSettings()
  let workload = loadWorkload(settings)
  var harfNimSamples, harfBuzzSamples: seq[Sample]
  for i in -WarmupRuns..<settings.runs:
    var harfNimSample, harfBuzzSample: Sample
    if i mod 2 == 0:
      harfNimSample = measureHarfNim(workload)
      harfBuzzSample = measureHarfBuzz(workload)
    else:
      harfBuzzSample = measureHarfBuzz(workload)
      harfNimSample = measureHarfNim(workload)
    if i >= 0:
      harfNimSamples.add(harfNimSample)
      harfBuzzSamples.add(harfBuzzSample)

  let article = (if settings.articlePath.len == 0: "bundled article" else: settings.articlePath)
  echo &"{article} · {workload.paragraphs.len} paragraphs · {settings.fontPath}, face 0"
  echo &"Nim {NimVersion} · {settings.runs} runs per engine · median (range), milliseconds"
  echo "| Engine | Font setup | First article pass | Warm article pass | Glyphs per pass |"
  echo "| --- | ---: | ---: | ---: | ---: |"
  report("HarfNim", harfNimSamples)
  report("HarfBuzz " & $hb_version_string(), harfBuzzSamples)

when isMainModule:
  try:
    main()
  except CatchableError as error:
    quit(error.msg)
