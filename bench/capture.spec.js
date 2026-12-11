// Captures what content.js sends on real pages, for the batching bench (#6). Each
// page loads once per content batching, with content.js's batch sizes swapped in,
// in the harness the extension tests use (tests/extension/fixtures.js), and the
// batches content.js sends go to bench/corpus/<page>.<batching>.json. The corpus
// stays out of git: the text is the sites', and the repo is public.
//
// `make bench-capture` runs this; `make bench` then translates the corpus.

import { mkdir, readFile, writeFile } from "node:fs/promises";
import { extensionFile, test } from "../tests/extension/fixtures.js";

const PAGES = {
    "nrk-front": "https://www.nrk.no/",
    "nrk-article":
        "https://www.nrk.no/trondelag/hydrogenfergene-mellom-bodo-og-lofoten-forsinket-til-2027-1.18036407",
    wikipedia: "https://no.wikipedia.org/wiki/Brunost",
    government: "https://www.skatteetaten.no/person/skatt/skattemelding/",
};

// content.js's batch sizes for each batching; null keeps the ones it ships with.
const BATCHING = {
    shipped: null,
    bigger: { FIRST_BATCH_CHARS: 300, BATCH_CHARS: 1600, BATCH_UNITS: 60 },
    page: { FIRST_BATCH_CHARS: Infinity, BATCH_CHARS: Infinity, BATCH_UNITS: Infinity },
};

// Time for the page's own scripts to render after the load event.
const RENDER_MS = 2000;

const CORPUS = new URL("corpus/", import.meta.url);

/** content.js with its batch-size constants set to `sizes`. */
function withSizes(source, sizes) {
    for (const [name, value] of Object.entries(sizes)) {
        const declaration = new RegExp(`const ${name} = [^;]+;`);
        if (!declaration.test(source)) throw new Error(`content.js no longer declares ${name}`);
        source = source.replace(declaration, `const ${name} = ${value};`);
    }
    return source;
}

for (const [page, url] of Object.entries(PAGES)) {
    for (const [batching, sizes] of Object.entries(BATCHING)) {
        test(`${page} ${batching}`, async ({ oversetter, page: tab }) => {
            if (sizes) {
                const source = await readFile(extensionFile("content.js"), "utf8");
                oversetter.scripts.set("content.js", withSizes(source, sizes));
            }
            await oversetter.goto(url);
            await tab.waitForTimeout(RENDER_MS);
            await oversetter.click();
            await oversetter.settled();

            await mkdir(CORPUS, { recursive: true });
            const capture = {
                page,
                url,
                batching,
                captured: new Date().toISOString(),
                batches: oversetter.batches,
            };
            await writeFile(new URL(`${page}.${batching}.json`, CORPUS), JSON.stringify(capture));
        });
    }
}
