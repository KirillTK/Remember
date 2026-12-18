#!/usr/bin/env bash
# Validates the bundled word catalog (Remember/Resources/Catalog): the same strict rules as
# Services/Catalog/CatalogLoader.swift, so a content mistake fails CI instead of the app at launch.
# Prints one line per error and the joined entry count per language pair on success.
# Never change a concept id once it has shipped: words are linked to it.
# Usage: scripts/check-catalog.sh [catalog dir]
set -euo pipefail

# Keep in sync with Services/Catalog/CatalogModels.swift and WordCategory.stableID
# (CatalogScriptSyncTests compares these lines with the Swift enums).
LEVELS="A1 A2"
TOPICS="basics time food home travel nature people shopping leisure work health other"
POS="noun verb adjective adverb pronoun numeral preposition conjunction phrase other"
TERM_LANGUAGES="pl de en es"
GLOSS_LANGUAGES="ru uk en"

repo="$(cd "$(dirname "$0")/.." && pwd)"
dir="${1:-$repo/Remember/Resources/Catalog}"
export LEVELS TOPICS POS TERM_LANGUAGES GLOSS_LANGUAGES
exec python3 -I - "$dir" <<'PY'
import json
import os
import re
import sys

directory = sys.argv[1]
levels = os.environ["LEVELS"].split()
topics = os.environ["TOPICS"].split()
parts = os.environ["POS"].split()
term_languages = os.environ["TERM_LANGUAGES"].split()
gloss_languages = os.environ["GLOSS_LANGUAGES"].split()
id_pattern = re.compile(r"^[a-z][a-z0-9_]*(\.[a-z0-9_]+){0,3}\Z")
errors = []


def error(file, message):
    errors.append(f"{file}: {message}")


def no_duplicate_keys(pairs):
    seen = {}
    for key, value in pairs:
        if key in seen:
            raise ValueError(f"duplicate key '{key}'")
        seen[key] = value
    return seen


def load(name):
    path = os.path.join(directory, name)
    if not os.path.isfile(path):
        return None
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle, object_pairs_hook=no_duplicate_keys)
    except (ValueError, OSError) as problem:
        error(name, f"invalid JSON ({problem})")
        return None


def check_keys(file, where, obj, required, optional=()):
    if not isinstance(obj, dict):
        error(file, f"{where} is not an object")
        return False
    ok = True
    for key in obj:
        if key not in required and key not in optional:
            error(file, f"{where}: unknown key '{key}'")
            ok = False
    for key in required:
        if key not in obj:
            error(file, f"{where}: missing key '{key}'")
            ok = False
    return ok


def check_text(file, where, obj, key, required):
    if key not in obj:
        return
    value = obj[key]
    if not isinstance(value, str):
        error(file, f"{where}: '{key}' is not a string")
    elif not value.strip():
        error(file, f"{where}: '{key}' is empty")
    elif value != value.strip():
        error(file, f"{where}: '{key}' has leading or trailing whitespace")
    elif len(value) > 500:
        error(file, f"{where}: '{key}' is longer than 500 characters")


def check_id(file, where, value, seen):
    if not isinstance(value, str) or len(value) > 64 or not id_pattern.match(value):
        error(file, f"{where}: bad id {value!r}")
        return False
    if value in seen:
        error(file, f"{where}: duplicate id '{value}'")
        return False
    seen.add(value)
    return True


concepts = {}
concepts_file = "catalog-concepts.json"
data = load(concepts_file)
if data is None:
    if not os.path.isfile(os.path.join(directory, concepts_file)):
        error(concepts_file, "file is missing")
elif check_keys(concepts_file, "root", data, ["version", "concepts"]):
    if data["version"] != 1:
        error(concepts_file, f"version {data['version']!r} is not 1")
    if not isinstance(data["concepts"], list):
        error(concepts_file, "'concepts' is not a list")
    else:
        seen = set()
        for index, concept in enumerate(data["concepts"]):
            where = f"concepts[{index}]"
            if not check_keys(concepts_file, where, concept, ["id", "level", "topic", "pos", "rank"]):
                continue
            if check_id(concepts_file, where, concept["id"], seen):
                concepts[concept["id"]] = concept
            if concept["level"] not in levels:
                error(concepts_file, f"{where}: level {concept['level']!r} not in {levels}")
            if concept["topic"] not in topics:
                error(concepts_file, f"{where}: topic {concept['topic']!r} not in {topics}")
            if concept["pos"] not in parts:
                error(concepts_file, f"{where}: pos {concept['pos']!r} not in {parts}")
            rank = concept["rank"]
            if isinstance(rank, bool) or not isinstance(rank, int) or rank <= 0:
                error(concepts_file, f"{where}: rank {rank!r} is not a positive integer")

languages = {}
for kind, allowed, text_key in (("terms", term_languages, "term"), ("glosses", gloss_languages, "gloss")):
    for language in sorted(allowed):
        name = f"catalog-{kind}-{language}.json"
        data = load(name)
        if data is None:
            continue
        if not check_keys(name, "root", data, ["version", "language", "entries"]):
            continue
        if data["version"] != 1:
            error(name, f"version {data['version']!r} is not 1")
        if data["language"] != language:
            error(name, f"language {data['language']!r} does not match the file name")
        if not isinstance(data["entries"], list):
            error(name, "'entries' is not a list")
            continue
        ids = set()
        for index, entry in enumerate(data["entries"]):
            where = f"entries[{index}]"
            if not check_keys(name, where, entry, ["id", text_key], ["example"]):
                continue
            check_id(name, where, entry["id"], ids)
            if entry["id"] not in concepts:
                error(name, f"{where}: id '{entry['id']}' is not in the concept list")
            check_text(name, where, entry, text_key, True)
            check_text(name, where, entry, "example", False)
        languages[(kind, language)] = ids

# Files for unknown languages are errors too.
for file in sorted(os.listdir(directory)) if os.path.isdir(directory) else []:
    match = re.match(r"^catalog-(terms|glosses)-([a-z]+)\.json\Z", file)
    if match:
        allowed = term_languages if match.group(1) == "terms" else gloss_languages
        if match.group(2) not in allowed:
            error(file, f"language '{match.group(2)}' is not one of {allowed}")
    elif file.startswith("catalog-") and file != concepts_file:
        error(file, "unexpected file")

if errors:
    for line in errors:
        print(f"error: {line}")
    print(f"summary: {len(errors)} error(s)")
    sys.exit(1)

for term in term_languages:
    for translation in gloss_languages:
        if term == translation:
            continue
        terms = languages.get(("terms", term))
        glosses = languages.get(("glosses", translation))
        count = len(terms & glosses) if terms is not None and glosses is not None else 0
        print(f"info: {term} <- {translation}: {count} entries")
print(f"summary: ok, {len(concepts)} concepts")
PY
