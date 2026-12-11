# Batching strategies, measured

Issue #6. ADR-002's batching was tuned by hand on one page, and the alternatives, translating the whole page at once among them, were never measured. This doc measures them on four pages and recommends what to ship.

**Recommendation: keep today's batching.** No alternative is meaningfully faster without translating worse, and the whole page at once is both slower and worse. The time and quality left on the table are in the fallback and in words that bleed between packed units, not in batch or pack sizes (see Follow-ups).

## Today's batching

It works at two levels:

- **content.js** sends 150 characters first, then batches of up to 800 characters or 30 units, nearest the viewport first, one at a time
- **Packer** groups short units (≤ 80 characters) into requests of up to 12 units or 300 characters, joined by `"; "`; longer units go alone. A unit whose runs come back reordered or missing is translated again run by run (a fallback)

## Method

**Corpus.** `make bench-capture` loads four pages in the WebKit harness from #2 (`tests/extension/fixtures.js`), clicks the toolbar button, and saves the batches the real `content.js` sends, once per content batching: as shipped, bigger (300 characters first, then 1,600 or 60 units), and the whole page in one batch. A page's three loads run side by side, so they see the same news. The captures stay out of git.

| Page | URL | Units | Characters |
|---|---|--:|--:|
| nrk-front | https://www.nrk.no/ | 191 | 3,700 |
| nrk-article | [Hydrogenfergene mellom Bodø og Lofoten forsinket til 2027](https://www.nrk.no/trondelag/hydrogenfergene-mellom-bodo-og-lofoten-forsinket-til-2027-1.18036407) | 253 | 16,983 |
| wikipedia | https://no.wikipedia.org/wiki/Brunost | 167 | 12,375 |
| government | https://www.skatteetaten.no/person/skatt/skattemelding/ | 93 | 3,721 |

The article's count includes its related-article lists, the comments teaser and the footer; Wikipedia's includes the infobox, the references and the navigation boxes. That is what `content.js` collects.

**Bench.** `make bench` translates each capture through `Batch.translate` (`Core/Batch.swift`), the loop the extension runs, with a fresh `.highFidelity` session per strategy and only the `Packer.Limits` changed. Each session translates one sentence before the clock starts, so the model is loaded, as it is once the extension has run. Batches run one after another, as `Translator` runs them.

- **First English**: when the first batch's translations are back. **Total**: when the last batch's are
- **Requests**: pack requests. **Fallbacks**: units translated again run by run, and the run requests that took
- The English for every unit, side by side across strategies, for the units where they differ (`bench/results/<page>.md`)

Not measured: native messaging, `content.js`'s 150 ms debounce and writing to the page, which add the same per batch to every strategy, and scrolling, which reorders later batches.

**Machine.** MacBook Air M4 (Mac16,12, 32 GB), macOS 27.2.1.

**Noise.** The model is deterministic: three full sweeps gave the same English for every unit of every strategy (4,938 translations per sweep), so a difference in the English between strategies comes from the strategy. Timing is steady within a sweep (three baseline runs on the government page: 14.7, 14.6, 14.6 s) but drifts up to 6% between sweeps (the article's baseline: 69.0, 65.2, 68.6 s). Differences in total time under about 6% are noise. The numbers below are from the third sweep.

## Strategies

| Strategy | Content batching | Packer limits |
|---|---|---|
| baseline | shipped (150, then 800 / 30 units) | shipped (80-char short units, 300 chars / 12 units) |
| page-packed | whole page | shipped |
| page-one-request | whole page | none: every unit in one request |
| no-packing | shipped | 1 unit per request |
| packs-600x24 | shipped | 600 chars / 24 units |
| packs-1000x50 | shipped | 1,000 chars / 50 units |
| paragraphs-packed | shipped | units up to 600 chars packed too, 1,000 chars / 12 units |
| batches-300-1600 | 300, then 1,600 / 60 units | shipped |

The first seven are the issue's; paragraphs-packed was added after the cost per request turned out to be per request, not per sentence (below).

## Results

### Time

First English / total, in seconds:

| Strategy | nrk-front | nrk-article | wikipedia | government | All four | vs baseline |
|---|--:|--:|--:|--:|--:|--:|
| baseline | 1.0 / 16.6 | 1.3 / 68.6 | 0.8 / 76.4 | 0.8 / 14.7 | 176 | |
| page-packed | 15.5 / 15.5 | 66.5 / 66.5 | 75.0 / 75.0 | 14.2 / 14.2 | 171 | −3% |
| page-one-request | 34.0 / 34.0 | 140.7 / 140.7 | 157.7 / 157.7 | 19.5 / 19.5 | 352 | +100% |
| no-packing | 1.9 / 38.7 | 2.2 / 85.4 | 2.1 / 88.9 | 0.8 / 24.3 | 237 | +35% |
| packs-600x24 | 0.8 / 16.1 | 1.1 / 63.6 | 0.6 / 75.1 | 0.8 / 14.2 | 169 | −4% |
| packs-1000x50 | 0.8 / 16.4 | 1.1 / 63.1 | 0.7 / 74.6 | 0.8 / 14.1 | 168 | −5% |
| paragraphs-packed | 1.1 / 17.7 | 1.1 / 55.7 | 0.8 / 79.6 | 0.6 / 12.5 | 165 | −6% |
| batches-300-1600 | 1.4 / 17.1 | 1.4 / 63.9 | 1.4 / 75.9 | 1.1 / 14.6 | 172 | −3% |

- **Packing matters; pack and batch sizes don't.** Without packing, a page takes 35% longer in all, and 2.3× as long on the front page. Every packing variant lands within 6% of the baseline, inside the noise between sweeps
- **The whole page in one batch delays all of it.** page-packed saves 3% in total, but its first English arrives when the last does, 14–75 s in instead of about a second
- **Bigger content batches only delay the first English** (1.1–1.4 s instead of 0.8–1.3 s): the first batch is bigger, and nothing else gets cheaper
- **Bigger packs answer the first batch 0.2 s sooner** on three pages: its 14 short units fit one pack instead of two. Totals don't change
- **Packing paragraphs is the only real saving**: 19% on the article and 15% on the government page, where long units go two or three per request. It loses on Wikipedia, where bigger packs make more link-dense paragraphs fall back (10 instead of 6)

### Requests and fallbacks

Pack requests + run requests / fallback units:

| Strategy | nrk-front | nrk-article | wikipedia | government |
|---|--:|--:|--:|--:|
| baseline | 21 + 6 / 3 | 106 + 10 / 3 | 48 + 98 / 6 | 25 + 0 / 0 |
| page-packed | 17 + 3 / 1 | 94 + 9 / 2 | 42 + 98 / 6 | 22 + 0 / 0 |
| page-one-request | 1 + 81 / 72 | 1 + 216 / 196 | 1 + 336 / 104 | 1 + 13 / 13 |
| no-packing | 193 + 0 / 0 | 253 + 9 / 2 | 167 + 97 / 5 | 93 + 0 / 0 |
| packs-600x24 | 14 + 4 / 2 | 98 + 10 / 3 | 42 + 99 / 7 | 21 + 0 / 0 |
| packs-1000x50 | 8 + 10 / 6 | 95 + 12 / 5 | 39 + 99 / 7 | 20 + 0 / 0 |
| paragraphs-packed | 21 + 6 / 3 | 34 + 10 / 3 | 29 + 121 / 10 | 11 + 0 / 0 |
| batches-300-1600 | 19 + 7 / 4 | 101 + 9 / 2 | 46 + 100 / 7 | 23 + 0 / 0 |

On Wikipedia, every strategy spends about 100 run requests on its fallbacks. In the baseline, 5 of its 6 fallback units are paragraphs with 16–33 links each, whose runs came back reordered: each run goes alone, and the paragraph's first translation is thrown away. By the cost model below, the run requests take about 25 s of the page's 76 s.

No strategy left a run untranslated, and no request failed.

### What a request costs

Over the 1,702 pack requests of the last sweep (all strategies but page-one-request), a request costs **0.14 s plus 3.1 ms per character** (R² 0.96). The number of units in it adds nothing (−2 ms per unit). Cost per character holds at 3.1–3.2 ms from 50 to 1,100 characters, so the model's cost is per request and per character, not per sentence: packing saves the 0.14 s of each request it merges, and nothing else. A whole page in one request costs more, 4.1–5.4 ms per character.

### The whole page in one request

The model translates the whole page (the English comes back at 84–103% of the source's length) but drops the run tags for most of it: 127 of 191 units come back tagged on the front page, 80 of 93 on the government page, 68 of 167 on Wikipedia and 59 of 253 on the article. Every untagged unit falls back run by run, so the strategy pays for the page twice. It is the slowest strategy everywhere.

## Quality

Measured by reading `bench/results/<page>.md`, and by counting units whose English shows a word that moved across a pack boundary: it ends in a space its Norwegian doesn't, or glues a lowercase letter to a capital ("CareerFront"), after `content.js`'s rule that each node keeps its edge whitespace.

| Strategy | nrk-front | nrk-article | wikipedia | government | All four |
|---|--:|--:|--:|--:|--:|
| baseline | 3 | 4 | 3 | 0 | 10 |
| page-packed | 5 | 1 | 3 | 2 | 11 |
| page-one-request | 19 | 10 | 7 | 36 | 72 |
| no-packing | 0 | 0 | 0 | 0 | 0 |
| packs-600x24 | 6 | 4 | 4 | 4 | 18 |
| packs-1000x50 | 10 | 5 | 5 | 3 | 23 |
| paragraphs-packed | 4 | 11 | 14 | 1 | 30 |
| batches-300-1600 | 4 | 1 | 3 | 3 | 11 |

- **Without packing, short labels lose their meaning.** "Agder" → "Regret", "Troms" → "Drum", "Yr" → "drizzle", "Avstemning" → "harmonization", "Direkte" → "direct", "Kostet 18 mrd. kr" → "Costed 18 million kr.". Packed, all of them are right. This is ADR-002's reason to pack, confirmed
- **Packed neighbours bleed, today included.** The model moves a word across the `"; "` between two units, and each keeps its tag on the wrong text: "Karriere; Forside" → "CareerFront " and "page"; "Podkast" → "PodcastChristmas ". `assemble` can't see it: every run came back. Bigger packs bleed about twice as often (18–23 suspects against 10), packing paragraphs three times (30, with paragraph openings like "When" and "The" moving to the previous paragraph), and the whole page in one request seven times
- **Different neighbours change the wording, without a direction.** Strategies that pack the same units with different neighbours (page-packed, batches-300-1600, bigger packs) give different English for 8–26% of units, mostly synonyms and articles ("Missing references" / "Missing reports", "Read the full answer to" / "Read the full response from"). Neither side reads better overall
- **A separator survives when a unit ends in a punctuation-only run.** In "… hos Wayback Machine." the model folds the final "." into the link's run, the "." run comes back empty, and `assemble` only strips the separator from the last run, so the page shows "Wayback Machine.; ". It happens in every packing strategy, 3 times on Wikipedia today and 14 times with paragraphs packed (references end in a link and a period)
- **Fallback units read worst.** A Wikipedia paragraph translated link by link loses its sentences: each link's text is translated with no context around it

## Recommendation

Keep today's batching: `content.js`'s 150 / 800 / 30 and `Packer`'s 80 / 300 / 12. ADR-002 stands.

- Every alternative is within noise of it in total time, or slower
- It has the earliest first English of the strategies that don't bleed more (0.8–1.3 s)
- Of the strategies that pack, it bleeds least, together with the two that change only content batching

Bigger packs (packs-600x24) would answer the first batch 0.2 s sooner on three pages, for twice the bleed. Not worth it.

## Follow-ups

In order of what they would gain:

1. **A cheaper, better fallback** (#12). On link-dense pages, fallbacks are a third of the time and the worst English. Translating the unit alone first, before going run by run, may map back; failing that, the unit's sentences could be translated whole and written into its first run, rather than link by link
2. **Detect bleed** (#13). A unit whose English ends in a moved word, or a neighbour that lost its first word, could be retranslated alone. That would fix today's bleed, and could make paragraph packing (−15–19% on prose) safe to ship
3. **Strip the separator from the last run that came back**, not from the last run, in `Packer.assemble` (#14)

The bench measures each of these: run `make bench` before and after.
