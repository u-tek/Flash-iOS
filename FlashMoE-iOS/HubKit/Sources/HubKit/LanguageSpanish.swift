/*
 * LanguageSpanish.swift — the pack for Spanish: an alphabet, no tones, words that change form. It has no
 * word data yet, so a model and the phone's translator fill the gaps.
 */

extension LanguagePacks {
    static let spanish = #"""
    {
      "id": "es", "name": "Spanish", "own": "español", "has": ["spaces", "forms"],
      "voice": "es-ES", "hears": "es-ES", "translates": "es",
      "names": ["Ana", "Luis", "Marta", "Pablo", "Lucía", "Carlos"],
      "always": ["hola", "gracias", "por favor", "de nada", "adiós", "buenos días", "buenas tardes", "sí", "no", "vale", "perdón", "hasta luego"],
      "small": ["el", "la", "los", "las", "un", "una", "unos", "unas", "de", "del", "a", "al", "en", "que", "yo", "me", "te", "se", "le", "les", "lo", "nos"],
      "madeUp": ["morviera", "pelestos", "pueraña", "hijarada", "lameancia", "cabagino", "golestos", "votuno", "profones", "ponales", "jerele", "gririllos", "monsión", "tritadora"],
      "scenes": [
        { "id": "cafe", "phrases": ["quiero", "un café", "un té", "para tomar aquí", "para llevar", "la cuenta", "cuánto es"] },
        { "id": "restaurant", "phrases": ["la carta", "la cuenta", "para beber", "para comer", "euros", "camarero", "camarera", "bocadillo", "café"] },
        { "id": "shop", "phrases": ["cuánto cuesta", "euros", "talla", "barato", "caro", "algo más"] },
        { "id": "way", "phrases": ["a la derecha", "a la izquierda", "todo recto", "cerca", "lejos", "la calle"] },
        { "id": "station", "phrases": ["billete", "tren", "andén", "ida y vuelta", "euros"] },
        { "id": "meeting", "phrases": ["encantado", "encantada", "mucho gusto", "de dónde eres"] },
        { "id": "doctor", "phrases": ["me duele", "fiebre", "cabeza", "medicina", "descansar"] }
      ],
      "rules": [
        { "id": "ser", "title": "ser and estar", "words": ["ser", "estar", "es", "está", "son", "están", "soy", "estoy"], "asks": ["to be"],
          "note": "Ser is for what something is: who, what, where from, what it's like by nature. Estar is for how it is now and where it is: está cansada, está en Madrid.",
          "right": [["Ana es médica y está en casa.", "Ana is a doctor and is at home."]] },
        { "id": "tener", "title": "Having years, hunger and cold", "words": ["tener", "tengo", "hambre", "sed", "años", "frío", "calor", "sueño"], "asks": ["years old", "hungry", "age"],
          "note": "Age, hunger, thirst, cold and sleepiness are things one has: tengo veinte años, tengo hambre. Ser and estar aren't used with them.",
          "right": [["Tengo hambre.", "I'm hungry."]], "wrong": ["Soy hambre."] },
        { "id": "gustar", "title": "gustar", "words": ["gustar", "gusta", "gustan"], "asks": ["like"],
          "note": "What's liked decides the form: me gusta el café, me gustan los libros. Me, te, le say who likes it.",
          "right": [["Me gustan los libros.", "I like books."]], "wrong": ["Me gusta los libros."] },
        { "id": "agree", "title": "Words that go together change together", "words": ["el", "la", "los", "las", "un", "una"], "asks": ["gender", "masculine", "feminine", "plural", "article", "agree"],
          "note": "The article and the adjective follow the noun: la casa blanca, los libros nuevos. Most nouns in -o are masculine and most in -a feminine, but el problema, el día and la mano aren't.",
          "right": [["Las casas son grandes.", "The houses are big."]], "wrong": ["Las casa es grande."] },
        { "id": "past", "title": "Two pasts", "words": ["fui", "iba", "era", "fue", "hice", "hacía"], "asks": ["past", "preterite", "imperfect"],
          "note": "The preterite is for something that happened and was over: ayer fui al cine. The imperfect is for how things were or what one used to do: de niño iba mucho al cine.",
          "right": [["Ayer fui al cine.", "I went to the cinema yesterday."]], "wrong": ["Ayer yo voy al cine."] },
        { "id": "por", "title": "por and para", "words": ["por", "para"], "asks": ["for"],
          "note": "Para looks ahead: what it's for, who gets it, by when. Por looks back or along: because of what, in exchange for what, through where, for how much.",
          "right": [["Este libro es para ti.", "This book is for you."]] },
        { "id": "day", "title": "Days", "words": ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"], "asks": ["day", "on monday"],
          "note": "On a day is el, not en: el lunes. Every Monday is los lunes.",
          "right": [["Voy a la playa el lunes.", "I'm going to the beach on Monday."]], "wrong": ["Voy a la playa en lunes."] },
        { "id": "que", "title": "After quiero que", "words": ["que", "quiero"], "asks": ["subjunctive"],
          "note": "When one wants, hopes or asks that someone else does something, the verb after que is in the subjunctive: quiero que vengas.",
          "right": [["Quiero que vengas a mi casa.", "I want you to come to my place."]], "wrong": ["Quiero que vienes a mi casa."] },
        { "id": "yo", "title": "Leaving out yo", "words": ["yo", "tú", "ella", "nosotros"], "asks": ["pronoun", "pronouns", "leave out"],
          "note": "The verb's ending already says who, so yo, tú and the others are mostly left out. They're said for weight or to tell people apart: yo no, él sí.",
          "right": [["Vivo en Madrid.", "I live in Madrid."]] }
      ],
      "data": [
        { "part": "words", "name": "Wiktionary, Spanish words", "link": "https://kaikki.org/dictionary/Spanish/", "licence": "CC BY-SA 4.0",
          "licenceLink": "https://creativecommons.org/licenses/by-sa/4.0/", "credit": "Wiktionary and its authors, extracted by kaikki.org (Tatu Ylonen); FrequencyWords by Hermit Dave, from OpenSubtitles (CC BY-SA 4.0)",
          "version": "2026-10-30",
          "changed": "shortened to words, meanings and forms; everyday words have new meanings; ordered by how common the words are",
          "file": "https://raw.githubusercontent.com/u-tek/Flash-iOS/a57980d67489f9736bc623890b26686ad4db05c3/language-data/es-words.bin", "bytes": 12961748, "sha256": "a6b6a05b31e9fe5260a7a0e80d154d83e90462d856e13773685844a8e1533dec" }
      ]
    }
    """#
}
