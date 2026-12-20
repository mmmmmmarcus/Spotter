# Tinycast launcher romanization attribution

`SearchReading` in `Spotter/Core/SearchRelevance.swift`, which lets the launcher match names in Han,
kana and Hangul by their Latin reading, is adapted from
[Tinycast](https://github.com/abue-ammar/tinycast)'s
`Tinycast/Features/Launcher/Model/ScriptRomanization.swift` and its use in `LauncherMatch.swift`,
commit `b20ff2ff98c18878b71ae79a9fd74c86276fb3b2` (retrieved 2026-12-20).

Copyright remains with Tinycast's contributors. The source is distributed under GNU AGPL v3, the same
license as Spotter; the upstream license is included as `Tinycast-LICENSE.txt`.

Taken from upstream: routing by script with kana taking precedence over Han, the Han/kana/Hangul
scalar ranges, a single-spaced and diacritic-folded Latin reading, and reading only a name's own
display text (never Spotlight's multi-language alternate names).

Spotter changes:

- Readings come from `CFStringTokenizer`'s dictionary-based Latin transcription instead of ICU's
  per-character `.mandarinToLatin`, which fixes polyphones (`音乐` → `yin yue`). ICU remains only as a
  tie-breaker when the tokenizer's run-together syllables are split against a closed pinyin syllable
  inventory. Traditional Chinese falls back to the `zh_Hant` dictionary, and kanji in a kana title
  take Japanese readings.
- Cyrillic and other-script transliteration are not adopted.
- Spotter mints compact (`weixin`) and initials (`wx`, `qqyy`) forms, plus a `u` spelling for ü,
  because its tiered `FuzzyMatch` scorer has no word-start alignment like Tinycast's `LauncherMatch`.
- Reading hits are literal-only, demoted by `FuzzyMatch.readingPenalty` within the field's band, and
  only a mixed Latin/other-script query is read at query time.
- Readings are cached per name across launcher rescans (`SearchReading.Cache`) rather than recomputed
  with the index.
