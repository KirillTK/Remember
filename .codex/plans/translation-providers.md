# Translation providers: cheapest first, paid Google only where needed, remote kill switch

Status: draft for discussion (2026-12-11). Replaces the open tracker item
"decision on the unofficial Google Translate endpoint (guideline 5.2.2 risk)".

## Goal

- Translate with free/on-device services first; call paid Google Cloud only when they fail or
  when we need data only Google gives (part-of-speech labels).
- Drop the unofficial `translate.googleapis.com/translate_a/single` endpoint (5.2.2 risk).
- Turn any provider off remotely without an app update.

## Today (code)

| Need | Source now |
|---|---|
| Main translation | Apple on-device (iOS 18+, pack installed) → unofficial Google → MyMemory (`TranslationService.swift`) |
| Alternatives | unofficial Google `dt=t,bd,at` + MyMemory in parallel (`TranslationAlternatives.swift`) |
| Part-of-speech labels | only unofficial Google `bd` |
| Voice | `AVSpeechSynthesizer`, on device |
| Catalog words | bundled data, no network |

## Providers

| Provider | Cost | Key | Notes |
|---|---|---|---|
| Apple Translation | free, on device | none | iOS 18+; needs language pack (user consent via `prepareTranslation()`); no POS, no alternatives |
| MyMemory | free: ~5k chars/day anon, ~50k with `de=` email | none | weak on single words; gives alternatives (matches) |
| Google Cloud Translation v2 | 500k chars/month free, then $20/M | server | official; **no POS/dictionary data** (no `bd`) |
| DeepL API Free | 500k chars/month free | server | good quality; pl/en/de/ru/uk supported; no POS |
| Azure Translator F0 | 2M chars/month free | server | dictionary lookup endpoint returns alternatives **with POS** (en↔x pairs only) |
| LibreTranslate | free self-hosted / paid public | — | weaker quality; skip |
| Lingva / other Google mirrors | free | — | same 5.2.2 problem; skip |
| Wiktionary REST | free, CC BY-SA (attribution) | none | POS for pl/en/de headwords; definitions, not ru/uk translations |
| `NLTagger .lexicalClass` | free, on device | none | POS guess on a single word is weak; Polish support unverified |

Note: to be verified before choosing — prices/quotas above are from memory, not checked today.

## Order (proposal)

Main translation:
1. Catalog / local dictionary hit (word already known) → no network.
2. Apple on-device (prompt pack download in the wizard after picking the pair, plus Settings).
3. MyMemory (free).
4. Paid tier through our Edge Function: DeepL Free → Google Cloud (whichever is enabled).

Alternatives + POS:
1. MyMemory matches (free).
2. Azure dictionary lookup (free tier, has POS) where the pair is supported (en↔ru/uk/de/pl).
3. POS fallback: Wiktionary or nothing (show alternatives without labels).

Paid calls only from step 4 / 2, and every paid result is cached locally per (text, pair).

## Provider abstraction (Swift: protocol, not abstract class)

```swift
enum TranslationProviderID: String, Codable { case apple, myMemory, server }  // server = Edge Function (cache → DeepL → Google)

protocol TranslationProvider: Sendable {
    var id: TranslationProviderID { get }
    func translate(_ text: String, from: Language, to: Language) async throws -> String
    func alternatives(_ text: String, pair: TranslationPair) async -> [TranslationAlternative]  // default: []
}

enum TranslationProviderFactory {
    static func make(_ id: TranslationProviderID) -> any TranslationProvider
    static func chain(_ config: TranslationConfig) -> [any TranslationProvider]  // enabled ids in config order
}
```

- Existing `TranslationService` protocol is extended into this; `AppleTranslator`, `MyMemoryTranslator`
  conform; `GoogleWebTranslator` is deleted; new `ServerTranslator` (Backend/) calls the Edge Function.
- `Translator.translate` walks `chain(config)`; `TranslationAlternativesService` merges alternatives
  from the same chain. `webFallback` logging moves into the chain walk.
- UI-test stub stays a branch in the entry point (or becomes a `stub` provider in DEBUG).

## Server proxy (paid keys never ship)

- One Edge Function `translate` holds DeepL/Google/Azure keys as secrets (only Backend/ talks to it).
- Guests have no session (soft sign-in): accept the publishable-key JWT, rate-limit per IP +
  per user, cap text length (same limit as Add Word input), daily global budget cap →
  returns 429 and the app falls back to the free chain.
- Logs: provider, pair, char count, status; never the text.

## Remote kill switch

Smallest option: a static JSON on the existing GitHub Pages site
(`docs/config/translation.json`), e.g.

```json
{ "version": 1,
  "translate": ["apple", "mymemory", "deepl", "google"],
  "alternatives": ["mymemory", "azure"],
  "disabled": [] }
```

- App fetches it at launch (ephemeral session, short timeout), caches the last good copy, and
  falls back to a bundled default. Unknown provider names are ignored.
- The Edge Function enforces its own on/off via secrets/env, so a paid provider can be cut
  even for old builds.
- Upgrade path if needed later: Supabase table with RLS read for authenticated + function for
  guests (no `anon` grants per invariants).

## Steps

1. Pack download prompt for Apple Translation (wizard + Settings), iOS 18+.
2. `TranslationProvider` list driven by the remote config; remove `GoogleWebTranslator`.
3. Local translation cache (SwiftData or file) keyed by normalized text + pair.
4. Edge Function `translate` (DeepL + Google Cloud) with rate limits and budget cap.
5. Alternatives: MyMemory + Azure dictionary; POS labels only where a source provides them.
6. App Privacy labels / privacy policy: list the providers that receive entered text.

## Open questions

- Is losing POS labels for non-English pairs acceptable (pl→ru, de→ru without Azure)?
- DeepL or Google as the first paid provider?
- Budget cap per month?
