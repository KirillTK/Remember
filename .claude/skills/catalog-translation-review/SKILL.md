---
name: catalog-translation-review
description: Review and fix the translation quality of the bundled word catalog (Remember/Resources/Catalog) — pl/de/en terms, ru/uk/en glosses and their parallel example sentences. Mechanical lint, per-language review against a checklist, web verification of doubtful items with a cited source, fixes applied as an auditable list, then the catalog checks. Run only when the user invokes /catalog-translation-review.
disable-model-invocation: true
---

# Catalog translation review (Remember)

The catalog is concept-based (see `.codex/plans/feedback-todo.md` › Decision log): one concept
(`catalog-concepts.json`: id, level, topic, pos, rank) has a term + example per studied language
(`catalog-terms-{pl,de,en}.json`) and a gloss + example per translation language
(`catalog-glosses-{ru,uk,en}.json`). Every gloss is shown for **all three** studied languages,
and all six examples are translations of **one** sentence. Check it from that angle.

Never change a concept id (words link to it); fix text only. Topic/pos/level changes are content
decisions: propose them, do not apply them silently.

## 1. Lint (mechanical)

```sh
python3 -I .claude/skills/catalog-translation-review/scripts/lint_catalog.py            # all
python3 -I .claude/skills/catalog-translation-review/scripts/lint_catalog.py --lang uk  # one language
```

- `error`: broken convention (missing entry, de noun without article, en gloss ≠ en term,
  wrong script, ru letters in uk or vice versa). Fix all.
- `warn`: suspicious (term not found in its own example, duplicate term, long example). Judge each:
  suppletive or heavily inflected forms (być → jestem, go → going, iść → idę) are fine.

Then a grammar/spelling pass over all examples with LanguageTool (public API, ~2 min; text only,
no user data; `--server http://localhost:8010` for a local Docker server):

```sh
python3 -I .claude/skills/catalog-translation-review/scripts/lt_check.py --out <scratchpad>/lt-proposals.json
```

It prints every match and writes the ones with a replacement as fix proposals. Most are false
positives (optional commas, Ukrainian purist replacements such as поліцейський → поліціянт, the
pl vocative-comma rule): keep only the confirmed ones (step 3) and apply them in step 4.

Meaning pass against English Wiktionary translation tables (kaikki.org, cached, ~3 min cold):

```sh
python3 -I .claude/skills/catalog-translation-review/scripts/wikt_check.py --cache <scratchpad>/wikt-cache --out <scratchpad>/wikt-report.json
```

It flags pl/de terms and ru/uk glosses that are not among the translations of the en word (or
the concept id's word). Most flags are gaps in Wiktionary (der Arzt, lekarz); look for a gloss
and a term that mean different things (zaraz "right away" vs скоро "soon").

After changing a script, run its offline tests (CI runs them too):
`python3 -I -m unittest discover -s .claude/skills/catalog-translation-review/scripts -p 'test_*.py'`.

## 2. Review per language

Go one file at a time (`--dump <lang>` prints `id | term/gloss | example | en example`), using
the English example as the pivot. Use [references/checklist.md](references/checklist.md) for the
per-language rules. For every concept, ask:

1. **Meaning:** is the term/gloss the most common A1 equivalent of the concept, and does the gloss
   fit all three studied-language terms (not only the Polish one)?
2. **Parallel:** does the example say the same thing as the English pivot? Small idiomatic shifts
   are fine; a different fact (other number, person, tense) is not.
3. **Natural:** would a native speaker say this sentence? Is it correct (case, gender, agreement,
   aspect, word order)?
4. **Level:** A1 words and grammar only; short (≤ ~8 words).

Severity: **high** wrong meaning or grammar error → must fix. **medium** unnatural, not parallel,
wrong register → fix. **low** style preference → list, fix only if cheap and certain.

## 3. Verify doubtful items on the web

For anything you are not sure about (a gloss choice, gender, aspect pair, a collocation),
check a dictionary before changing it and keep the source URL in the fix:
Wiktionary (`https://en.wiktionary.org/wiki/<word>`), for Polish also `https://sjp.pwn.pl`,
German `https://www.duden.de`, Ukrainian `https://goroh.pp.ua` or `https://slovnyk.ua`,
Russian `https://ru.wiktionary.org`. Use WebSearch / the web-fetch agent; do not guess.
No source and not certain → report it as a question for the user instead of fixing.

## 4. Fix as a list, then apply

Write the fixes to a JSON file in the scratchpad (not the repo):

```json
[{"file": "uk", "id": "cold.noun", "field": "example", "old": "...", "new": "...",
  "severity": "medium", "why": "...", "source": "https://..."}]
```

`file` is the language code; `pl de en` without a `kind` mean terms, `ru uk` mean glosses; give
`"kind": "glosses"` for the en gloss file. `field` is `term`, `gloss` or `example`.
`old` must match the current text exactly (stale fixes are refused).

```sh
python3 -I .claude/skills/catalog-translation-review/scripts/apply_fixes.py <fixes.json>
```

## 5. Verify and report

```sh
scripts/check-catalog.sh && python3 -I .claude/skills/catalog-translation-review/scripts/lint_catalog.py
```

Then run the unit test `-only-testing:RememberTests/CatalogLoaderTests` (AGENTS.md ›
Verification). Report to the user: counts per severity and language, a table of the applied
high/medium fixes (old → new, why, source), the low items not applied, and open questions.
Native-speaker review by the user stays the final gate; say so.
