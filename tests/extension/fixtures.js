// Runs the extension in WebKit the way Safari does. background.js runs in a page of
// its own, standing in for Safari's background page, and each test page is a tab.
// The `oversetter` fixture plays Safari and the native handler between them:
//
// - Clicking the toolbar button fires action.onClicked. background.js then calls
//   scripting.executeScript, which adds extension/content.js to the tab as a
//   classic script: into a page that has already loaded, and again into the same
//   world on every later click.
// - content.js's runtime.sendMessage goes to background.js's onMessage listener,
//   with the tab as sender, and its answer comes back. The fixture records each
//   translate message and its answer on the way.
// - background.js's runtime.sendNativeMessage goes to a fake handler, which
//   records what it is sent and translates each run on its own, as Translator
//   does after mapping runs back (one string per run).
// - storage.session and the badges live here, where tests can see them.
//
// Messages cross between pages as JSON-like values, so what each script receives
// is a copy, as in Safari.

import { fileURLToPath } from "node:url";
import { test as base, expect } from "@playwright/test";

const EXTENSION = new URL("../../extension/", import.meta.url);
export const extensionFile = (name) => fileURLToPath(new URL(name, EXTENSION));

// content.js waits 150 ms after a page change before it sends anything.
const QUIET_MS = 500;

// Stands in for the model: visibly "translated", one string per run, and
// whitespace kept, so tests can predict the page's text.
export const upperCase = (runs) => runs.map((run) => run.toUpperCase());

// Runs in the background page before background.js: the extension APIs it uses.
// Calls that leave the background page go to the fixture through __oversetterCall;
// __oversetterSafari is how the fixture fires the events background.js listens to.
function installBackgroundAPIs() {
    const call = (name, ...args) => window.__oversetterCall(name, ...args);
    const event = () => {
        const listeners = [];
        return { listeners, addListener: (fn) => listeners.push(fn) };
    };
    const onClicked = event();
    const onMessage = event();

    window.browser = {
        action: {
            onClicked,
            setBadgeText: (details) => call("action.setBadgeText", details),
            setBadgeBackgroundColor: (details) => call("action.setBadgeBackgroundColor", details),
        },
        runtime: {
            onMessage,
            sendNativeMessage: (application, message) =>
                call("runtime.sendNativeMessage", application, message),
        },
        scripting: {
            executeScript: (injection) => call("scripting.executeScript", injection),
        },
        storage: {
            session: {
                get: (keys) => call("storage.session.get", keys),
                set: (items) => call("storage.session.set", items),
                clear: () => call("storage.session.clear"),
            },
        },
    };

    window.__oversetterSafari = {
        // Resolves once every listener has finished, so a click has injected content.js.
        click: (tab) => Promise.all(onClicked.listeners.map((fn) => fn(tab))),
        // A listener answers by returning a promise; one that returns anything else doesn't.
        message(msg, sender) {
            for (const fn of onMessage.listeners) {
                const answer = fn(msg, sender);
                if (typeof answer?.then === "function") return answer;
            }
        },
    };
}

/** browser.storage.session: in memory and shared by every tab. */
class SessionStorage {
    /** Entries past which set() throws. Safari counts bytes; background.js only sees the throw. */
    quota = Infinity;
    /** Makes every call throw, as when storage.session is unavailable. */
    unavailable = false;

    #items = new Map();

    get(keys) {
        this.#check();
        const found = keys.filter((key) => this.#items.has(key));
        return Object.fromEntries(found.map((key) => [key, this.#items.get(key)]));
    }

    set(items) {
        this.#check();
        const added = Object.keys(items).filter((key) => !this.#items.has(key));
        if (this.#items.size + added.length > this.quota) {
            throw new Error("storage.session is over its quota");
        }
        for (const [key, value] of Object.entries(items)) this.#items.set(key, value);
    }

    clear() {
        this.#check();
        this.#items.clear();
    }

    #check() {
        if (this.unavailable) throw new Error("storage.session is unavailable");
    }
}

class Tab {
    /** Every badge text background.js set on this tab. */
    badges = [];

    #background;

    constructor(id, page, background, { restricted = false } = {}) {
        this.id = id;
        this.page = page;
        /** Whether injection fails here, as on Safari's own pages. */
        this.restricted = restricted;
        this.#background = background;
    }

    /** Loads `html` as the page, with content.js's messaging API stubbed. */
    async open(html) {
        await this.page.setContent(html);
        await this.#stubMessaging();
    }

    /** Loads the page at `url` instead: the batching bench captures real pages. */
    async goto(url) {
        await this.page.goto(url);
        await this.#stubMessaging();
    }

    /** Clicks the toolbar button on this tab, and waits for background.js to inject content.js. */
    async click() {
        await this.#background.evaluate((tab) => window.__oversetterSafari.click(tab), {
            id: this.id,
        });
    }

    /** Waits until the badge reads `text`: "EN" when done, "" for the original, "!" on error. */
    async waitForBadge(text) {
        await expect.poll(() => this.badges.at(-1)).toBe(text);
    }

    /** Waits until the content script reports every unit translated. */
    async settled() {
        await this.waitForBadge("EN");
    }

    async #stubMessaging() {
        await this.page.evaluate(() => {
            window.browser = {
                runtime: { sendMessage: (msg) => window.__oversetterSendMessage(msg) },
            };
        });
    }
}

class Oversetter {
    /** The units of each translate message content.js sent, in order. */
    batches = [];
    /** background.js's answer to each of those messages. */
    answers = [];
    /** The units of each batch background.js passed on to the native handler: its cache misses. */
    nativeBatches = [];
    /** Where background.js caches translations; tests can set its quota or make it unavailable. */
    storage = new SessionStorage();
    /** Source to inject in place of an extension file, by file name: the bench varies content.js's batch sizes. */
    scripts = new Map();

    #context;
    #background;
    #errors = [];
    #tabs = new Map();
    #first;
    #reply;
    #held = null;

    #api = {
        "action.setBadgeText": ({ tabId, text }) => {
            this.#tab(tabId).badges.push(text);
        },
        "action.setBadgeBackgroundColor": ({ tabId }) => {
            this.#tab(tabId);
        },
        "runtime.sendNativeMessage": (application, message) => this.#native(message),
        "scripting.executeScript": (injection) => this.#inject(injection),
        "storage.session.get": (keys) => this.storage.get(keys),
        "storage.session.set": (items) => this.storage.set(items),
        "storage.session.clear": () => this.storage.clear(),
    };

    constructor(context) {
        this.#context = context;
        this.translateWith(upperCase);
    }

    /** Loads background.js in a page of its own, and makes `page` the first tab. */
    async start(page) {
        const background = await this.#context.newPage();
        background.on("pageerror", (error) => this.#errors.push(error.message));
        await background.exposeFunction("__oversetterCall", (name, ...args) =>
            this.#api[name](...args)
        );
        await background.evaluate(installBackgroundAPIs);
        await background.addScriptTag({ path: extensionFile("background.js") });
        this.#background = background;
        this.#first = await this.#addTab(page);
    }

    /** Fails the test if background.js threw, or left a rejected promise unhandled. */
    stop() {
        expect(this.#errors, "errors in background.js").toEqual([]);
    }

    /**
     * Opens another tab showing `html`. With `{ restricted: true }` injection fails
     * there, as on Safari's own pages.
     */
    async newTab(html, options) {
        const tab = await this.#addTab(await this.#context.newPage(), options);
        await tab.open(html);
        return tab;
    }

    // The first tab's methods, for tests that need only one.

    get badges() {
        return this.#first.badges;
    }

    open(html) {
        return this.#first.open(html);
    }

    goto(url) {
        return this.#first.goto(url);
    }

    click() {
        return this.#first.click();
    }

    waitForBadge(text) {
        return this.#first.waitForBadge(text);
    }

    settled() {
        return this.#first.settled();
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

    /** Waits long enough for content.js to act on a page change, for checks that it didn't. */
    async idle() {
        await this.#first.page.waitForTimeout(QUIET_MS);
    }

    /** Answers later batches with `translate(runs)` for each unit. */
    translateWith(translate) {
        this.replyWith((units) => ({ translations: units.map(translate) }));
    }

    /** Answers later batches with an error, as the handler does when setup is missing. */
    failWith(message) {
        this.replyWith(() => ({ error: message }));
    }

    /**
     * Answers later batches with whatever `reply(units)` returns. If it throws,
     * sendNativeMessage fails, as when the handler can't be reached.
     */
    replyWith(reply) {
        this.#reply = reply;
    }

    async #addTab(page, options) {
        const tab = new Tab(this.#tabs.size + 1, page, this.#background, options);
        await page.exposeFunction("__oversetterSendMessage", (msg) => this.#message(tab, msg));
        this.#tabs.set(tab.id, tab);
        return tab;
    }

    #tab(id) {
        const tab = this.#tabs.get(id);
        if (!tab) throw new Error(`No tab with id ${id}`);
        return tab;
    }

    async #message(tab, msg) {
        const deliver = () =>
            this.#background.evaluate(
                ([msg, sender]) => window.__oversetterSafari.message(msg, sender),
                [msg, { tab: { id: tab.id } }]
            );
        if (msg?.type !== "translate") return deliver();

        this.batches.push(msg.units);
        await this.#held?.promise;
        const answer = await deliver();
        this.answers.push(answer);
        return answer;
    }

    async #inject({ target, files }) {
        const tab = this.#tab(target.tabId);
        if (tab.restricted) throw new Error("Cannot inject scripts into this page");
        for (const file of files) {
            const content = this.scripts.get(file);
            await tab.page.addScriptTag(content ? { content } : { path: extensionFile(file) });
        }
    }

    // The native handler's contract: { type: "translate", units } in,
    // { translations } or { error } out (SafariWebExtensionHandler.swift). Like
    // the handler, the fake refuses any other message.
    #native(message) {
        if (message?.type !== "translate") {
            return { error: `Unknown message type: ${message?.type ?? "none"}` };
        }
        this.nativeBatches.push(message.units);
        return this.#reply(message.units);
    }
}

export const test = base.extend({
    oversetter: async ({ context, page }, use) => {
        const oversetter = new Oversetter(context);
        await oversetter.start(page);
        await use(oversetter);
        oversetter.stop();
    },
});

export { expect };
