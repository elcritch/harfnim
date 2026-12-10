## Lookup groups for one resolved OpenType language system.

import std/[macros, options, tables]
import ../feature
import ../tag
import ./gpos
import ./maskbits

type
  LayoutFeatures* = ref object
    known: array[DefaultFeature, int]
    custom: Table[uint32, int]
    # Groups hold feature-record indices. Repeated LangSys entries stay in
    # order without expanding their lookup lists in the cached plan.
    groups: seq[seq[uint16]]
    gsub: GsubData
    gpos: GposData

  LookupGroup* = object
    source: LayoutFeatures
    index: int

  FeatureStep* = object
    group: int
    mask*, value*, first*, past*: uint32

macro defaultIndex(tag: uint32): untyped =
  # Generate dispatch on the four-byte font tag from the default-feature enum.
  result = nnkCaseStmt.newTree(tag)
  for f in DefaultFeature:
    result.add nnkOfBranch.newTree(newLit(DefaultFeatureTags[f].toU32()), newLit(ord(f)))
  result.add nnkElse.newTree(newLit(-1))

func groupFor(features: LayoutFeatures, tag: uint32): int =
  if features == nil: return 0
  let i = defaultIndex(tag)
  if i >= 0: features.known[DefaultFeature(i)]
  else: features.custom.getOrDefault(tag)

func collect(features: LayoutFeatures, records: openArray[tuple[tag: uint32, lookups: seq[uint16]]],
    lang: LangSys) =
  features.groups.setLen(1) # Slot zero represents a missing feature.
  template collectIndex(index: uint16) =
    if int(index) < records.len and records[index].lookups.len != 0:
      let tag = records[index].tag
      var group = features.groupFor(tag)
      if group == 0:
        group = features.groups.len
        let i = defaultIndex(tag)
        if i >= 0: features.known[DefaultFeature(i)] = group
        else: features.custom[tag] = group
        features.groups.add(default(seq[uint16]))
      features.groups[group].add(index)
  if lang.requiredFeature != 0xFFFF'u16:
    collectIndex(lang.requiredFeature)
  for index in lang.featureIndices:
    collectIndex(index)

func collectFeatures*(gsub: GsubData, language: Option[LangSys]): LayoutFeatures =
  if language.isSome:
    result = LayoutFeatures(gsub: gsub)
    result.collect(gsub.features, language.get)

func collectFeatures*(gpos: GposData, language: Option[LangSys]): LayoutFeatures =
  if language.isSome:
    result = LayoutFeatures(gpos: gpos)
    result.collect(gpos.features, language.get)

func lookupGroup*(features: LayoutFeatures, tag: uint32): LookupGroup =
  LookupGroup(source: features, index: features.groupFor(tag))

func isEmpty*(group: LookupGroup): bool = group.index == 0

iterator lookupLists*(group: LookupGroup): lent seq[uint16] =
  if not group.isEmpty:
    let source = group.source
    for i in source.groups[group.index]:
      if source.gsub != nil: yield source.gsub.features[i].lookups
      else: yield source.gpos.features[i].lookups

func lookupIndices*(group: LookupGroup): seq[uint16] =
  ## Returns an owned list for script plans with editable lookup arrays.
  for indices in group.lookupLists: result.add(indices)

func hasFeature*(features: LayoutFeatures, feature: DefaultFeature): bool =
  features != nil and features.known[feature] != 0

func lookupGroup*(features: LayoutFeatures, step: FeatureStep): LookupGroup =
  LookupGroup(source: features, index: step.group)

const ArabicPositioning = [dfAbvm, dfBlwm, dfMark, dfMkmk, dfCurs, dfDist]

func featureSteps*(features: LayoutFeatures, requests: openArray[Feature],
    arabicPositioning = false): seq[FeatureStep] =
  if features == nil: return
  var nextBit = 8'u32
  if arabicPositioning:
    for feature in ArabicPositioning:
      let (mask, value) = allocMaskBit(nextBit, 1)
      let group = features.known[feature]
      if group != 0:
        result.add FeatureStep(group: group, mask: mask, value: value,
          first: GlobalStart, past: GlobalEnd)
  for f in requests:
    if f.value == 0: continue
    let tag = f.tag.toU32()
    if arabicPositioning:
      let i = defaultIndex(tag)
      if i >= 0 and DefaultFeature(i) in ArabicPositioning: continue
    let (mask, value) = allocMaskBit(nextBit, f.value)
    if mask == 0:
      # The Arabic shaper can still allocate a later, smaller feature.
      if arabicPositioning: continue
      break
    let group = features.groupFor(tag)
    if group != 0:
      result.add FeatureStep(group: group, mask: mask, value: value,
        first: f.start, past: f.stop)
