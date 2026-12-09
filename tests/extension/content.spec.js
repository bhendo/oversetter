// extension/content.js in WebKit: which text it collects, how it batches it, how it
// writes translations back, the toolbar toggle, and pages that change. The fake
// translator upper-cases each run (see fixtures.js).

import { test, expect, upperCase } from "./fixtures.js";

/** Every unit sent for translation, across batches. */
const sent = (oversetter) => oversetter.batches.flat();

/** `n` paragraphs of 50 characters each, numbered after `label`. */
const paragraphs = (label, n) =>
    Array.from({ length: n }, (_, i) => `<p>${`${label} ${i} `.padEnd(50, "x")}</p>`).join("");

test.describe("collecting units", () => {
    test("a block with inline links and formatting is one unit, a run per text node", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<p>Les <a href="#">mer</a> om <b>saken</b>.</p>`);
        await oversetter.click();
        await oversetter.settled();

        expect(sent(oversetter)).toEqual([["Les ", "mer", " om ", "saken", "."]]);
        expect(await page.locator("p").innerHTML()).toBe(
            'LES <a href="#">MER</a> OM <b>SAKEN</b>.'
        );
    });

    test("blocks, nested blocks and line breaks end a unit", async ({ oversetter }) => {
        await oversetter.open(`
            <div>Første<div>Andre</div>Tredje<br>Fjerde</div>
            <ul><li>En</li><li>To</li></ul>
        `);
        await oversetter.click();
        await oversetter.settled();

        expect(sent(oversetter)).toEqual([
            ["Første"],
            ["Andre"],
            ["Tredje"],
            ["Fjerde"],
            ["En"],
            ["To"],
        ]);
    });

    test("skips code, form fields, SVG, editable text and text marked not to translate", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`
            <p>Synlig tekst</p>
            <script>// Skript</script>
            <style>/* Stil */</style>
            <pre>Forhåndsformatert</pre>
            <p><code>kode</code></p>
            <textarea>Tekstfelt</textarea>
            <select><option>Valg</option></select>
            <p translate="no">Ikke oversett</p>
            <p class="notranslate">Heller ikke</p>
            <div contenteditable>Redigerbar</div>
            <svg><text>Grafikk</text></svg>
        `);
        const before = await page.locator("body").innerHTML();
        await oversetter.click();
        await oversetter.settled();

        expect(sent(oversetter)).toEqual([["Synlig tekst"]]);
        expect(await page.locator("body").innerHTML()).toBe(
            before.replace("Synlig tekst", "SYNLIG TEKST")
        );
    });

    test("inline code splits a sentence, and each half keeps its spacing", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<p>Kjør <code>make check</code> først</p>`);
        await oversetter.click();
        await oversetter.settled();

        expect(sent(oversetter)).toEqual([["Kjør"], ["først"]]);
        expect(await page.locator("p").innerHTML()).toBe("KJØR <code>make check</code> FØRST");
    });

    test("collapses whitespace and leaves out text without letters", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`
            <p>
                Mange   mellomrom
                og linjeskift
            </p>
            <p>2026</p>
            <p> – </p>
        `);
        await oversetter.click();
        await oversetter.settled();

        expect(sent(oversetter)).toEqual([["Mange mellomrom og linjeskift"]]);
        await expect(page.locator("p").first()).toHaveText("MANGE MELLOMROM OG LINJESKIFT");
    });

    test("sends repeated text once and translates every copy", async ({ page, oversetter }) => {
        await oversetter.open(`
            <nav><a href="#">Forsiden</a></nav>
            <footer><a href="#">Forsiden</a></footer>
        `);
        await oversetter.click();
        await oversetter.settled();

        expect(sent(oversetter)).toEqual([["Forsiden"]]);
        await expect(page.locator("a")).toHaveText(["FORSIDEN", "FORSIDEN"]);
    });
});

test.describe("batching", () => {
    test("the first batch is small, so the screen turns English quickly", async ({
        oversetter,
    }) => {
        await oversetter.open(paragraphs("Avsnitt", 20));
        await oversetter.click();
        await oversetter.settled();

        const [first, second] = oversetter.batches;
        expect(first.length).toBeLessThan(second.length);
        expect(oversetter.badges[0]).toBe("20");
    });

    test("text on screen goes first, then below it, then above it, then hidden text", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`
            <p>Øverst</p>
            <div style="height: 3000px"></div>
            <p id="midt">Midten</p>
            <div style="height: 3000px"></div>
            <p>Nederst</p>
            <p style="display: none">Skjult</p>
            <span style="position: absolute; width: 1px; height: 1px; overflow: hidden">
                Publisert klokken
            </span>
        `);
        await page.locator("#midt").scrollIntoViewIfNeeded();
        await oversetter.click();
        await oversetter.settled();

        expect(oversetter.batches).toEqual([
            [["Midten"], ["Nederst"], ["Øverst"], ["Skjult"], ["Publisert klokken"]],
        ]);
    });

    test("each batch starts from where the reader has scrolled to", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`
            ${paragraphs("Topp", 10)}
            <div style="height: 3000px"></div>
            ${paragraphs("Bunn", 10)}
        `);
        await oversetter.clickAndHold();
        await page.evaluate(() => window.scrollTo(0, document.body.scrollHeight));
        oversetter.release();
        await oversetter.settled();

        expect(oversetter.batches[0][0][0]).toMatch(/^Topp 0/);
        expect(oversetter.batches[1][0][0]).toMatch(/^Bunn 0/);
    });

    test("one batch at a time: text added meanwhile waits for the batch in flight", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<p>Første avsnitt</p>`);
        await oversetter.clickAndHold();
        await page.evaluate(() => document.body.insertAdjacentHTML("beforeend", "<p>Nytt</p>"));
        await oversetter.idle();
        expect(oversetter.batches.length).toBe(1);

        oversetter.release();
        await expect(page.locator("p")).toHaveText(["FØRSTE AVSNITT", "NYTT"]);
        expect(oversetter.batches).toEqual([[["Første avsnitt"]], [["Nytt"]]]);
    });
});

test.describe("writing translations back", () => {
    test("each node keeps its edge whitespace when the model drops it", async ({
        page,
        oversetter,
    }) => {
        oversetter.translateWith((runs) => runs.map((run) => run.trim().toUpperCase()));
        await oversetter.open(`<p>Les <a href="#">mer</a> om saken.</p>`);
        await oversetter.click();
        await oversetter.settled();

        expect(await page.locator("p").innerHTML()).toBe('LES <a href="#">MER</a> OM SAKEN.');
    });

    test("a run missing from the answer keeps its Norwegian", async ({ page, oversetter }) => {
        oversetter.translateWith((runs) => upperCase(runs.slice(0, -1)));
        await oversetter.open(`<p>Les <a href="#">mer</a></p>`);
        await oversetter.click();
        await oversetter.settled();

        expect(await page.locator("p").innerHTML()).toBe('LES <a href="#">mer</a>');
    });
});

test.describe("toolbar button", () => {
    test("a second click shows the original, a third the translation from cache", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<p>Les <a href="#">mer</a> om saken.</p><p>Personvern</p>`);
        const norwegian = await page.locator("body").innerHTML();
        await oversetter.click();
        await oversetter.settled();
        const english = await page.locator("body").innerHTML();

        await oversetter.click();
        expect(await page.locator("body").innerHTML()).toBe(norwegian);
        await oversetter.waitForBadge("");

        await oversetter.click();
        await oversetter.settled();
        expect(await page.locator("body").innerHTML()).toBe(english);
        expect(oversetter.batches.length).toBe(1);
    });

    test("showing the original while a batch is in flight keeps the page Norwegian", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<p>Personvern</p>`);
        await oversetter.clickAndHold();
        await oversetter.click();
        await oversetter.waitForBadge("");
        const badges = oversetter.badges.length;
        oversetter.release();
        // The content script sets the badge again once it has the answer.
        await expect.poll(() => oversetter.badges.length).toBeGreaterThan(badges);
        await expect(page.locator("p")).toHaveText("Personvern");

        // The answer was kept: the next click needs no new batch.
        await oversetter.click();
        await expect(page.locator("p")).toHaveText("PERSONVERN");
        expect(oversetter.batches.length).toBe(1);
    });

    test("an error shows a message, and the next click retries", async ({ page, oversetter }) => {
        const message = "Norwegian is not downloaded yet. Open the Oversetter app and download it.";
        const toast = page.locator("#__oversetter-toast");
        oversetter.failWith(message);
        await oversetter.open(`<p>Personvern</p>`);
        await oversetter.click();

        await expect(toast).toHaveText(`Oversetter: ${message}`);
        await oversetter.waitForBadge("!");
        await expect(page.locator("p")).toHaveText("Personvern");

        oversetter.translateWith(upperCase);
        await oversetter.click();
        await expect(toast).toHaveCount(0);
        await oversetter.settled();
        await expect(page.locator("p")).toHaveText("PERSONVERN");
        // The toast's own text is never sent for translation.
        expect(oversetter.batches).toEqual([[["Personvern"]], [["Personvern"]]]);
    });
});

test.describe("pages that change", () => {
    test("translates text the page adds later", async ({ page, oversetter }) => {
        await oversetter.open(`<main><p>Første avsnitt</p></main>`);
        await oversetter.click();
        await oversetter.settled();

        await page.evaluate(() => {
            const p = document.createElement("p");
            p.innerHTML = "Lastet <em>senere</em>";
            document.querySelector("main").append(p);
        });
        await expect(page.locator("p").last()).toHaveText("LASTET SENERE");
        expect(oversetter.batches.at(-1)).toEqual([["Lastet ", "senere"]]);
    });

    test("translates a block again when the page rewrites part of it", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<p>Les <a href="#">mer</a></p>`);
        await oversetter.click();
        await oversetter.settled();

        await page.locator("a").evaluate((a) => (a.firstChild.nodeValue = "mindre"));
        await expect(page.locator("p")).toHaveText("LES MINDRE");
        // The rest of the block went back to Norwegian, so it is sent whole.
        expect(oversetter.batches.at(-1)).toEqual([["Les ", "mindre"]]);
    });

    test("its own writes are not taken for new text", async ({ oversetter }) => {
        await oversetter.open(`<p>Les <a href="#">mer</a> om saken.</p>`);
        await oversetter.click();
        await oversetter.settled();
        await oversetter.idle();

        expect(oversetter.batches.length).toBe(1);
    });

    test("text added while the original shows is translated on the next click", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<main><p>Første avsnitt</p></main>`);
        await oversetter.click();
        await oversetter.settled();
        await oversetter.click();

        await page.evaluate(() =>
            document.querySelector("main").insertAdjacentHTML("beforeend", "<p>Nytt</p>")
        );
        await oversetter.idle();
        expect(oversetter.batches.length).toBe(1);
        await expect(page.locator("p")).toHaveText(["Første avsnitt", "Nytt"]);

        await oversetter.click();
        await expect(page.locator("p")).toHaveText(["FØRSTE AVSNITT", "NYTT"]);
        expect(oversetter.batches).toEqual([[["Første avsnitt"]], [["Nytt"]]]);
    });
});
