# A cheaper, better fallback

Issue #12. When a unit's runs came back reordered or with one missing, `Batch.translate` translated it again run by run. On link-dense pages that was a third of the time and the worst English (`2026-12-10-batching-strategies-design.md`). This doc looks at what the model returns for those units and changes what happens to them.

**Decision: keep the English the model already gave, and write it into the unit's runs in reading order.** Only a unit that lost words in a shared pack is asked for again, alone. Run by run stays as the last resort.

## What comes back

The model's answer for every unit that fell back on the bench's four pages, with its run tags:

- **Reordered (7 of 11 units, all alone in their request).** The English is complete and reads well. One to three short pieces moved in each: "I [1805] skrev [Ole Olsen Evenstad] … sitt ostemanuskript" → "In [1805], [Ole Olsen Evenstad] … **wrote** his cheese manuscript". For this the whole answer was thrown away and up to 29 runs were translated one at a time, as "in 1805 wrote Ole Olsen Evenstad … sit your cheese manuscript"
- **Missing (4 of 11, all in packs of 12).** The unit's words went to a neighbour or were dropped: "Հայերեն" → nothing, its "Armenian" untagged between two other units

So the issue's first idea, retrying the unit alone, can't help the units that cost the most: they are over 80 characters, so they already were alone, and the model gives the same answer to the same request. It does help the units that lost words in a pack.

## Design

**Reading order.** The runs' nodes have a fixed order on the page, so the English reads right if the runs it is written into never go back. `Packer.assemble` takes the pieces of the answer in order and chooses which stay in the run they are tagged with:

1. The choice that leaves English in the most runs with words, so links keep their text
2. Among those, the one that keeps the most characters in place

Every other piece joins the run before or after it, whichever is longer in Norwegian: likelier the sentence than a link in it (`Packer` doesn't know which runs are links). Joined, the runs are always the model's answer, word for word. This costs no request.

**Words missing.** A unit alone in its request has all its English in the answer, so a run that didn't come back was merged into another and is left empty. Untagged text is the unit's own too. In a shared pack the words may be in a neighbour, so the unit gets a request of its own.

**Run by run** is left for a unit whose own request fails or has no attributed text.

### The cost

The English is right, but a link can end up with a neighbour's word or without text. An empty link can't be clicked until the toolbar button brings back the Norwegian. Run by run never did that. The measurements below say it is rare.

### Not chosen

- **Retry alone, then run by run:** no gain for the units that were already alone (above)
- **All the English in the first run:** reads right, but empties every link in the paragraph
- **Translate sentence by sentence:** limits the damage to one sentence, for more requests and less context, and still needs a fallback for the sentence that moved
- **Move the link nodes to the English order in `content.js`:** keeps every link whole, but rearranges nodes the page's own scripts hold on to, and the toggle would have to undo it

## Results

`make bench ARGS="--strategy baseline"` on one capture, before and after (MacBook Air M4, macOS 27.2.1):

| Page | Total before | Total after | Requests + run requests before | After | Moved | Retried | Fallbacks |
|---|--:|--:|--:|--:|--:|--:|--:|
| nrk-front | 18.5 s | 17.6 s | 22 + 3 | 24 + 0 | 0 | 2 | 2 → 0 |
| nrk-article | 69.0 s | 63.1 s | 107 + 10 | 108 + 0 | 2 | 1 | 3 → 0 |
| wikipedia | 76.0 s | 47.8 s | 48 + 98 | 49 + 0 | 5 | 1 | 6 → 0 |
| government | 15.1 s | 14.6 s | 25 + 0 | 25 + 0 | 0 | 0 | 0 → 0 |

- **Wikipedia takes 37% less time**: its 98 run requests took 26 s. On nrk-article, the 10 run requests took about 2 s. The rest of the differences is drift between sweeps (up to 6%)
- **Nothing is left untranslated**, before or after, and first English is unchanged (0.8–1.4 s)
- **The only other English that changed** is three units that lose a stray `"; "` (#14, below)

The English, before and after:

| Norwegian | Run by run | Now |
|---|---|---|
| mysost (dansk også myseost, svensk: messmör | mozzarella cheese (Dutch also whey cheese, Swedish: mess butter | whey cheese (also Danish: myseost, Swedish: messmör |
| budeie på Solbråsetra i Sør-Fron kommune | a maid at Sunburn trail in South-Fron municipality | a dairymaid at Solbråsetra in the Sør-Fron municipality |
| Brunostene fra TINE produseres i dag på | The brown cheeses from thaw It is produced today at | The brown cheeses from TINE are currently produced at |
| store forsinkelser og millionbøter for rederiet | large delays and million fines for the shipping company | major delays and million-dollar fines for the shipping company |

### On pages it wasn't designed on

The same mapping on the first 40 units over 80 characters with at least three worded runs, from each of six other pages (Wikipedia's Roald Amundsen, Stavkirke, Hurtigruten, Hardangerfjorden and Lakselv; snl.no's brunost), each unit in its own request:

- 171 units, 56 of which would have fallen back, for 648 run requests. None does now
- No answer was cut short (the moved units' English is 0.95–1.24× the Norwegian's length) and no text came back without a tag
- **15 of 1,436 runs with words end up without any**: 6 are links, like "tiler" and "lafteverk", most of them merged by the model into the words before. The rest are words like "i" between two links
- Of the short runs (under 30 characters) in those 56 units, 2 took on several of a neighbour's words: "hvetemel" → "baked with wheat flour", "meieriene" → "dairies gradually added iron to the cheese"

## Also fixed

`assemble` took the `"; "` separator off a unit's last run. When words move, the English can end in another run, so it now comes off the last words. That is also #14: in "… hos Wayback Machine." the final "." is folded into the link, and the page showed "Wayback Machine.; ".

## Follow-ups

- Words that bleed between packed units (#13) are untouched: a unit whose runs all came back is still taken as it is
- `content.js` gives each node back its Norwegian edge space (#16). That is needed when runs are translated one at a time, but in a whole sentence it can put a space before a comma: "September 1, 2001 , when". One unit on the four pages had that before, and two of the moved units have it now. The rule covers every unit, so changing it needs its own measurement
- Paragraph packing lost on Wikipedia because its fallbacks were so expensive. That reason is gone, so when #13 is done it is worth measuring again
