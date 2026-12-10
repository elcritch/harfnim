## Selects OpenType language-system tags from a BCP 47 language identifier.

import std/strutils

import ../language
import ../tag
import ./language_data

type LanguageTags* = array[3, Tag]

func languageTags(first: string, second = ""): LanguageTags =
  result[0] = tagFromStr(first)
  if second.len != 0:
    result[1] = tagFromStr(second)

func primaryLanguageTags(code: string): LanguageTags =
  var lo = 0
  var hi = PrimaryLanguageTags.len
  while lo < hi:
    let mid = lo + (hi - lo) div 2
    let (language, tags) = PrimaryLanguageTags[mid]
    if language < code:
      lo = mid + 1
    elif language > code:
      hi = mid
    else:
      for i in 0 ..< tags.len div 4:
        let start = i * 4
        result[i] = makeTag(tags[start], tags[start + 1], tags[start + 2], tags[start + 3])
      return
  if code.len == 3 and code[0].isAlphaAscii() and code[1].isAlphaAscii() and
      code[2].isAlphaAscii():
    result[0] = makeTag(
      code[0].toUpperAscii(), code[1].toUpperAscii(), code[2].toUpperAscii(), ' '
    )

func privateLanguageTag(parts: openArray[string]): Tag =
  # HarfBuzz convention for requesting a literal OpenType language tag.
  for i, part in parts:
    if part.startsWith("hbot"):
      if part.len == 4 and i + 1 < parts.len and parts[i + 1].len == 8:
        var value = 0u32
        for c in parts[i + 1]:
          case c
          of '0' .. '9':
            value = (value shl 4) or uint32(ord(c) - ord('0'))
          of 'a' .. 'f':
            value = (value shl 4) or uint32(ord(c) - ord('a') + 10)
          else:
            return Tag(0)
        return Tag(value)
      if part.len in 5 .. 8:
        let code = part[4 .. ^1]
        for c in code:
          if not c.isAlphaNumeric():
            return Tag(0)
        return tagFromStr(code.toUpperAscii())

func chineseLanguageTags(primary, script, region: string): LanguageTags =
  if script == "hans":
    return languageTags("ZHS")
  case primary
  of "lzh":
    languageTags("ZHT")
  of "yue":
    languageTags("ZHH")
  else:
    case region
    of "hk":
      languageTags("ZHH")
    of "mo":
      languageTags("ZHTM", "ZHH")
    of "tw":
      languageTags("ZHT")
    else:
      languageTags(if script == "hant": "ZHT" else: "ZHS")

func openTypeLanguageTags*(language: Language): LanguageTags =
  ## Returns candidates in order. A table without a matching language record
  ## uses the script's default LangSys.
  let locale = language.asStr()
  if locale.len == 0:
    return
  if '-' notin locale:
    return primaryLanguageTags(locale)

  case locale
  of "art-lojban":
    return languageTags("JBO")
  of "i-hak", "zh-hakka":
    return primaryLanguageTags("hak")
  of "i-lux":
    return primaryLanguageTags("lb")
  of "zh-min-nan":
    return primaryLanguageTags("nan")
  of "no-bok":
    return primaryLanguageTags("nb")
  of "no-nyn":
    return primaryLanguageTags("nn")
  else:
    discard

  let parts = locale.split('-')
  var stop = parts.len
  for i, part in parts:
    if part == "x":
      let requested = privateLanguageTag(parts.toOpenArray(i + 1, parts.high))
      if not requested.isNull():
        result[0] = requested
        return
    if part.len == 1:
      stop = min(stop, i)
  if stop == 0:
    return

  var primary = parts[0]
  var first = 1
  if stop > 1 and primary.len in 2 .. 3 and parts[1].len == 3 and
      parts[1][0].isAlphaAscii() and parts[1][1].isAlphaAscii() and
      parts[1][2].isAlphaAscii():
    primary = parts[1]
    first = 2

  var script, region: string
  for i in first ..< stop:
    let part = parts[i]
    case part
    of "fonnapa":
      return languageTags("APPH")
    of "polyton":
      return languageTags("PGR")
    of "arevmda":
      return languageTags("HYE")
    of "provenc":
      return languageTags("PRO")
    of "fonipa":
      return languageTags("IPPH")
    of "fonupa":
      return languageTags("UPPH")
    of "geok":
      return languageTags("KGE")
    of "syre":
      return languageTags("SYRE")
    of "syrj":
      return languageTags("SYRJ")
    of "syrn":
      return languageTags("SYRN")
    else:
      if part.len == 4:
        script = part
      elif part.len == 2:
        region = part

  case primary
  of "zh", "cdo", "cjy", "cmn", "cnp", "cpx", "csp", "czh", "czo", "gan",
      "hak", "hsn", "lzh", "mnp", "nan", "wuu", "yue":
    chineseLanguageTags(primary, script, region)
  of "ga":
    if script == "latg": languageTags("IRT") else: primaryLanguageTags(primary)
  of "mnw":
    if region == "th": languageTags("MONT") else: primaryLanguageTags(primary)
  of "ro":
    if region == "md": languageTags("MOL", "ROM") else: primaryLanguageTags(primary)
  else:
    primaryLanguageTags(primary)
