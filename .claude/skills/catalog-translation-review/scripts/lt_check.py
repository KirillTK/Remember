#!/usr/bin/env python3
"""Grammar and spelling check of the catalog examples with LanguageTool. Changes nothing:
prints every match and writes the ones with a suggested replacement as proposals in the
apply_fixes.py format. Review the proposals (LanguageTool is often wrong), drop the bad ones,
then apply them with apply_fixes.py.

Usage: lt_check.py [--lang pl|de|en|ru|uk] [--server URL] [--out proposals.json] [catalog dir]
       lt_check.py --self-test
The default server is the public API (limits: 20 requests and 75 KB per minute, 20 KB per
request), so the text goes out in chunks with pauses. A local server
(`docker run -p 8010:8010 erikvl87/languagetool`, --server http://localhost:8010) has no limits.
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../../.."))
DEFAULT_DIR = os.path.join(ROOT, "Remember/Resources/Catalog")
PUBLIC_SERVER = "https://api.languagetool.org"
# glosses-en mirrors terms-en (lint enforces it), so en is checked once and fixed in both files.
FILES = {"pl": ("terms", "pl-PL"), "de": ("terms", "de-DE"), "en": ("terms", "en-US"),
         "ru": ("glosses", "ru-RU"), "uk": ("glosses", "uk-UA")}
CHUNK_BYTES = 15000
SEPARATOR = "\n\n"  # a paragraph break, so no rule spans two examples


def chunks(entries, limit=CHUNK_BYTES):
    """Splits [(id, example)] into (text, [(start, id, example)]) pieces under `limit` bytes."""
    text, spans = "", []
    for cid, example in entries:
        piece = (SEPARATOR if text else "") + example
        if text and len((text + piece).encode()) > limit:
            yield text, spans
            text, spans, piece = "", [], example
        spans.append((len(text) + len(piece) - len(example), cid, example))
        text += piece
    if text:
        yield text, spans


def assign(matches, spans):
    """Maps LanguageTool matches (offsets in the chunk) to {id: (example, [(local offset, match)])}."""
    found = {}
    for m in matches:
        if "REPEAT_BEGINNING" in m["rule"]["id"]:
            continue  # examples are separate texts, not one essay
        for start, cid, example in spans:
            if start <= m["offset"] < start + len(example):
                found.setdefault(cid, (example, []))[1].append((m["offset"] - start, m))
                break
    return found


def proposed(example, located):
    """The example with the first replacement of every match applied, or None if no match has one."""
    text, changed, end = example, False, len(example) + 1
    for offset, m in sorted(located, key=lambda x: -x[0]):
        if m["replacements"] and offset + m["length"] <= end:  # skip overlapping matches
            text = text[:offset] + m["replacements"][0]["value"] + text[offset + m["length"]:]
            changed, end = True, offset
    return text if changed else None


def check(server, language, text):
    data = urllib.parse.urlencode({"text": text, "language": language}).encode()
    request = urllib.request.Request(f"{server}/v2/check", data=data)
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                return json.load(response)["matches"]
        except urllib.error.HTTPError as error:
            if error.code != 429 or attempt == 2:
                raise
            time.sleep(60)


def self_test():
    entries = [("a", "Ich habe ein Hund."), ("b", "Gut."), ("c", "Das ist  gut.")]
    pieces = list(chunks(entries, limit=22))
    assert [len(s) for _, s in pieces] == [1, 2], pieces
    text, spans = pieces[1]
    assert text[spans[1][0]:].startswith("Das ist"), spans
    match = {"offset": text.index("  "), "length": 2, "replacements": [{"value": " "}], "message": "",
             "rule": {"id": "WHITESPACE_RULE"}}
    repeat = dict(match, rule={"id": "GERMAN_WORD_REPEAT_BEGINNING_RULE"})
    found = assign([match, repeat], spans)
    assert list(found) == ["c"] and proposed(*found["c"]) == "Das ist gut.", found
    hund = {"offset": 9, "length": 3, "replacements": [{"value": "einen"}], "message": ""}
    hund2 = {"offset": 13, "length": 4, "replacements": [], "message": ""}
    assert proposed("Ich habe ein Hund.", [(9, hund), (13, hund2)]) == "Ich habe einen Hund."
    assert proposed("Gut.", [(0, hund2)]) is None
    print("self-test ok")
    return 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", nargs="?", default=DEFAULT_DIR)
    parser.add_argument("--lang", choices=list(FILES))
    parser.add_argument("--server", default=PUBLIC_SERVER)
    parser.add_argument("--out", default="lt-proposals.json")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()

    proposals, total = [], 0
    public = args.server == PUBLIC_SERVER
    for lang, (kind, language) in FILES.items():
        if args.lang and args.lang != lang:
            continue
        with open(os.path.join(args.directory, f"catalog-{kind}-{lang}.json"), encoding="utf-8") as h:
            entries = [(e["id"], e["example"]) for e in json.load(h)["entries"]]
        for text, spans in chunks(entries):
            for cid, (example, located) in assign(check(args.server, language, text), spans).items():
                for offset, m in located:
                    total += 1
                    hint = ", ".join(r["value"] for r in m["replacements"][:3]) or "-"
                    print(f"{lang} {cid}: {m['message']} [{m['rule']['id']}] "
                          f"«{example[offset:offset + m['length']]}» → {hint} | {example}")
                new = proposed(example, located)
                if new is None:
                    continue
                why = "; ".join(f"{m['message']} [{m['rule']['id']}]" for _, m in located)
                for file_kind in ([kind, "glosses"] if lang == "en" else [kind]):
                    proposals.append({"file": lang, "kind": file_kind, "id": cid, "field": "example",
                                      "old": example, "new": new, "severity": "?", "why": why,
                                      "source": "LanguageTool"})
            if public:
                time.sleep(15)  # 15 KB per 15 s stays under 75 KB per minute
    with open(args.out, "w", encoding="utf-8") as h:
        json.dump(proposals, h, ensure_ascii=False, indent=2)
        h.write("\n")
    print(f"summary: {total} match(es), {len(proposals)} proposal(s) in {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
