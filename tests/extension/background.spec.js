// extension/background.js in WebKit, between content.js and a fake native handler:
// the translation cache in storage.session, which tabs share, what it answers when
// native messaging fails, and which tab gets a badge. The handler upper-cases each
// run (see fixtures.js).

import { test, expect } from "./fixtures.js";

const lowerCase = (runs) => runs.map((run) => run.toLowerCase());

const NO_RESPONSE = "No response from the Oversetter app extension.";

test.describe("translation cache", () => {
    test("a unit translated in one tab is not sent again from another", async ({ oversetter }) => {
        const html = `<nav><a href="#">Forsiden</a></nav><p>Personvern</p>`;
        await oversetter.open(html);
        await oversetter.click();
        await oversetter.settled();

        const other = await oversetter.newTab(html);
        await other.click();
        await other.settled();

        expect(oversetter.batches.length).toBe(2);
        expect(oversetter.nativeBatches).toEqual([[["Forsiden"], ["Personvern"]]]);
        await expect(other.page.locator("a, p")).toHaveText(["FORSIDEN", "PERSONVERN"]);
    });

    test("only the misses are sent, and the answer keeps the order asked", async ({
        oversetter,
    }) => {
        await oversetter.open(`<p>Forsiden</p>`);
        await oversetter.click();
        await oversetter.settled();

        // A different fake model, so cached and fresh answers tell apart.
        oversetter.translateWith(lowerCase);
        const other = await oversetter.newTab(`<p>Nyheter</p><p>Forsiden</p><p>Sport</p>`);
        await other.click();
        await other.settled();

        expect(oversetter.batches.at(-1)).toEqual([["Nyheter"], ["Forsiden"], ["Sport"]]);
        expect(oversetter.nativeBatches.at(-1)).toEqual([["Nyheter"], ["Sport"]]);
        expect(oversetter.answers.at(-1)).toEqual({
            translations: [["nyheter"], ["FORSIDEN"], ["sport"]],
        });
        await expect(other.page.locator("p")).toHaveText(["nyheter", "FORSIDEN", "sport"]);
    });

    test("when storage is full, it is cleared and the new translation stored", async ({
        oversetter,
    }) => {
        oversetter.storage.quota = 1;
        await oversetter.open(`<p>Forsiden</p>`);
        await oversetter.click();
        await oversetter.settled();
        const second = await oversetter.newTab(`<p>Nyheter</p>`);
        await second.click();
        await second.settled();

        // Storing Nyheter failed, so Forsiden was dropped to make room.
        const third = await oversetter.newTab(`<p>Forsiden</p><p>Nyheter</p>`);
        await third.click();
        await third.settled();

        expect(oversetter.nativeBatches).toEqual([[["Forsiden"]], [["Nyheter"]], [["Forsiden"]]]);
        await expect(third.page.locator("p")).toHaveText(["FORSIDEN", "NYHETER"]);
    });

    test("without storage.session, every unit is sent", async ({ oversetter }) => {
        oversetter.storage.unavailable = true;
        await oversetter.open(`<p>Forsiden</p>`);
        await oversetter.click();
        await oversetter.settled();
        const other = await oversetter.newTab(`<p>Forsiden</p>`);
        await other.click();
        await other.settled();

        expect(oversetter.nativeBatches).toEqual([[["Forsiden"]], [["Forsiden"]]]);
        await expect(other.page.locator("p")).toHaveText("FORSIDEN");
    });
});

// The handler's own { error } reaching the page as it is: "an error shows a
// message, and the next click retries" in content.spec.js.
test.describe("native messaging", () => {
    test("a failure to reach the handler becomes an error", async ({ oversetter }) => {
        oversetter.replyWith(() => {
            throw new Error("Connection invalidated");
        });
        await oversetter.open(`<p>Personvern</p>`);
        await oversetter.click();
        await oversetter.waitForBadge("!");

        expect(oversetter.answers).toEqual([
            { error: "Native messaging failed: Connection invalidated" },
        ]);
    });

    // content.js shows the same message when background.js answers nothing at
    // all, so these check background.js's answer rather than the page.
    for (const [what, reply] of [
        ["no reply", undefined],
        ["a reply without translations", {}],
    ]) {
        test(`${what} from the handler becomes an error`, async ({ oversetter }) => {
            oversetter.replyWith(() => reply);
            await oversetter.open(`<p>Personvern</p>`);
            await oversetter.click();
            await oversetter.waitForBadge("!");

            expect(oversetter.answers).toEqual([{ error: NO_RESPONSE }]);
        });
    }
});

test.describe("badges", () => {
    test("each goes to the tab whose content script set it", async ({ oversetter }) => {
        await oversetter.open(`<p>Personvern</p>`);
        await oversetter.click();
        await oversetter.settled();
        const other = await oversetter.newTab(`<p>Forsiden</p>`);
        await other.click();
        await other.settled();

        // Showing the original clears the first tab's badge, not the other's.
        await oversetter.click();
        await oversetter.waitForBadge("");
        expect(other.badges).not.toContain("");
    });

    test("a page Safari won't inject into gets a ! badge", async ({ oversetter }) => {
        const tab = await oversetter.newTab(`<p>Personvern</p>`, { restricted: true });
        await tab.click();
        await tab.waitForBadge("!");

        expect(oversetter.batches).toEqual([]);
        expect(oversetter.badges).toEqual([]);
    });
});
