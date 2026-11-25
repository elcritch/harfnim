## Latin-only style data, ported from skrifa
## `generated_autohint_styles.rs` (ScriptClass LATN).
##
## Only the Default group is needed: `std_chars` drives stem-width
## measurement, `blues` drives alignment zones. No CJK/Indic.

type
  BlueZoneKind* = uint16

const
  bzNone*: BlueZoneKind = 0
  bzTop*: BlueZoneKind = 1u16 shl 1
  bzSubTop*: BlueZoneKind = 1u16 shl 2
  bzNeutral*: BlueZoneKind = 1u16 shl 3
  bzAdjustment*: BlueZoneKind = 1u16 shl 4
  bzXHeight*: BlueZoneKind = 1u16 shl 5
  bzLong*: BlueZoneKind = 1u16 shl 6

proc hasZone*(z, f: BlueZoneKind): bool = (z and f) == f
proc isTopLike*(z: BlueZoneKind): bool =
  (z and (bzTop or bzSubTop)) != 0

const latinStdChars* = "o O 0"

type LatinBlue* = tuple[str: string, zones: BlueZoneKind]

const latinBlues*: array[6, LatinBlue] = [
  ("T H E Z O C Q S", bzTop),
  ("H E Z L O C U S", bzNone),
  ("f i j k d b h", bzTop),
  ("u v x z o e s c", bzTop or bzXHeight),
  ("n r x z o e s c", bzNone),
  ("p q g j y", bzNone),
]
