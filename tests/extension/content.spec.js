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

    test("skips code, text in form fields, SVG, editable text and text marked not to translate", async ({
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

test.describe("placeholders", () => {
    const placeholders = (page) =>
        page.locator("[placeholder]").evaluateAll((els) => els.map((el) => el.placeholder));

    test("a field's placeholder is translated, its text is neither sent nor changed", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`
            <form>
                <label>Søk</label>
                <input type="search" placeholder="Søk i Wikipedia">
                <input placeholder="Fornavn" value="Skrevet verdi">
                <textarea placeholder="Din melding">Skrevet melding</textarea>
                <input placeholder="0000">
                <input placeholder="">
            </form>
        `);
        await oversetter.click();
        await oversetter.settled();

        // In document order, so a label and its field's placeholder go side by side.
        expect(sent(oversetter)).toEqual([
            ["Søk"],
            ["Søk i Wikipedia"],
            ["Fornavn"],
            ["Din melding"],
        ]);
        expect(await placeholders(page)).toEqual([
            "SØK I WIKIPEDIA",
            "FORNAVN",
            "DIN MELDING",
            "0000",
            "",
        ]);
        await expect(page.locator("input").nth(1)).toHaveValue("Skrevet verdi");
        await expect(page.locator("textarea")).toHaveValue("Skrevet melding");
    });

    test("fields marked not to translate, or in text that is, keep theirs", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`
            <p>Synlig tekst</p>
            <input placeholder="Ikke oversett" translate="no">
            <input placeholder="Heller ikke" class="notranslate">
            <div translate="no"><input placeholder="Inni"></div>
            <div contenteditable><input placeholder="Redigerbar"></div>
        `);
        await oversetter.click();
        await oversetter.settled();
        await page.evaluate(() => {
            const field = document.createElement("input");
            field.placeholder = "Lagt til";
            document.querySelector("div[translate]").append(field);
        });
        await oversetter.idle();

        expect(sent(oversetter)).toEqual([["Synlig tekst"]]);
        expect(await placeholders(page)).toEqual([
            "Ikke oversett",
            "Heller ikke",
            "Inni",
            "Lagt til",
            "Redigerbar",
        ]);
    });

    test("a field on screen goes before text below it", async ({ oversetter }) => {
        await oversetter.open(`
            <div style="height: 3000px"><input placeholder="Øverst"></div>
            <p>Midten</p>
            <div style="height: 3000px"></div>
            <input placeholder="Nederst">
        `);
        await oversetter.click();
        await oversetter.settled();

        expect(oversetter.batches).toEqual([[["Øverst"], ["Midten"], ["Nederst"]]]);
    });

    test("a second click shows the original, a third the translation", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<input placeholder="Søk">`);
        await oversetter.click();
        await oversetter.settled();
        expect(await placeholders(page)).toEqual(["SØK"]);

        await oversetter.click();
        await oversetter.waitForBadge("");
        expect(await placeholders(page)).toEqual(["Søk"]);

        await oversetter.click();
        await oversetter.settled();
        await oversetter.idle();
        expect(await placeholders(page)).toEqual(["SØK"]);
        expect(oversetter.batches).toEqual([[["Søk"]]]);
    });

    test("translates fields the page adds, alone or inside other elements", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<form><input placeholder="Søk"></form>`);
        await oversetter.click();
        await oversetter.settled();

        await page.evaluate(() => {
            const field = document.createElement("input");
            field.placeholder = "Søk";
            document.querySelector("input").replaceWith(field);
            document
                .querySelector("form")
                .insertAdjacentHTML("beforeend", `<div><input placeholder="Fornavn"></div>`);
        });
        await expect.poll(() => placeholders(page)).toEqual(["SØK", "FORNAVN"]);
        expect(oversetter.batches).toEqual([[["Søk"]], [["Fornavn"]]]);
    });

    // Wikipedia replaces its search field when it is clicked, and gives the new one
    // the old one's placeholder: our English.
    test("a field that copies a translated placeholder has the same original", async ({
        page,
        oversetter,
    }) => {
        const replaceField = (placeholder) =>
            page.locator("input").evaluate((old, placeholder) => {
                const field = document.createElement("input");
                field.placeholder = placeholder ?? old.placeholder;
                old.replaceWith(field);
            }, placeholder);
        // Translating the English again would give something else.
        oversetter.translateWith((runs) => runs.map((run) => (run === "Søk" ? "Search" : "Wrong")));
        await oversetter.open(`<input placeholder="Søk">`);
        await oversetter.click();
        await oversetter.settled();

        await replaceField();
        await oversetter.idle();
        expect(await placeholders(page)).toEqual(["Search"]);

        await oversetter.click();
        await oversetter.waitForBadge("");
        expect(await placeholders(page)).toEqual(["Søk"]);

        // The page may have kept the English and use it while the original shows.
        await replaceField("Search");
        await expect.poll(() => placeholders(page)).toEqual(["Søk"]);

        await oversetter.click();
        await oversetter.settled();
        expect(await placeholders(page)).toEqual(["Search"]);
        expect(oversetter.batches).toEqual([[["Søk"]]]);
    });

    test("translates a placeholder the page changes, removes or sets later", async ({
        page,
        oversetter,
    }) => {
        await oversetter.open(`<input placeholder="Søk"><input><p placeholder="Nei">Avsnitt</p>`);
        await oversetter.click();
        await oversetter.settled();
        const [first, second] = [page.locator("input").first(), page.locator("input").last()];

        await first.evaluate((el) => (el.placeholder = "Søk i kart"));
        await second.evaluate((el) => (el.placeholder = "Fornavn"));
        await expect(first).toHaveAttribute("placeholder", "SØK I KART");
        await expect(second).toHaveAttribute("placeholder", "FORNAVN");

        await first.evaluate((el) => el.removeAttribute("placeholder"));
        await oversetter.idle();
        await expect(first).not.toHaveAttribute("placeholder");
        await first.evaluate((el) => (el.placeholder = "Søk"));
        await expect(first).toHaveAttribute("placeholder", "SØK");

        // Only fields show a placeholder.
        await page.locator("p").evaluate((el) => el.setAttribute("placeholder", "Fortsatt nei"));
        await oversetter.idle();
        await expect(page.locator("p")).toHaveAttribute("placeholder", "Fortsatt nei");
        expect(oversetter.batches.slice(1)).toEqual([[["Søk i kart"], ["Fornavn"]]]);

        // The page's latest values are what the original now is.
        await oversetter.click();
        await oversetter.waitForBadge("");
        expect(await placeholders(page)).toEqual(["Søk", "Fornavn", undefined]);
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
    // #16: the space after "2022" would end up before the comma.
    test("the space between nodes is the translation's, not the Norwegian's", async ({
        page,
        oversetter,
    }) => {
        oversetter.translateWith(() => ["In 2022", ", Torghatten signed ", "a contract."]);
        await oversetter.open(`<p>I 2022 <a href="#">signerte Torghatten</a> en kontrakt.</p>`);
        await oversetter.click();
        await oversetter.settled();

        expect(await page.locator("p").innerHTML()).toBe(
            'In 2022<a href="#">, Torghatten signed </a>a contract.'
        );
    });

    // Units are sent without the whitespace around them, so it has to be put back.
    test("a unit keeps the whitespace around it, whatever the translation's edges", async ({
        page,
        oversetter,
    }) => {
        oversetter.translateWith((runs) => runs.map((run) => ` ${run.toUpperCase()} `));
        await oversetter.open(`<p>Kjør <code>make</code> først, (<code>test</code>) så</p>`);
        await oversetter.click();
        await oversetter.settled();

        expect(await page.locator("p").innerHTML()).toBe(
            "KJØR <code>make</code> FØRST, (<code>test</code>) SÅ"
        );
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
