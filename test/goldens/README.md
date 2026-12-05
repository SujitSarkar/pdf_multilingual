# HarfBuzz shaping goldens

Reference output of HarfBuzz `hb-shape` for the corpora in `test/corpus/`.
The pure-Dart shaper is compared against these files (PLAN.md §7.3).

**Pinned HarfBuzz: 15.2.0.** The constant `pinnedHarfBuzzVersion` in
`test/support/golden_support.dart` has the same value. PLAN.md still says
10.2.0, but this machine has 15.2.0, so CI must install 15.2.0 (or the goldens
must be regenerated and re-pinned).

## Regenerating

```sh
dart run tool/gen_corpus.dart          # 1. refresh generated corpus sections
dart run tool/gen_hb_goldens.dart      # 2. re-run hb-shape over every corpus
dart test test/goldens/                # 3. self-test
```

* `gen_hb_goldens.dart [names...]` regenerates only the named corpora, for
  example `bengali hindi`.
* `--check` writes nothing and exits 1 if a golden is out of date (for CI).
  `gen_corpus.dart --check` does the same for the corpora.
* `--allow-hb-version` lets it run with a HarfBuzz other than the pinned one.
  Without the flag it refuses.
* `--verify=N` (default 25) shapes N random lines per file again, one at a
  time with `--unicodes`, and checks that they match the batch output. This
  confirms that input and output lines line up.
* The output is deterministic: keys always come in the same order, and there
  is one entry per line, so diffs are easy to review.

## How it runs hb-shape

Each `.txt` corpus is shaped in one batch call:

```
hb-shape --no-glyph-names --output-format=json --show-flags \
  --script=<s> --language=<l> --direction=<d> [--features=<f>] --bot --eot \
  --text-file=<non-comment lines> test/fonts/<font>
```

* Each corpus line is a separate input (one paragraph). It is shaped as **one
  run** with one font, script and direction. There is no itemization, no
  bidi reordering and no font fallback. So characters the font lacks (for
  example ASCII punctuation in most script fonts) come out as glyph 0
  (.notdef). That is expected.
* `--bot --eot`: every line is a whole paragraph. This matters for
  dotted-circle insertion before a leading combining mark.
* `--language` is always passed, so the result doesn't depend on `$LANG`.
* `edge_cases.json` is shaped one case at a time with `--unicodes`, because
  `--text-file` mangles U+0000. Lone surrogates are sent as U+FFFD, the way
  `hb_buffer_add_utf16` handles them. U+000A cannot be represented, because
  hb-shape splits its input into lines there.

## File format

```jsonc
{
  "format": 1,
  "generator": "tool/gen_hb_goldens.dart",
  "harfbuzz": "15.2.0",
  "corpus": "test/corpus/bengali.txt",
  "font": {"file": "NotoSansBengali-Regular.ttf", "sha256": "…", "upem": 1000},
  "fonts": {…},            // only if entries use other fonts (edge_cases)
  "options": {"script": "beng", "language": "bn", "direction": "ltr",
              "features": [], "bot": true, "eot": true},
  "hbArgs": […],
  "clusterConvention": "…",
  "entryCount": 2212,
  "entries": [
    {"line": 14, "text": "ক", "glyphs": [25], "clusters": [0],
     "codepointClusters": [0], "xAdvances": [807], "yAdvances": [0],
     "xOffsets": [0], "yOffsets": [0], "flags": [0]}
  ]
}
```

* `line`: the 1-based line in the corpus file, or the 1-based case index for
  `edge_cases.json`. JSON entries also carry `id` and `unicodes`, and carry
  `font`/`options` when they differ from the file defaults.
* `glyphs`: glyph ids, in HarfBuzz output order. That is visual order, so RTL
  runs are reversed.
* `clusters`: **UTF-16 code unit index** into `text`, which is the Dart String
  index of the first character of the glyph's cluster. A Dart shaper fed a
  Dart String should produce these.
* `codepointClusters`: the same cluster as a Unicode code point (rune) index.
  This is what hb-shape prints by default. `clusters` is derived from it.
  The conversion was cross-checked against `hb-shape --utf8-clusters` byte
  offsets on 3,373 entries.
* `xAdvances`, `yAdvances`, `xOffsets`, `yOffsets`: font units, because
  hb-shape's default scale is upem.
* `flags`: HarfBuzz glyph flags. 1 = unsafe-to-break, 2 = unsafe-to-concat,
  4 = safe-to-insert-tatweel. `compareGolden` compares them only when asked to.

A `.txt` corpus with several `# font:` lines produces one golden per font.
The first font writes `<name>.json` and the others write
`<name>__<font stem>.json`.

## Using the goldens in tests

```dart
import '../support/golden_support.dart';

final golden = GoldenFile.load('test/goldens/bengali.json');
final result = compareGolden(golden, (fontPath, text, options) {
  final r = myShaper(fontPath, text, options!);
  return ShapeResult(glyphs: …, clusters: …, xAdvances: …, yAdvances: …,
      xOffsets: …, yOffsets: …);
});
expect(result.allPassed, isTrue, reason: result.report(maxMismatches: 20));
```

The self-test `golden_support_test.dart` checks four things. Every golden
loads. Each golden has one entry per non-comment corpus line, in order and
with the same text. The font hashes still match. HarfBuzz (if the pinned
version is installed) still reproduces a random sample of 50 entries; set
`GOLDEN_SEED` to change the sample.

## Coverage

| Golden | Font | Options | Entries | Covers |
|---|---|---|---:|---|
| bengali | NotoSansBengali | beng, bn | 2212 | Every consonant × every vowel sign, modifiers, hasanta (+ZWNJ/ZWJ), reph, ya/ra/ba/ma/la-phala, nukta letters composed/decomposed, ো/ৌ composed/decomposed, ~180 conjuncts with vowels, ZWJ/ZWNJ, khanda ta, broken clusters, digits and ৳, ~500 words, 55 sentences |
| bengali__NotoSerifBengali-Regular | NotoSerifBengali | beng, bn | 2212 | Same corpus, second font |
| assamese | NotoSansBengali | beng, as | 163 | ৰ/ৱ × vowels, reph and ra-phala with ৰ, words, sentences |
| hindi | NotoSansDevanagari | deva, hi | 933 | Consonant × vowel, virama, reph, rakar, conjuncts, nukta composed/decomposed, eyelash ra, ZWJ/ZWNJ, broken clusters, digits, words, sentences |
| marathi / nepali / sanskrit | NotoSansDevanagari | deva, mr / ne / sa | 46 / 23 / 35 | locl forms (eyelash ra, ळ, झ, digits), Vedic accents, long conjunct chains |
| gujarati, gurmukhi, kannada, malayalam, oriya, tamil, telugu | Noto Sans <script> | per script | 475, 461, 524, 605, 556, 381, 514 | Consonant × vowel, virama, reph, post-base forms, conjuncts, script specifics (Gurmukhi addak/tippi/bindi, Malayalam chillus/dot reph/old vs reformed au, Tamil க்ஷ/ஸ்ரீ and split vowels, Kannada/Telugu/Oriya decomposed vowels), words, sentences |
| sinhala | NotoSansSinhala | sinh, si | 426 | Consonant × vowel, al-lakuna, yansaya, rakaransaya, repaya, touching letters, composed/decomposed vowels |
| arabic (+ __NotoNaskhArabic-Regular) | NotoSansArabic, NotoNaskhArabic | arab, ar, rtl | 294 | Isolated/initial/medial/final forms of every letter, harakat stacks, lam-alef, tatweel, ZWJ/ZWNJ, Arabic-Indic and European digits, words, sentences |
| persian (+ __NotoSansArabic-Regular) | NotoNaskhArabic, NotoSansArabic | arab, fa, rtl | 76 | Persian letters, ZWNJ words and sentences, Persian digits |
| urdu | NotoNastaliqUrdu | arab, ur, rtl | 119 | Urdu letters in every form (Nastaliq cursive attachment), words, sentences |
| hebrew | NotoSansHebrew | hebr, he, rtl | 173 | Niqqud, dagesh, shin/sin dots, cantillation, Yiddish |
| syriac, nko | NotoSansSyriac, NotoSansNKo | rtl | 125, 118 | Joining forms, vowel/tone marks |
| thai, lao | NotoSansThai, NotoSansLao | thai/laoo | 260, 148 | Above/below vowels, stacked tone marks, sara am (composed/decomposed), ฤ/ฦ |
| khmer | NotoSansKhmer | khmr, km | 243 | Every vowel sign, coeng subscripts, coeng ro, split vowels, robat |
| myanmar | NotoSansMyanmar | mymr, my | 304 | Vowels, medials and medial combinations, asat, kinzi, stacked consonants |
| tibetan | NotoSerifTibetan | tibt, bo | 208 | Vowels, ra/la/sa-headed stacks, ya/ra/la/wa subjoined, multi-level stacks, tsheg |
| javanese, balinese | Noto Sans Javanese/Balinese | java/bali | 211, 191 | Vowels incl. pre-base, pasangan/gantungan, medials |
| mongolian | NotoSansMongolian | mong, mn | 179 | Initial/medial/final forms, FVS1–4, MVS, NNBSP |
| latin, vietnamese, greek, cyrillic | NotoSans | latn/grek/cyrl | 184, 41, 86, 40 | Ligatures, kerning pairs, combining stacks, Vietnamese NFC/NFD, polytonic Greek, Cyrillic stress marks |
| armenian, georgian, ethiopic | Noto Sans <script> | armn/geor/ethi | 21, 18, 56 | Alphabets, Armenian ligatures, Mtavruli/Asomtavruli/Nuskhuri, Ethiopic syllabary and numerals |
| edge_cases | NotoSans (+ Bengali and Arabic fonts for some cases) | per case | 96 | Empty string, whitespace, ZW(N)J, ZWSP, NBSP, soft hyphen, word joiner, BOM, bidi controls, C0/C1 controls, NUL, variation selectors and IVS, emoji ZWJ/flag/keycap/tag sequences, surrogate pairs, lone surrogates, 40 and 100 combining marks, unassigned code points, noncharacters, PUA, mixed scripts (`ফাইল.pdf`), feature toggles, a wrong script tag, forced direction |

Total: 10,449 corpus lines plus 96 edge cases, about 3 MB of goldens.
