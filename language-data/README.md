# Word data for learning a language

The app fetches these files when somebody asks for the language in Learn, and compares size and SHA-256. It asks for them at one fixed
commit, so a changed file needs its new address, size and checksum in `LanguageMandarin.swift` or `LanguageSpanish.swift`. `tools/language` makes them.

## Mandarin

**zh-parts.bin**, 1,043,674 bytes, SHA-256 `208549b68166bac375fb3ac530e3a347a75b62020d33fb9dba4c5bf3371cb16b`

- [Make Me a Hanzi, dictionary.txt](https://github.com/skishore/makemeahanzi): Make Me a Hanzi, from Unihan and cjklib. [LGPL 3.0 or later](https://www.gnu.org/licenses/lgpl-3.0.html). Changed: another file format; each part knows the characters it stands in.
- [jieba, dict.txt](https://github.com/fxsjy/jieba): jieba, Sun Junyi. [MIT](https://github.com/fxsjy/jieba/blob/master/LICENSE). Changed: only the order of the characters is used.

**zh-sentences.bin**, 3,627,843 bytes, SHA-256 `4ee6afadcd5305558e06577884fc94e66194f61ebc416cddb3d78cc41acefc63`

- [Tatoeba](https://tatoeba.org): Tatoeba, each sentence with its author. [CC BY 2.0 FR](https://creativecommons.org/licenses/by/2.0/fr/). Changed: only short sentences in simplified writing that have an English translation.

**zh-words.bin**, 15,285,348 bytes, SHA-256 `39f4bef59a1f2b86d309fa2b7b7e165753f84741327d9e9ee26badc7aedc19af`

- [CC-CEDICT](https://www.mdbg.net/chinese/dictionary?page=cc-cedict): CC-CEDICT, published by MDBG. [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Changed: entries read the same are one, measure words have a field of their own, everyday words have new meanings, places by how common a word is.
- [FrequencyWords, Chinese](https://github.com/hermitdave/FrequencyWords): FrequencyWords by Hermit Dave, from OpenSubtitles. [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Changed: only the order of the words is used, with everyday words moved.
- [jieba, dict.txt](https://github.com/fxsjy/jieba): jieba, © 2013 Sun Junyi. [MIT](https://github.com/fxsjy/jieba/blob/master/LICENSE). Changed: its counts and kinds of words are used.
- [Unihan, kHanyuPinlu and kMandarin](https://www.unicode.org/charts/unihan.html): Unihan Database, © Unicode, Inc.. [Unicode License v3](https://www.unicode.org/license.txt). Changed: only which reading of a character is the most usual.

**zh-strokes.bin**, 3,577,332 bytes, SHA-256 `d4fa903aacc575d6005f3631307bff46641e22b2c8d14ccd592f329edc94663a`

- [Make Me a Hanzi, graphics.txt](https://github.com/skishore/makemeahanzi): Make Me a Hanzi, from fonts by Arphic Technology. [Arphic Public License](https://www.freedesktop.org/wiki/Arphic_Public_License/). Changed: the 4356 most common characters, packed; the file says how, and has the licence in it.

## Spanish

**es-words.bin**, 12,961,748 bytes, SHA-256 `a6b6a05b31e9fe5260a7a0e80d154d83e90462d856e13773685844a8e1533dec`

- [Wiktionary, Spanish words](https://kaikki.org/dictionary/Spanish/): Wiktionary and its authors, extracted by kaikki.org (Tatu Ylonen). [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Changed: shortened to words, meanings and forms; everyday words have new meanings; the form's place says how common it is.
- [FrequencyWords, Spanish](https://github.com/hermitdave/FrequencyWords): FrequencyWords by Hermit Dave, from OpenSubtitles. [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Changed: only the order of the words is used, with everyday words moved.

Each file is under the licence of its sources, not that of the app.
