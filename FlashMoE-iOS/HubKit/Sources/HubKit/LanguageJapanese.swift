/*
 * LanguageJapanese.swift — the pack for Japanese: three scripts in one line, no spaces, kana beside the
 * characters, words that change form and no tones to learn. No word data yet.
 */

extension LanguagePacks {
    static let japanese = #"""
    {
      "id": "ja", "name": "Japanese", "own": "日本語", "script": "Jpan", "has": ["readingAid", "characters", "forms"],
      "voice": "ja-JP", "hears": "ja-JP", "translates": "ja",
      "aid": { "name": "kana" },
      "names": ["ゆき", "けん", "はな", "田中さん", "佐藤さん"],
      "always": ["こんにちは", "おはようございます", "ありがとう", "ありがとうございます", "すみません", "はい", "いいえ", "お願いします", "さようなら", "そうですか", "です", "ます"],
      "small": ["は", "が", "を", "に", "で", "の", "へ", "と", "か", "ね", "よ", "です", "ます", "だ"],
      "madeUp": ["防場", "発威", "対月", "確捷", "魅翼", "措問", "適威", "談始", "郊状", "連緯", "婦定", "輸聞"],
      "scenes": [
        { "id": "restaurant", "phrases": ["いらっしゃいませ", "ご注文", "メニュー", "お会計", "円", "かしこまりました"] },
        { "id": "shop", "phrases": ["いらっしゃいませ", "いくら", "円", "安い", "高い"] },
        { "id": "way", "phrases": ["まっすぐ", "右", "左", "駅", "近く"] },
        { "id": "station", "phrases": ["切符", "電車", "番線", "円", "何時"] },
        { "id": "meeting", "phrases": ["はじめまして", "よろしくお願いします", "お名前"] }
      ],
      "rules": [
        { "id": "wa", "title": "は and が", "words": ["は", "が"], "asks": ["topic", "subject", "particle", "particles"],
          "note": "は says what the sentence is about, often something both already know. が points at who or what does it or is it, often as something new. は is said wa there.",
          "right": [["猫がいます。", "There's a cat."]] },
        { "id": "ni", "title": "に and で", "words": ["に", "で"], "asks": ["where", "place", "particle", "particles"],
          "note": "に is for where something is, where it's going and at what time: 学校に行きます. で is for where something is done, and with what: 学校で勉強します.",
          "right": [["私は毎日学校に行きます。", "I go to school every day."]], "wrong": ["私は毎日学校を行きます。"] },
        { "id": "end", "title": "The verb comes last", "words": [], "asks": ["word order", "order", "verb"],
          "note": "The verb stands at the end. Before it the order is loose, because the particles say what each word does.",
          "right": [["昨日、映画を見ました。", "I saw a film yesterday."]] },
        { "id": "iru", "title": "いる and ある", "words": ["いる", "ある", "います", "あります"], "asks": ["there is"],
          "note": "いる is for people and animals, ある for things and plants: 猫がいます, 本があります.",
          "right": [["庭に猫がいます。", "There's a cat in the garden."]], "wrong": ["庭に猫があります。"] },
        { "id": "adj", "title": "Two kinds of adjectives", "words": ["い", "な"], "asks": ["adjective", "adjectives"],
          "note": "い-adjectives change themselves: 高い, 高くない, 高かった. な-adjectives take です like a noun, and な before one: きれいです, きれいな人.",
          "right": [["この本は高くないです。", "This book isn't expensive."]], "wrong": ["この本は高いじゃないです。"] },
        { "id": "past", "title": "Past and not past", "words": ["ました", "ます"], "asks": ["past", "tense", "future"],
          "note": "ます is for habits and for what's still to come, ました for what's past: 見ます, 見ました.",
          "right": [["昨日、映画を見ました。", "I saw a film yesterday."]], "wrong": ["昨日、映画を見ます。"] },
        { "id": "polite", "title": "How polite", "words": ["です", "ます", "だ"], "asks": ["polite", "politeness", "casual", "formal"],
          "note": "です and ます are the polite way and safe with anyone. Among friends and family the short forms are usual: 行く for 行きます, だ for です.",
          "right": [["明日行きます。", "I'm going tomorrow."]] },
        { "id": "count", "title": "Counters", "words": ["本", "枚", "個", "人", "匹"], "asks": ["counter", "counters", "counting"],
          "note": "A number takes a counter that fits the thing: 二人 for people, 三枚 for flat things, 一本 for long ones. つ works for many things up to nine: 一つ, 二つ.",
          "right": [["りんごを三つください。", "Three apples, please."]] }
      ]
    }
    """#
}
