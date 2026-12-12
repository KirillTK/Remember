#!/usr/bin/env python3
"""Meaning check of the catalog against English Wiktionary translation tables (kaikki.org
extract). Changes nothing: for every concept it looks up the en term and reports the pl/de
terms and ru/uk glosses that are not among the Wiktionary translations of that word.

A flag is a question, not an error: tables are incomplete and list synonyms we did not pick,
so check each flag by hand (step 3 of the skill) before writing a fix.

Usage: wikt_check.py [--lang pl|de|ru|uk] [--cache DIR] [--out report.json] [catalog dir]
       wikt_check.py --self-test
Pages are cached in --cache (default: <tmp>/wikt-cache), so a rerun is offline.
"""
import argparse
import json
import os
import re
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../../.."))
DEFAULT_DIR = os.path.join(ROOT, "Remember/Resources/Catalog")
FILES = {"pl": ("terms", "term"), "de": ("terms", "term"), "ru": ("glosses", "gloss"), "uk": ("glosses", "gloss")}
DROP = {"de": ("der ", "die ", "das ", "sich "), "pl": (), "ru": (), "uk": ()}
REFLEXIVE = {"pl": " się", "de": "sich ", "ru": "", "uk": ""}


def normalize(text, lang):
    text = text.lower().replace("\u0301", "").replace("\u0300", "").replace("\u2019", "'").strip()
    if lang in ("ru", "uk"):
        text = text.replace("ё", "е")
    for prefix in DROP[lang]:
        if text.startswith(prefix):
            text = text[len(prefix):]
    return text.replace(REFLEXIVE[lang], "").strip() if REFLEXIVE[lang] else text


def candidates(text, lang):
    """`kłaść / położyć`, `есть, съесть`, `der Apfel (Obst)` -> normalized alternatives."""
    text = re.sub(r"\(.*?\)", "", text)
    return {normalize(part, lang) for part in re.split(r"[/,;]", text) if part.strip()}


def same_stem(a, b):
    """Plural or case form of the same word: owoce/owoc, носки/носок (words of 4+ letters that
    differ only in their last two letters)."""
    shorter = min(len(a), len(b))
    return " " not in a + b and shorter >= 4 and a[:max(3, shorter - 2)] == b[:max(3, shorter - 2)]


def matches(ours, theirs):
    """True when one alternative equals a translation, shares its stem, or is a whole-word part of it."""
    for a in ours:
        for b in theirs:
            if a == b or same_stem(a, b) or re.search(rf"(^|\s){re.escape(a)}($|\s)", b) or re.search(rf"(^|\s){re.escape(b)}($|\s)", a):
                return True
    return False


def headword(term):
    word = re.sub(r"\(.*?\)", "", term).strip()
    return re.sub(r"^(to|a|an) ", "", word)


def fetch(word, cache):
    path = os.path.join(cache, urllib.parse.quote(word, safe="") + ".jsonl")
    if os.path.exists(path):
        with open(path, encoding="utf-8") as h:
            return h.read()
    url = ("https://kaikki.org/dictionary/English/meaning/"
           + "/".join(urllib.parse.quote(p, safe="") for p in (word[0], word[:2], word)) + ".jsonl")
    try:
        with urllib.request.urlopen(url, timeout=60) as response:
            text = response.read().decode()
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise
        text = ""
    with open(path, "w", encoding="utf-8") as h:
        h.write(text)
    return text


def translations(jsonl):
    """{lang: {normalized translation}} over every sense of every part of speech."""
    found = {lang: set() for lang in FILES}
    for line in jsonl.splitlines():
        entry = json.loads(line)
        for holder in [entry] + entry.get("senses", []):
            for t in holder.get("translations", []):
                if t.get("lang_code") in found and t.get("word"):
                    found[t["lang_code"]] |= candidates(t["word"], t["lang_code"])
    return found


def lookup(term, cid, cache):
    """Translations of the en term merged with those of the concept id's word (`autumn.noun` for
    `fall`, `shop.noun` for `store`); a plural also tries its singular."""
    words = [headword(term), cid.split(".")[0].replace("_", " ")]
    merged, used = {lang: set() for lang in FILES}, []
    for word in dict.fromkeys(words):
        for attempt in dict.fromkeys([word, word.lower(), word[:-1] if word.endswith("s") else word]):
            found = translations(fetch(attempt, cache))
            if any(found.values()):
                used.append(attempt)
                for lang in FILES:
                    merged[lang] |= found[lang]
                break
    return " + ".join(used) or words[0], merged if used else None


def self_test():
    assert candidates("kłaść / położyć", "pl") == {"kłaść", "położyć"}
    assert candidates("der Apfel", "de") == {"apfel"}
    assert candidates("sich anziehen", "de") == {"anziehen"}
    assert candidates("кла́сться, лечь", "ru") == {"класться", "лечь"}
    assert candidates("ёлка", "ru") == {"елка"}
    assert candidates("kłaść się", "pl") == {"kłaść"}
    assert matches({"anziehen"}, {"sich anziehen", "kleiden"})
    assert matches({"ковбаса"}, {"ковбаса", "сосиска"}) and not matches({"сосиска"}, {"ковбаса"})
    assert matches({"owoce"}, {"owoc"}) and matches({"носки"}, {"носок"}) and not matches({"кот"}, {"кит"})
    assert candidates("п’ятнадцять", "uk") == {"п'ятнадцять"}
    assert headword("to go (by vehicle)") == "go" and headword("a hundred") == "hundred"
    jsonl = json.dumps({"senses": [{"translations": [{"lang_code": "ru", "word": "я́блоко"}]}]})
    assert translations(jsonl)["ru"] == {"яблоко"}
    print("self-test ok")
    return 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", nargs="?", default=DEFAULT_DIR)
    parser.add_argument("--lang", choices=list(FILES))
    parser.add_argument("--cache", default=os.path.join(tempfile.gettempdir(), "wikt-cache"))
    parser.add_argument("--out", default="wikt-report.json")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()

    os.makedirs(args.cache, exist_ok=True)

    def load(kind, lang):
        with open(os.path.join(args.directory, f"catalog-{kind}-{lang}.json"), encoding="utf-8") as h:
            return {e["id"]: e for e in json.load(h)["entries"]}

    english = load("terms", "en")
    data = {lang: load(kind, lang) for lang, (kind, _) in FILES.items()}
    with ThreadPoolExecutor(max_workers=4) as pool:
        looked = dict(zip(english, pool.map(lambda e: lookup(e["term"], e["id"], args.cache), english.values())))

    flags, missing = [], []
    for cid, entry in english.items():
        word, found = looked[cid]
        if found is None:
            missing.append(cid)
            continue
        for lang, (_, field) in FILES.items():
            if args.lang and args.lang != lang or not found[lang]:
                continue
            ours = data[lang][cid][field]
            if not matches(candidates(ours, lang), found[lang]):
                flags.append({"lang": lang, "id": cid, "en": entry["term"], "ours": ours,
                              "wiktionary": sorted(found[lang])[:12]})
                print(f"{lang} {cid}: «{ours}» not among translations of «{word}»: "
                      f"{', '.join(sorted(found[lang])[:8])}")
    with open(args.out, "w", encoding="utf-8") as h:
        json.dump({"flags": flags, "no_data": missing}, h, ensure_ascii=False, indent=2)
        h.write("\n")
    by_lang = {lang: sum(f["lang"] == lang for f in flags) for lang in FILES}
    print(f"summary: {len(flags)} flag(s) {by_lang}, {len(missing)} concept(s) without Wiktionary data, "
          f"report in {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
