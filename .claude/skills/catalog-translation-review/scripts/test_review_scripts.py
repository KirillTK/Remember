#!/usr/bin/env python3
"""Offline tests for the catalog review scripts (network calls are replaced).

Usage: python3 -I -m unittest discover -s .claude/skills/catalog-translation-review/scripts -p 'test_*.py'
"""
import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
import urllib.error
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import apply_fixes  # noqa: E402
import lt_check  # noqa: E402
import wikt_check  # noqa: E402


def write_catalog(directory, files):
    """files: {"terms-en": [(id, term, example)], "glosses-ru": [...]} -> catalog JSON files."""
    for name, rows in files.items():
        kind, lang = name.split("-")
        field = "term" if kind == "terms" else "gloss"
        entries = [{"id": cid, field: text, "example": example} for cid, text, example in rows]
        with open(os.path.join(directory, f"catalog-{name}.json"), "w", encoding="utf-8") as h:
            json.dump({"version": 1, "language": lang, "entries": entries}, h, ensure_ascii=False)


def run_main(module, *argv):
    out = io.StringIO()
    with mock.patch.object(sys, "argv", [module.__name__, *argv]), contextlib.redirect_stdout(out):
        code = module.main()
    return code, out.getvalue()


def lt_match(offset, length, replacements=(), rule="SOME_RULE"):
    return {"offset": offset, "length": length, "message": "msg", "rule": {"id": rule},
            "replacements": [{"value": r} for r in replacements]}


class LanguageToolChunksTests(unittest.TestCase):
    def test_splits_under_the_byte_limit_and_keeps_offsets(self):
        entries = [("a", "Ich habe ein Hund."), ("b", "Gut."), ("c", "Das ist  gut.")]
        pieces = list(lt_check.chunks(entries, limit=22))
        self.assertEqual([[cid for _, cid, _ in spans] for _, spans in pieces], [["a"], ["b", "c"]])
        for text, spans in pieces:
            self.assertLessEqual(len(text.encode()), 22)
            for start, _, example in spans:
                self.assertEqual(text[start:start + len(example)], example)

    def test_limit_counts_bytes_not_characters(self):
        # 10 Cyrillic letters are 20 bytes, so two of them do not fit in 30 bytes.
        pieces = list(lt_check.chunks([("a", "ж" * 10), ("b", "ж" * 10)], limit=30))
        self.assertEqual(len(pieces), 2)


class LanguageToolAssignTests(unittest.TestCase):
    def setUp(self):
        self.text, self.spans = next(lt_check.chunks([("a", "One two."), ("b", "Three four.")]))

    def test_maps_a_match_to_its_example_with_a_local_offset(self):
        found = lt_check.assign([lt_match(self.text.index("four"), 4)], self.spans)
        self.assertEqual(list(found), ["b"])
        example, located = found["b"]
        self.assertEqual(example, "Three four.")
        self.assertEqual(located[0][0], example.index("four"))

    def test_drops_repeated_sentence_start_rules(self):
        match = lt_match(0, 3, rule="GERMAN_WORD_REPEAT_BEGINNING_RULE")
        self.assertEqual(lt_check.assign([match], self.spans), {})


class LanguageToolProposedTests(unittest.TestCase):
    def test_applies_every_non_overlapping_replacement(self):
        example = "Ich habe ein Hund ."
        located = [(9, lt_match(9, 3, ["einen"])), (17, lt_match(17, 2, ["."]))]
        self.assertEqual(lt_check.proposed(example, located), "Ich habe einen Hund.")

    def test_skips_an_overlapping_match(self):
        located = [(0, lt_match(0, 5, ["Hi"])), (2, lt_match(2, 3, ["xx"]))]
        self.assertEqual(lt_check.proposed("Hello world", located), "Hexx world")

    def test_returns_none_without_replacements(self):
        self.assertIsNone(lt_check.proposed("Gut.", [(0, lt_match(0, 3))]))


class LanguageToolMainTests(unittest.TestCase):
    def test_writes_en_proposals_for_terms_and_glosses(self):
        with tempfile.TemporaryDirectory() as directory:
            write_catalog(directory, {"terms-en": [("color.noun", "color", "I like the colour red.")]})
            out = os.path.join(directory, "proposals.json")

            def fake_check(server, language, text):
                self.assertEqual(language, "en-US")
                return [lt_match(text.index("colour"), 6, ["color"])]

            with mock.patch.object(lt_check, "check", fake_check):
                code, printed = run_main(lt_check, directory, "--lang", "en", "--server", "http://localhost:1", "--out", out)
            self.assertEqual(code, 0)
            self.assertIn("summary: 1 match(es), 2 proposal(s)", printed)
            with open(out, encoding="utf-8") as h:
                proposals = json.load(h)
            self.assertEqual([p["kind"] for p in proposals], ["terms", "glosses"])
            self.assertEqual(proposals[0]["new"], "I like the color red.")


class WiktionaryNormalizeTests(unittest.TestCase):
    def test_candidates(self):
        self.assertEqual(wikt_check.candidates("kłaść / położyć", "pl"), {"kłaść", "położyć"})
        self.assertEqual(wikt_check.candidates("der Apfel (Obst)", "de"), {"apfel"})
        self.assertEqual(wikt_check.candidates("sich anziehen", "de"), {"anziehen"})
        self.assertEqual(wikt_check.candidates("kłaść się", "pl"), {"kłaść"})
        self.assertEqual(wikt_check.candidates("я́блоко, ёлка", "ru"), {"яблоко", "елка"})
        self.assertEqual(wikt_check.candidates("п’ятнадцять", "uk"), {"п'ятнадцять"})

    def test_headword(self):
        self.assertEqual(wikt_check.headword("to go (by vehicle)"), "go")
        self.assertEqual(wikt_check.headword("a hundred"), "hundred")
        self.assertEqual(wikt_check.headword("I"), "I")


class WiktionaryMatchTests(unittest.TestCase):
    def test_exact_whole_word_and_stem_matches(self):
        self.assertTrue(wikt_check.matches({"ковбаса"}, {"ковбаса", "сосиска"}))
        self.assertTrue(wikt_check.matches({"anziehen"}, {"sich anziehen"}))
        self.assertTrue(wikt_check.matches({"owoce"}, {"owoc"}))
        self.assertTrue(wikt_check.matches({"носки"}, {"носок"}))

    def test_different_words_do_not_match(self):
        self.assertFalse(wikt_check.matches({"сосиска"}, {"ковбаса"}))
        self.assertFalse(wikt_check.matches({"кот"}, {"кит"}))
        self.assertFalse(wikt_check.matches({"zaraz"}, {"niedługo", "wkrótce"}))
        self.assertFalse(wikt_check.matches({"an"}, {"anziehen"}))
        self.assertFalse(wikt_check.matches({"kot"}, {"kotlet"}))  # too short for a stem match


def page(**translations):
    """A kaikki.org JSONL page with one sense: page(ru=["я́блоко"], pl=["jabłko"])."""
    rows = [{"lang_code": lang, "word": word} for lang, words in translations.items() for word in words]
    return json.dumps({"pos": "noun", "senses": [{"translations": rows}]})


class WiktionaryLookupTests(unittest.TestCase):
    def setUp(self):
        self.cache = tempfile.TemporaryDirectory()
        self.addCleanup(self.cache.cleanup)
        not_found = urllib.error.HTTPError("url", 404, "Not Found", None, None)
        patcher = mock.patch.object(wikt_check.urllib.request, "urlopen", side_effect=not_found)
        self.urlopen = patcher.start()
        self.addCleanup(patcher.stop)

    def cache_page(self, word, text):
        name = wikt_check.urllib.parse.quote(word, safe="") + ".jsonl"
        with open(os.path.join(self.cache.name, name), "w", encoding="utf-8") as h:
            h.write(text)

    def test_translations_strip_stress_marks(self):
        self.assertEqual(wikt_check.translations(page(ru=["я́блоко"]))["ru"], {"яблоко"})

    def test_merges_the_term_with_the_concept_id_word(self):
        self.cache_page("fall", page(ru=["падать"]))
        self.cache_page("autumn", page(ru=["осень"]))
        used, found = wikt_check.lookup("fall", "autumn.noun", self.cache.name)
        self.assertEqual(used, "fall + autumn")
        self.assertEqual(found["ru"], {"падать", "осень"})

    def test_falls_back_to_the_singular(self):
        self.cache_page("sock", page(pl=["skarpetka"]))
        used, found = wikt_check.lookup("socks", "socks.noun", self.cache.name)
        self.assertEqual(used, "sock")
        self.assertEqual(found["pl"], {"skarpetka"})

    def test_missing_pages_give_no_data_and_are_cached(self):
        self.assertEqual(wikt_check.lookup("blorp", "blorp.noun", self.cache.name), ("blorp", None))
        calls = self.urlopen.call_count
        wikt_check.lookup("blorp", "blorp.noun", self.cache.name)
        self.assertEqual(self.urlopen.call_count, calls)

    def test_main_flags_only_mismatches(self):
        with tempfile.TemporaryDirectory() as directory:
            write_catalog(directory, {
                "terms-en": [("soon.adverb", "soon", "I'll be back soon."), ("apple.noun", "apple", "An apple.")],
                "terms-pl": [("soon.adverb", "zaraz", "Zaraz wracam."), ("apple.noun", "jabłko", "Jabłko.")],
                "terms-de": [("soon.adverb", "bald", "Ich bin bald zurück."), ("apple.noun", "der Apfel", "Ein Apfel.")],
                "glosses-ru": [("soon.adverb", "скоро", "Я скоро вернусь."), ("apple.noun", "яблоко", "Яблоко.")],
                "glosses-uk": [("soon.adverb", "скоро", "Я скоро повернуся."), ("apple.noun", "яблуко", "Яблуко.")],
            })
            self.cache_page("soon", page(pl=["niedługo", "wkrótce"], de=["bald"], ru=["скоро"], uk=["скоро"]))
            self.cache_page("apple", page(pl=["jabłko"], de=["Apfel"], ru=["я́блоко"]))
            out = os.path.join(directory, "report.json")
            code, printed = run_main(wikt_check, directory, "--cache", self.cache.name, "--out", out)
            self.assertEqual(code, 0)
            with open(out, encoding="utf-8") as h:
                report = json.load(h)
            # apple has no uk translation: an empty table is skipped, not flagged.
            self.assertEqual([(f["lang"], f["id"]) for f in report["flags"]], [("pl", "soon.adverb")])
            self.assertEqual(report["no_data"], [])
            self.assertIn("summary: 1 flag(s)", printed)


class ApplyFixesTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        write_catalog(self.directory.name, {"glosses-uk": [("sausage.noun", "ковбаса", "Я люблю ковбаски з грилю.")]})
        self.path = os.path.join(self.directory.name, "catalog-glosses-uk.json")

    def apply(self, fixes):
        fixes_path = os.path.join(self.directory.name, "fixes.json")
        with open(fixes_path, "w", encoding="utf-8") as h:
            json.dump(fixes, h, ensure_ascii=False)
        with mock.patch.object(sys, "argv", ["apply_fixes.py", fixes_path, self.directory.name]), \
                contextlib.redirect_stdout(io.StringIO()):
            return apply_fixes.main()

    def example(self):
        with open(self.path, encoding="utf-8") as h:
            return json.load(h)["entries"][0]["example"]

    def fix(self, old):
        return {"file": "uk", "id": "sausage.noun", "field": "example", "old": old, "new": "Я люблю ковбаски з гриля."}

    def test_applies_a_current_fix(self):
        self.assertEqual(self.apply([self.fix("Я люблю ковбаски з грилю.")]), 0)
        self.assertEqual(self.example(), "Я люблю ковбаски з гриля.")

    def test_refuses_a_stale_list_and_writes_nothing(self):
        fixes = [self.fix("Я люблю ковбаски з грилю."), self.fix("something older")]
        self.assertEqual(self.apply(fixes), 1)
        self.assertEqual(self.example(), "Я люблю ковбаски з грилю.")


if __name__ == "__main__":
    unittest.main()
