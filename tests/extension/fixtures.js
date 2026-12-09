// Runs extension/content.js in WebKit the way Safari does. The toolbar button makes
// background.js inject the file into a page that has already loaded, and every
// later click injects it again into the same world; click() does both by adding
// the file as a classic script. The `oversetter` fixture stands in for
// background.js and the native handler: it answers browser.runtime.sendMessage,
// records every batch and badge, and translates each run on its own, as
// Translator does after mapping runs back (one string per run).

import { fileURLToPath } from "node:url";
import { test as base, expect } from "@playwright/test";

const CONTENT_JS = fileURLToPath(new URL("../../extension/content.js", import.meta.url));

// content.js waits 150 ms after a page change before it sends anything.
const QUIET_MS = 500;

// Stands in for the model: visibly "translated", one string per run, and
// whitespace kept, so tests can predict the page's text.
export const upperCase = (runs) => runs.map((run) => run.toUpperCase());

class Oversetter {
    /** The units of each translate request, in the order they were sent. */
    batches = [];
    /** Every badge text the content script set. */
    badges = [];

    #page;
    #answer;
    #held = null;

    constructor(page) {
        this.#page = page;
        this.translateWith(upperCase);
    }

    /** Loads `html` as the page, with the extension's messaging API stubbed. */
    async open(html) {
        await this.#page.setContent(html);
        await this.#page.evaluate(() => {
            window.browser = {
                runtime: { sendMessage: (msg) => window.__oversetterSendMessage(msg) },
            };
        });
    }

    /** What clicking the toolbar button does: inject content.js. */
    async click() {
        await this.#page.addScriptTag({ path: CONTENT_JS });
    }

    /** Clicks, and keeps the batch that sends (and any after it) unanswered until release(). */
    async clickAndHold() {
        this.#held = Promise.withResolvers();
        const sent = this.batches.length;
        await this.click();
        await expect.poll(() => this.batches.length).toBe(sent + 1);
    }

    release() {
        this.#held?.resolve();
        this.#held = null;
    }

    /** Waits until the badge reads `text`: "EN" when done, "" for the original, "!" on error. */
    async waitForBadge(text) {
        await expect.poll(() => this.badges.at(-1)).toBe(text);
    }

    /** Waits until the content script reports every unit translated. */
    async settled() {
        await this.waitForBadge("EN");
    }

    /** Waits long enough for content.js to act on a page change, for checks that it didn't. */
    async idle() {
        await this.#page.waitForTimeout(QUIET_MS);
    }

    /** Answers later batches with `translate(runs)` for each unit. */
    translateWith(translate) {
        this.#answer = (units) => ({ translations: units.map(translate) });
    }

    /** Answers later batches with an error, as the handler does when setup is missing. */
    failWith(message) {
        this.#answer = () => ({ error: message });
    }

    async handle(msg) {
        switch (msg?.type) {
            case "badge":
                this.badges.push(msg.text);
                return;
            case "translate":
                this.batches.push(msg.units);
                await this.#held?.promise;
                return this.#answer(msg.units);
        }
    }
}

export const test = base.extend({
    oversetter: async ({ page }, use) => {
        const oversetter = new Oversetter(page);
        await page.exposeFunction("__oversetterSendMessage", (msg) => oversetter.handle(msg));
        await use(oversetter);
    },
});

export { expect };
