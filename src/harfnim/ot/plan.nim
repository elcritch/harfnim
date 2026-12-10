## Font-bound lookup schedules shared by automatic and explicit shape plans.

import std/options
import ../feature
import ../tag
import ./map

type
  LayoutKind* = enum
    substitution, positioning
  LayoutTags* = array[LayoutKind, tuple[script, lang: Tag]]
  CompiledLayout* = ref object
    tags*: LayoutTags
    features*: seq[Feature]
    gsub*: Option[GsubData]
    gpos*: Option[GposData]
    tables*: array[LayoutKind, LayoutFeatures]
    steps*: array[LayoutKind, seq[FeatureStep]]
    arabicPositioning*: seq[FeatureStep]

func matches*(plan: CompiledLayout, gsub: Option[GsubData], gpos: Option[GposData],
    tags: LayoutTags, features: openArray[Feature]): bool =
  plan != nil and plan.tags == tags and plan.gsub == gsub and plan.gpos == gpos and
    plan.features == features

proc compileLayout*(gsub: Option[GsubData], gpos: Option[GposData],
    tags: LayoutTags, features: openArray[Feature]): CompiledLayout =
  result = CompiledLayout(tags: tags, features: @features, gsub: gsub, gpos: gpos)
  if gsub.isSome:
    let t = tags[substitution]
    result.tables[substitution] = gsub.get.layoutFeatures(t.script, t.lang)
  if gpos.isSome:
    let t = tags[positioning]
    result.tables[positioning] = gpos.get.layoutFeatures(t.script, t.lang)
    result.arabicPositioning = result.tables[positioning].featureSteps(features, true)
  for kind in LayoutKind:
    result.steps[kind] = result.tables[kind].featureSteps(features)
