/*
 * LanguageMandarin.swift — the pack for Mandarin, as the JSON a downloaded pack would be too. The notes on
 * its rules are written by hand: models got several of them wrong when they were left to explain by themselves.
 * The word data is somebody else's and isn't in here, only where it's from and what its licence asks for.
 */

extension LanguagePacks {
    static let mandarin = #"""
    {
      "id": "zh-Hans", "name": "Mandarin Chinese", "own": "中文", "script": "Hans",
      "has": ["readingAid", "tones", "characters"],
      "voice": "zh-CN", "hears": "zh-CN", "translates": "zh-Hans",
      "aid": { "name": "pinyin", "same": { "u:": "ü", "v": "ü" } },
      "tones": [
        { "number": 1, "name": "first tone", "mark": "\u0304", "course": [5, 5] },
        { "number": 2, "name": "second tone", "mark": "\u0301", "course": [3, 5] },
        { "number": 3, "name": "third tone", "mark": "\u030C", "course": [2, 1, 4] },
        { "number": 4, "name": "fourth tone", "mark": "\u0300", "course": [5, 1] },
        { "number": 5, "name": "neutral tone" }
      ],
      "toneChanges": [
        { "of": "不", "from": 4, "to": [2], "before": [4] },
        { "of": "一", "from": 1, "to": [2], "before": [4, 5] },
        { "of": "一", "from": 1, "to": [4], "before": [1, 2, 3] },
        { "of": "个", "from": 4, "to": [5] },
        { "of": "个", "from": 5, "to": [4] },
        { "from": 3, "to": [2], "before": [3] }
      ],
      "names": ["小明", "小红", "小王", "小李", "李明", "王芳"],
      "always": ["你好", "您好", "谢谢", "不客气", "没关系", "对不起", "再见", "请", "好的", "对", "是的", "太好了", "请问"],
      "small": ["的", "了", "是", "得", "地", "很", "吗", "呢", "吧", "啊", "个", "在", "着", "和", "跟", "把"],
      "madeUp": ["害势", "逃府", "总治", "左理", "果解", "讽场", "疾思", "荣种", "拿律", "恐志", "例目", "组洲", "抢察", "误夫", "曾价", "魅民"],
      "scenes": [
        { "id": "cafe", "phrases": ["我要", "一杯", "两杯", "咖啡", "茶", "在这儿喝", "带走", "多少钱"] },
        { "id": "restaurant", "phrases": ["服务员", "欢迎光临", "菜单", "点菜", "买单", "元", "块", "杯", "碗", "慢用"] },
        { "id": "shop", "phrases": ["欢迎光临", "多少钱", "块", "元", "贵", "便宜", "一共"] },
        { "id": "way", "phrases": ["怎么走", "往前走", "左边", "右边", "路口", "地铁站", "附近"] },
        { "id": "station", "phrases": ["车票", "火车", "站台", "几点", "元", "块"] },
        { "id": "meeting", "phrases": ["认识你很高兴", "名字", "哪国人"] },
        { "id": "neighbour", "phrases": ["邻居", "楼", "住", "欢迎"] },
        { "id": "doctor", "phrases": ["医生", "感冒", "头疼", "发烧", "药", "休息"] }
      ],
      "rules": [
        { "id": "two", "title": "两 and 二", "words": ["两", "二"], "asks": ["two"],
          "note": "Before a measure word, two is 两: 两个人, 两本书. 二 is for counting (一, 二, 三), for the second of something (第二, 二年级) and inside numbers such as 十二 and 二十.",
          "right": [["我要两杯茶。", "I'd like two cups of tea."]], "wrong": ["我要二杯茶。"] },
        { "id": "third", "title": "Two third tones in a row", "words": ["你好"], "asks": ["third tone", "third tones", "two third tones", "ní hǎo", "tone change", "tone sandhi", "tones change"],
          "note": "When two third tones follow each other, the first is said like a second tone. 你好 is written nǐ hǎo and said ní hǎo. The written pinyin keeps the third tone, so both are right.",
          "right": [["你好！", "Hello!"]] },
        { "id": "bu", "title": "How 不 is said", "words": ["不"], "asks": ["bú", "bù", "tone change", "tones change"],
          "note": "不 is bù, and is said bú before a fourth tone: 不是 bú shì, 不要 bú yào. Before the other tones it stays bù: 不好 bù hǎo.",
          "right": [["我不是学生。", "I'm not a student."]] },
        { "id": "yi", "title": "How 一 is said", "words": ["一"], "asks": ["yí", "yì", "tone change", "tones change"],
          "note": "一 is yī by itself, when counting, and in dates. Before a fourth tone it's said yí: 一个 yí gè. Before the other tones it's said yì: 一天 yì tiān, 一年 yì nián, 一本 yì běn.",
          "right": [["我有一个问题。", "I have a question."]] },
        { "id": "hen", "title": "很 between a thing and what it's like", "words": ["很"], "asks": ["very", "adjective", "adjectives"],
          "note": "很 joins someone or something with an adjective: 我很高 is I'm tall. It only means very when it's said with weight. 是 isn't used there, and without 很 it sounds like a comparison.",
          "right": [["今天很冷。", "It's cold today."]], "wrong": ["今天是冷。"] },
        { "id": "le", "title": "了", "words": ["了"], "asks": ["past tense", "past"],
          "note": "了 after a verb says that something got done: 我买了三本书. At the end of a sentence it says that something is new or has changed: 下雨了, it's raining now. It isn't a past tense: after 没, with habits such as 常常 and after 是 it's usually left out.",
          "right": [["我买了三本书。", "I bought three books."]], "wrong": ["我没吃了早饭。"] },
        { "id": "not", "title": "不 and 没", "words": ["不", "没", "没有"], "asks": ["not", "negation"],
          "note": "不 is for now, for later, for habits and for what one wants: 我不去. 没 says that something didn't happen, or hasn't yet: 我没去. 有 only goes with 没: 没有.",
          "right": [["昨天他没来。", "He didn't come yesterday."]], "wrong": ["我不有哥哥。"] },
        { "id": "order", "title": "Where the words go", "words": [], "asks": ["word order", "order", "at the end", "before the verb", "after the verb", "where does"],
          "note": "Who comes first, then when, then where, then what's done: 我明天在家学习. Where someone is going comes after the verb (去北京), and so does how long something takes (住了三年).",
          "right": [["我们明天去看电影。", "We're going to see a film tomorrow."]], "wrong": ["我们去看电影明天。"] },
        { "id": "measure", "title": "Measure words", "words": ["个", "本", "条", "张", "只", "杯", "件", "辆"], "asks": ["measure word", "measure words", "classifier"],
          "note": "Between a number and a thing stands a measure word, and after 这, 那 and 几 as well: 三本书, 这条裤子. Which one it is depends on the thing. 个 is the most common.",
          "right": [["桌子上有三本书。", "There are three books on the table."]], "wrong": ["桌子上有三张书。"] },
        { "id": "ye", "title": "Where 也 and 都 go", "words": ["也", "都"], "asks": ["also", "too", "both"],
          "note": "也 and 都 come after who it's about and before the verb or the adjective, also before 很 and 不: 我也很喜欢.",
          "right": [["我也很喜欢中国菜。", "I like Chinese food a lot too."]], "wrong": ["我很喜欢也中国菜。"] },
        { "id": "bi", "title": "Comparing with 比", "words": ["比"], "asks": ["comparison", "compare", "than", "taller"],
          "note": "A 比 B and then the adjective, without 很: 他比我高. How much comes after it: 他比我高一点儿.",
          "right": [["他比我高。", "He's taller than me."]], "wrong": ["他比我很高。"] },
        { "id": "de", "title": "的, 得 and 地", "words": ["的", "得", "地"], "asks": ["three de"],
          "note": "的 comes before a thing: 我的书. 得 comes after a verb and says how it's done: 他跑得很快. 地 comes after a word that says how, and before the verb: 慢慢地说. All three are said de there.",
          "right": [["他跑得很快。", "He runs fast."]] },
        { "id": "ma", "title": "Questions", "words": ["吗", "是不是"], "asks": ["question", "questions"],
          "note": "吗 at the end makes a yes-or-no question: 你是学生吗? With a question word (什么, 谁, 哪儿, 几) and with 是不是 there's no 吗, and the words stay where they are.",
          "right": [["你是不是学生？", "Are you a student?"]], "wrong": ["你是不是学生吗？"] },
        { "id": "inside", "title": "Verbs with their object inside", "words": ["见面", "睡觉", "结婚", "生气"], "asks": ["object"],
          "note": "Verbs such as 见面 and 结婚 already have their object inside, so nothing comes after them. The person goes before, with 跟: 我跟朋友见面.",
          "right": [["昨天我跟朋友见面了。", "I met a friend yesterday."]], "wrong": ["我昨天见面了我的朋友。"] },
        { "id": "can", "title": "会, 能 and 可以", "words": ["会", "能", "可以"], "asks": ["can", "able"],
          "note": "会 is for what one has learned: 我会说中文. 能 is for what's possible or what one is able to do now: 我今天能来. 可以 is mostly for what's allowed: 可以进来吗?",
          "right": [["我会说一点儿中文。", "I can speak a little Chinese."]] },
        { "id": "guo", "title": "过", "words": ["过", "从来"], "asks": ["ever", "never"],
          "note": "过 after a verb says that one has done it at some time before: 我去过上海. For never it takes 没: 我从来没去过上海.",
          "right": [["我没去过上海。", "I've never been to Shanghai."]], "wrong": ["我从来不去过上海。"] },
        { "id": "readings", "title": "One character, two readings", "words": ["行", "长", "还", "乐", "觉", "得"], "asks": ["two readings", "read differently", "read as", "pronounced differently"],
          "note": "Some characters are read in more than one way, and the word they're in decides: 行 is xíng in 不行 and háng in 银行. So a word is learned with its reading, not character by character.",
          "right": [["银行在哪儿？", "Where's the bank?"]] }
      ],
      "data": [
        { "part": "words", "name": "CC-CEDICT", "link": "https://www.mdbg.net/chinese/dictionary?page=cc-cedict", "licence": "CC BY-SA 4.0",
          "licenceLink": "https://creativecommons.org/licenses/by-sa/4.0/", "credit": "CC-CEDICT, published by MDBG; FrequencyWords by Hermit Dave, from OpenSubtitles (CC BY-SA 4.0); jieba, Sun Junyi (MIT); Unihan, Unicode, Inc.",
          "version": "2026-12-28",
          "changed": "another file format; everyday words have new meanings; ordered by how common the words are",
          "file": "https://raw.githubusercontent.com/u-tek/Flash-iOS/a57980d67489f9736bc623890b26686ad4db05c3/language-data/zh-words.bin", "bytes": 15285348, "sha256": "39f4bef59a1f2b86d309fa2b7b7e165753f84741327d9e9ee26badc7aedc19af" },
        { "part": "sentences", "name": "Tatoeba", "link": "https://tatoeba.org", "licence": "CC BY 2.0 FR",
          "licenceLink": "https://creativecommons.org/licenses/by/2.0/fr/", "credit": "Tatoeba, each sentence with its author",
          "version": "2026-12-28",
          "changed": "only short sentences in simplified writing with an English translation",
          "file": "https://raw.githubusercontent.com/u-tek/Flash-iOS/a57980d67489f9736bc623890b26686ad4db05c3/language-data/zh-sentences.bin", "bytes": 3627843, "sha256": "4ee6afadcd5305558e06577884fc94e66194f61ebc416cddb3d78cc41acefc63" },
        { "part": "parts", "name": "Make Me a Hanzi, dictionary.txt", "link": "https://github.com/skishore/makemeahanzi", "licence": "LGPL 3.0 or later",
          "licenceLink": "https://www.gnu.org/licenses/lgpl-3.0.html", "credit": "Make Me a Hanzi, from Unihan and cjklib; jieba, Sun Junyi (MIT)",
          "version": "2026-12-28",
          "changed": "another file format; each part knows the characters it stands in",
          "file": "https://raw.githubusercontent.com/u-tek/Flash-iOS/a57980d67489f9736bc623890b26686ad4db05c3/language-data/zh-parts.bin", "bytes": 1043674, "sha256": "208549b68166bac375fb3ac530e3a347a75b62020d33fb9dba4c5bf3371cb16b" },
        { "part": "strokes", "name": "Make Me a Hanzi, graphics.txt", "link": "https://github.com/skishore/makemeahanzi", "licence": "Arphic Public License",
          "licenceLink": "https://www.freedesktop.org/wiki/Arphic_Public_License/", "credit": "Make Me a Hanzi, from fonts by Arphic Technology",
          "version": "2026-12-29", "changed": "the 4356 most common characters, packed; the file says how, and has the licence in it",
          "file": "https://raw.githubusercontent.com/u-tek/Flash-iOS/a57980d67489f9736bc623890b26686ad4db05c3/language-data/zh-strokes.bin", "bytes": 3577332, "sha256": "d4fa903aacc575d6005f3631307bff46641e22b2c8d14ccd592f329edc94663a" }
      ]
    }
    """#
}
