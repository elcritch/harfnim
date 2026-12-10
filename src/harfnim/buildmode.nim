## Build switches shared by the shaping modules.

const uncheckedShaping* =
  (defined(release) or defined(danger)) and not defined(harfnimChecked)
  ## True when shaping code compiles without Nim's runtime checks.
  ##
  ## Optimized builds turn the checks off only in code that walks text
  ## and already parsed font data. That code checks every index against
  ## the length of the array it reads, so a bad font or a bad caller
  ## value fails the buffer instead of reading out of bounds. Parsers
  ## that read font bytes keep their checks in every build. Debug builds
  ## keep every check. Pass `-d:harfnimChecked` to keep them in an
  ## optimized build too, for example when chasing a bug.
