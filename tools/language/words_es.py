#!/usr/bin/env python3
"""The word list for Spanish: es-words.bin, from Wiktionary's Spanish words (kaikki.org, made small by
shrink_wiktionary.py), counts of film subtitles, and es_everyday.txt, which is ours.

    python3 -I words_es.py RAW OUT

A form leads to the word it's a form of (hablo to hablar), with who and when beside it. A form counts for its word; one
that belongs to several is shared among them by how common their other forms are.
"""
import argparse
import collections
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import json
import wordpack as pack
from everyday import read_everyday

SA = ("CC BY-SA 4.0", "https://creativecommons.org/licenses/by-sa/4.0/")
SOURCES = [
    dict(name="Wiktionary, Spanish words", link="https://kaikki.org/dictionary/Spanish/", licence=SA[0], licenceLink=SA[1], credit="Wiktionary and its authors, extracted by kaikki.org (Tatu Ylonen)",
         path="other/es/kaikki/es.jsonl", load="https://kaikki.org/dictionary/Spanish/kaikki.org-dictionary-Spanish.jsonl", changed="shortened to words, meanings and forms; everyday words have new meanings; the form's place says how common it is"),
    dict(name="FrequencyWords, Spanish", link="https://github.com/hermitdave/FrequencyWords", licence=SA[0], licenceLink=SA[1], credit="FrequencyWords by Hermit Dave, from OpenSubtitles",
         path="freq_es/es_full.txt", load="https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018/es/es_full.txt", changed="only the order of the words is used, with everyday words moved"),
]
KINDS = {"noun": "noun", "verb": "verb", "adj": "adjective", "adv": "adverb", "pron": "pronoun", "prep": "preposition", "conj": "conjunction", "num": "number", "article": "article", "det": "adjective", "intj": "phrase", "phrase": "phrase", "contraction": "contraction", "name": "name", "prep_phrase": "phrase"}
CLOSED = {"pron", "prep", "conj", "article", "det", "num", "contraction"}
# which kind of a word its first meaning is taken from
FIRST = ["article", "prep", "conj", "pron", "det", "num", "contraction", "verb", "adv", "adj", "noun", "intj", "phrase", "prep_phrase", "name"]
RARE = {"obsolete", "archaic", "dated", "Mexico", "Argentina", "Chile", "Colombia", "Peru", "Venezuela", "Cuba", "Guatemala", "Honduras", "Costa-Rica", "Ecuador", "Bolivia", "Uruguay", "Paraguay", "Panama", "Nicaragua", "El-Salvador", "Puerto-Rico",
        "Dominican-Republic", "Philippines", "Central-America", "Latin-America", "South-America", "Rioplatense", "slang", "vulgar", "historical", "heraldry", "rare", "literary", "poetic", "regional", "Caribbean", "Andalusia", "Aragon", "lunfardo", "derogatory", "offensive", "alternative", "misspelling", "Internet"}
RUDE = re.compile(r"vulgar|\bpenis|vagina|\bto fuck|\bfuck|\bshit|\bcunt|\bwhore|\bslut|prostitut|masturbat|\bto rape|ejaculat|\bsemen\b|porn|blowjob|\bpenis|\bdick\b|\bprick\b|\bpussy|\btits?\b|testicle|butthole|\banus\b|\btwat|hooker|\bto have sex|handjob|\bto screw\b", re.I)
# a form that's nearly always this word, whatever else it could be
SURE = dict(era="ser", eran="ser", fue="ser", fui="ser", fueron="ser", vino="venir", sé="saber", mira="mirar", oye="oír", sea="ser", haya="haber", espera="esperar", busca="buscar", hecho="hacer", dicho="decir", creo="creer", crees="creer", cree="creer",
            siento="sentir", siente="sentir", sientes="sentir", llama="llamar", ayuda="ayuda", deja="dejar", toma="tomar", pasa="pasar", trata="tratar", queda="quedar", habla="hablar", venga="venir", ha="haber", he="haber", has="haber", hay="haber", han="haber", hemos="haber", di="decir", ve="ver",
            va="ir", voy="ir", vas="ir", vamos="ir", van="ir", ves="ver", son="ser", es="ser", soy="ser", eres="ser", somos="ser", está="estar", estás="estar", están="estar", hace="hacer", hacen="hacer", puede="poder", puedo="poder", quiero="querer", tengo="tener", viene="venir", dice="decir", dijo="decir",
            sido="ser", estado="estar", visto="ver", cierra="cerrar", para="para", como="como", nada="nada", sobre="sobre", bajo="bajo", entre="entre", mucho="mucho", solo="solo", casa="casa", una="un", unos="un", unas="un", la="el", los="el", las="el", mía="mío", mis="mi", tus="tu", sus="su",
            eso="eso", esta="este", estos="este", estas="este", ese="ese", esa="ese", esos="ese", esas="ese", gran="grande", buen="bueno", primer="primero", nuestra="nuestro", cosas="cosa", mejor="mejor", parte="parte", vida="vida", hombre="hombre", tarde="tarde", mañana="mañana", dolor="dolor", falta="faltar", acuerdo="acuerdo",
            cuenta="cuenta", vuelta="vuelta", gusta="gustar", importa="importar", significa="significar", verdad="verdad", señor="señor", señora="señora", gracias="gracias", buenos="bueno", buenas="bueno", buena="bueno", trabajo="trabajo", juego="juego", nombre="nombre", cuatro="cuatro", vieja="viejo", hija="hija",
            hijo="hijo", abuela="abuela", hermana="hermana", amiga="amiga", chica="chica", niña="niña", tía="tía", esposa="esposa", novia="novia", marcha="marcha", camino="camino", ropa="ropa", copa="copa", compañía="compañía", cara="cara", caro="caro", vista="vista", libre="libre", sola="solo", papá="papá", mamá="mamá",
            regreso="regreso", baño="baño", disculpe="disculpar", disculpa="disculpar", perdona="perdonar", perdone="perdonar", listo="listo", muerto="morir", duda="duda", seguro="seguro", cambio="cambio", culpa="culpa", minutos="minuto", minuto="minuto", hacia="hacia", cocina="cocina", camisa="camisa", cena="cena", vestido="vestido")
SURE |= {"sabes": "saber", "digo": "decir", "había": "haber", "vaya": "ir", "primera": "primero", "veces": "vez", "basta": "bastar", "padre": "padre", "oh": "oh", "llamado": "llamar", "pasado": "pasado", "al": "al", "del": "del"}
# mala is bad and not a suitcase, juro is I swear and not ownership: what people mean, not what a dictionary also has
SURE |= {"mala": "malo", "loca": "loco", "baja": "bajo", "alta": "alto", "segunda": "segundo", "tercera": "tercero", "fría": "frío", "extraña": "extraño", "abierta": "abierto", "negra": "negro", "corta": "corto", "pasada": "pasado", "rara": "raro", "rica": "rico",
         "cómoda": "cómodo", "directa": "directo", "borracha": "borracho", "máxima": "máximo", "eléctrica": "eléctrico", "plena": "pleno", "mágica": "mágico", "ciega": "ciego", "alemana": "alemán", "magnífica": "magnífico", "redonda": "redondo", "pálida": "pálido", "ingenua": "ingenuo",
         "romana": "romano", "mexicana": "mexicano", "americana": "americano", "judía": "judío", "gruesa": "grueso", "ancha": "ancho", "cruda": "crudo", "ruda": "rudo", "lisa": "liso", "automática": "automático", "deportiva": "deportivo", "sexta": "sexto", "octava": "octavo",
         "escucha": "escuchar", "acabo": "acabar", "toca": "tocar", "detente": "detener", "juro": "jurar", "quita": "quitar", "manda": "mandar", "grita": "gritar", "guarda": "guardar", "tira": "tirar", "suelta": "soltar", "invito": "invitar", "logro": "lograr", "pete": "petar",
         "nueva": "nuevo", "ido": "ir", "diga": "decir", "pienso": "pensar", "encontrado": "encontrar", "lamento": "lamentar", "partes": "parte", "socia": "socio", "pelotas": "pelota", "piernas": "pierna", "huevos": "huevo", "rayos": "rayo", "damas": "dama", "notas": "nota"}
# these are words of their own and not only the plural of another
PLURAL = set("gracias ambos varios vacaciones celos modales medias lentes gafas pantalones felicidades matemáticas bragas anteojos auriculares salvavidas microondas guardabosques escondidas veras jeans".split())
WHO = [("first-person", "singular", "I"), ("second-person", "singular", "you"), ("third-person", "singular", "he or she"), ("first-person", "plural", "we"), ("second-person", "plural", "you, several"), ("third-person", "plural", "they")]
WHEN = [(("present", "subjunctive"), "present, after que"), (("imperfect", "subjunctive"), "past, after que"), (("imperative",), "asking or telling someone"), (("preterite",), "past, it happened"), (("imperfect",), "past, how it was"), (("conditional",), "would"), (("future",), "future"), (("present",), "present")]


def form(tags):
    """(who, when) for hablo: (("I",), "present"). A form that isn't a person's has nobody."""
    t = set(tags)
    when = next((w for need, w in WHEN if t >= set(need)), "")
    who = [w for p, n, w in WHO if p in t and n in t]
    if "gerund" in t:
        return (), "-ing"
    if "participle" in t:
        return (), "done"
    if "infinitive" in t:
        return (), ""
    if "imperative" in t:
        # nobody tells him or her: the form for the third person is for usted and ustedes
        who = [{"he or she": "you (polite)", "they": "you, several", "we": "let's"}.get(w, w) for w in who]
    if who or when:
        return tuple(who), when
    # mejores is the plural of both
    return (), ", ".join(x for x in ("feminine", "plural") if x in t and not (x == "feminine" and "masculine" in t))


def told(forms):
    """All a form can be of its word: "I or he or she, past, how it was", "he or she, present; you, asking or telling someone"."""
    by = collections.OrderedDict()
    for who, when in forms:
        by.setdefault(when, [])
        by[when] += [w for w in who if w not in by[when]]
    said = []
    for when, who in by.items():
        x = ", ".join(x for x in (" or ".join(who), when) if x)
        if x and x not in said:
            said.append(x)
    return "; ".join(said[:2])


def shorter(gloss):
    g = re.sub(r"^\((?:[^()]|\([^()]*\))*\) ?", "", gloss.split(" > ")[-1]).strip()
    g = re.sub(r"\s*\((?=[^)]{45,}\))[^)]*\)", "", g)   # long explanations
    return g.rstrip(".").strip()


def main():
    a = argparse.ArgumentParser()
    a.add_argument("raw")
    a.add_argument("out")
    a.add_argument("--show", type=int, default=0)
    a = a.parse_args()
    here = os.path.dirname(os.path.abspath(__file__))
    at = [os.path.join(a.raw, s["path"]) for s in SOURCES]
    everyday, later, never = read_everyday(os.path.join(here, "es_everyday.txt"))

    film = {}
    for line in open(at[1], encoding="utf8"):
        w, n = line.rsplit(" ", 1)
        w = pack.fold(w)
        film[w] = film.get(w, 0) + int(n)

    words, forms, said = {}, collections.defaultdict(dict), {}
    for line in open(at[0], encoding="utf8"):
        d = json.loads(line)
        w, kind = d["w"], d["p"]
        if kind not in KINDS or not w or len(w) > 40:
            continue
        real = []
        for gloss, tags, of in d["s"]:
            if of and of[0] and ("form-of" in tags or "alt-of" in tags) and not (kind in ("pron", "article", "det") and w in ("lo", "la", "los", "las", "le", "les", "me", "te", "se", "nos")):
                if of[0] != w and " and " not in of[0]:
                    f = form(tags)
                    if any(f) or kind != "verb":
                        forms[pack.fold(w)].setdefault(of[0], []).append(f)
            else:
                g = shorter(gloss)
                if g and len(g) < 140:
                    real.append((bool(RARE & set(tags)), g))
        if real:
            words.setdefault(w, {}).setdefault(kind, []).extend(real)
            for f, tags in d.get("f", []):
                if not RARE & set(tags) and " " not in f.strip() and f != w and not {"diminutive", "augmentative", "superlative", "comparative", "canonical", "table-tags", "inflection-template", "abbreviation", "alternative"} & set(tags) and not (kind == "noun" and {"masculine", "feminine"} & set(tags)):
                    forms[pack.fold(f)].setdefault(w, []).append(form(tags))
            if kind == "noun":
                m = re.search(r" (m or f|m|f)\b", d["h"][0]) if d["h"] else None
                said.setdefault(w, m[1] if m else "")

    # words Wiktionary only has as a form of another (ellos, muy, peor) are words here, as es_everyday.txt says
    kinds_of = {v: k for k, v in reversed(list(KINDS.items()))}
    for (w, _), mine in everyday.items():
        if w not in words:
            words[w] = {kinds_of[mine[2]]: [(False, m) for m in mine[1]]}
            low_forms = forms.get(pack.fold(w), {})
            low_forms.clear()

    # hacerlo, dímelo, haciéndolo: what's written onto a verb comes off again
    def bare(s):
        return s.translate(str.maketrans("áéíóú", "aeiou"))
    infinitive = {pack.fold(w): w for w in words if "verb" in words[w] and re.search("[aeií]r$", w)}
    for f, n in film.items():
        if n < 3 or f in forms or f in words or len(f) < 5:
            continue
        for on in re.findall(r"^.+?(?=((?:me|te|se|nos|os)?(?:l[oa]s?|les?)?)$)", f)[:1]:
            for tail in ([on] if on else []):
                stem = f[:-len(tail)]
                for s in dict.fromkeys([stem, bare(stem), bare(stem) + "s" if tail.startswith("nos") else stem]):
                    if s in infinitive:
                        forms[f][infinitive[s]] = [((), "with " + tail)]
                        break
                    hit = {w: [x for x in all_ if x[1] in ("-ing", "asking or telling someone")] for w, all_ in forms.get(s, {}).items() if w in words}
                    hit = {w: x for w, x in hit.items() if x}
                    if hit:
                        forms[f] = {w: [(x[0], x[1] + ", with " + tail) for x in all_] for w, all_ in hit.items()}
                        break
    forms["hay"]["haber"] = [((), "there is, there are")]

    # a form of a word that isn't there leads nowhere; one that's a form of a form leads on
    for f in list(forms):
        forms[f] = {w: t for w, t in forms[f].items() if w in words and pack.fold(w) != f}
        if not forms[f]:
            del forms[f]
    low = collections.defaultdict(list)
    for w in words:
        low[pack.fold(w)].append(w)

    # how often each word is used, all its forms together
    alone = collections.Counter()
    for f, n in film.items():
        to = set(forms.get(f, {})) | set(low.get(f, []))
        if len(to) == 1:
            alone[next(iter(to))] += n
    count = collections.Counter()
    for f, n in film.items():
        own, to = low.get(f, []), list(forms.get(f, {}))
        if not own and not to:
            continue
        sure = SURE.get(f)
        if sure and sure in words:
            count[sure] += n
            continue
        if own and (not to or any(CLOSED & set(words[w]) for w in own)):
            for w in own:
                count[w] += n / len(own)
            continue
        # a word is only given what fits with how common its own forms are: amigas says nothing about amigar
        weigh = sum(alone[w] + 1 for w in to)
        given = {w: min((0.4 if own else 1) * n * (alone[w] + 1) / weigh, 0.4 * alone[w] + 1) for w in to}
        most = own or [max(to, key=lambda w: alone[w])]
        for w, x in given.items():
            count[w] += x
        for w in most:
            count[w] += (n - sum(given.values())) / len(most)

    entries = {}
    for w, kinds in words.items():
        mine = everyday.get((w, None))
        # the kind with the most meanings people still use, little words first
        order = sorted(kinds, key=lambda k: (k not in CLOSED, -min(6, sum(not r for r, _ in kinds[k])) if k != "name" else 0, FIRST.index(k)))
        if mine:
            order.sort(key=lambda k: KINDS[k] != mine[2])
        means = []
        for old in (False, True):
            for k in order:
                for r, g in kinds[k]:
                    if r == old:
                        near = pack.outside(g, ",")
                        # "house, home" is two meanings, "a cup, as a prize" is one
                        near = near if all(len(x.split()) <= 2 + x.startswith("to ") for x in near) else pack.outside(g, ";")
                        for x in near:
                            if k == "verb" and near[0].startswith("to ") and not x.startswith("to "):
                                x = "to " + x
                            x = ("to " + x[3:]) if k == "verb" and x.startswith("to ") else x
                            if x not in means:
                                means.append(x)
        kind = KINDS[order[0]]
        if mine:
            had = {" ".join(pack.tokens(x)) for x in mine[1]}
            sets = [set(pack.tokens(x)) for x in mine[1]]
            means, kind = mine[1] + [x for x in means if " ".join(pack.tokens(x)) not in had and not any(t and t <= set(pack.tokens(x)) for t in sets)], mine[2]
        # a coarse meaning isn't what a word is learned for
        means.sort(key=lambda x: bool(RUDE.search(x)))
        g = said.get(w, "") if kind == "noun" else ""
        entries[w] = dict(text=w, meanings=means[:8], kind=kind, also=[], **{"with": {"m": "el", "f": "la", "m or f": "el, la"}.get(g, "")})
        # el agua, but it stays feminine
        if g == "f" and w in ("agua", "alma", "arma", "águila", "hambre", "aula", "área", "arte", "hacha", "ala", "ama", "ancla", "alba", "ave", "habla", "hada", "haba"):
            entries[w]["with"] = "el (feminine)"

    missing = [w for (w, _) in everyday if w not in entries]
    if missing:
        sys.exit("es_everyday.txt, not in the dictionary: " + " ".join(missing))
    offered = [w for w in entries if count[w] >= 20 and w not in never and not any(RUDE.search(m) for m in entries[w]["meanings"][:1]) and (entries[w]["kind"] != "name" or (w, None) in everyday) and entries[w]["kind"] != "contraction" and not w[-1] == "-" and w[0].isalpha() and len(w) + ((w, None) in everyday) > 1]
    offered.sort(key=lambda w: (-count[w], w))
    place = {w: i + 1.0 for i, w in enumerate(offered)}
    before = 0
    for limit in sorted({v[0] for v in everyday.values() if v[0]}):
        here_ = [w for w in offered if everyday.get((w, None), [None])[0] == limit]
        for k, w in enumerate(here_):
            place[w] = min(place[w], before + (limit - before) * (k + 1) / len(here_))
        before = limit
    for w in offered:
        if w in later and not everyday.get((w, None), [0])[0]:
            place[w] = max(place[w], later[w] + place[w] / 1e5)
    offered.sort(key=lambda w: (place[w], w))
    rest = sorted((w for w in entries if w not in place and (count[w] > 0 or entries[w]["kind"] != "name")), key=lambda w: (-count[w], w))
    order = offered + rest
    number = {w: i for i, w in enumerate(order)}

    # every word, and those of their forms that films use
    table, how = collections.defaultdict(list), {}
    for w in order:
        table[pack.fold(w)].append(number[w])
    for f, to in forms.items():
        if film.get(f, 0) < 3:
            continue
        here_ = sorted((w for w in to if w in number), key=lambda w: number[w])
        own = sorted((w for w in low.get(f, []) if w in number), key=lambda w: number[w])
        if own and not SURE.get(f) and not CLOSED & set(words[own[0]]) and here_ and number[here_[0]] * 6 < number[own[0]] and alone[own[0]] * 6 < alone[here_[0]]:
            table[f] = [number[here_[0]]] + table[f] + [number[w] for w in here_[1:]]
        elif own and here_ and f not in PLURAL and (f, None) not in everyday and any("plural" in when and not who for who, when in to[here_[0]]) and entries[here_[0]]["kind"] in ("noun", "adjective") and number[here_[0]] < len(offered):
            # piernas is legs before it's somebody stupid
            table[f] = [number[here_[0]]] + table[f] + [number[w] for w in here_[1:]]
        else:
            table[f] += [number[w] for w in here_ if number[w] not in table[f]]
        for w in here_:
            if told(to[w]):
                how[f, w] = told(to[w])
    for f, w in SURE.items():
        if w in number and number[w] in table.get(f, []):
            table[f].sort(key=lambda i: i != number[w])
    table = {k: v[:6] for k, v in table.items() if v}
    keys, sections = pack.keyed(table)
    kinds_ = sorted(set(how.values()))
    # for each key what form it is of its first two words, by its place in the list of forms
    def code(k, i):
        w = order[table[k][i]] if i < len(table[k]) else None
        return kinds_.index(how[k, w]) + 1 if (k, w) in how else 0
    sections["keyForm"] = bytes(x for k in keys for x in (code(k, 0), code(k, 1)))
    assert len(kinds_) < 255
    sections["formAt"], sections["forms"] = pack.blob([x.encode() for x in kinds_])
    total = sum(film.values())
    sections["keyCost"] = bytes(min(255, max(1, round(-math.log(max(film.get(k, 0) / total, 3e-10)) * 10))) for k in keys)
    rows = [entries[w] for w in order]
    sections["entryAt"], sections["entries"] = pack.blob([pack.entry(r) for r in rows])
    sections |= pack.by_meaning(rows)
    texts = {"CC BY-SA 4.0": open(os.path.join(a.raw, "licences/by-sa-4.0.txt"), encoding="utf8").read()}
    sources = [dict({k: v for k, v in s.items() if k != "path"}, sha256=pack.sha(p)) for s, p in zip(SOURCES, at)]
    head = dict(part="words", language="es", version="2026-10-30", licence="CC BY-SA 4.0", sources=sources, licences=texts, by="Changed for Flash-MoE by tools/language/words_es.py. This file as a whole is under CC BY-SA 4.0.",
                counts=dict(entries=len(rows), ranked=len(offered), keys=len(keys), longest=max(map(len, keys))))
    pack.note(a.out, "es", pack.write(os.path.join(a.out, "es-words.bin"), head, sections), sources)
    print(head["counts"], len(kinds_), {k: len(v) for k, v in sections.items()})
    for i, r in enumerate(rows[:a.show]):
        print(i + 1, r["with"], r["text"], "|", "; ".join(r["meanings"][:2])[:60], "|", r["kind"])


main()
