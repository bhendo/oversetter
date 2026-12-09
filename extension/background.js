// Relays translation batches from the content script to the native handler
// (SafariWebExtensionHandler.swift), which runs Apple's Translation framework.

// Safari ignores the application id and always talks to the containing app's
// extension handler, but the argument is required.
const APP_ID = "com.bhendo.Oversetter";

// Clicking the toolbar button injects the content script into the active tab.
// activeTab grants access to that one page only; no site-wide host permission.
// A second click toggles between English and the original.
browser.action.onClicked.addListener(async (tab) => {
    try {
        await browser.scripting.executeScript({
            target: { tabId: tab.id },
            files: ["content.js"],
        });
    } catch (e) {
        console.error("Oversetter: cannot run on this page:", e);
        await setBadge(tab.id, "!");
    }
});

browser.runtime.onMessage.addListener((msg, sender) => {
    switch (msg?.type) {
        case "translate":
            return translate(msg.units);
        case "badge":
            if (sender.tab) setBadge(sender.tab.id, msg.text);
            return;
    }
});

// Translations are cached in storage.session: memory only, cleared when Safari
// quits, shared by all tabs. Menus and footers repeat on every page of a site,
// so the second page of a site starts mostly translated.
async function translate(units) {
    const keys = units.map((runs) => "t:" + runs.join("␞"));
    let stored = {};
    try {
        stored = await browser.storage.session.get(keys);
    } catch {
        // storage.session unavailable: translate everything.
    }

    const misses = units.map((_, i) => i).filter((i) => !(keys[i] in stored));
    const fresh = {};
    if (misses.length > 0) {
        let res;
        try {
            res = await browser.runtime.sendNativeMessage(APP_ID, {
                type: "translate",
                units: misses.map((i) => units[i]),
            });
        } catch (e) {
            return { error: `Native messaging failed: ${e?.message ?? e}` };
        }
        if (!res || res.error || !Array.isArray(res.translations)) {
            return { error: res?.error ?? "No response from the Oversetter app extension." };
        }
        misses.forEach((i, j) => (fresh[keys[i]] = res.translations[j]));
        remember(fresh);
    }
    return { translations: keys.map((k) => stored[k] ?? fresh[k]) };
}

async function remember(entries) {
    try {
        await browser.storage.session.set(entries);
    } catch {
        // Probably over quota: start over rather than track sizes.
        try {
            await browser.storage.session.clear();
            await browser.storage.session.set(entries);
        } catch {
            // Caching is an optimisation; ignore.
        }
    }
}

async function setBadge(tabId, text) {
    await browser.action.setBadgeBackgroundColor({ tabId, color: "#BA0C2F" });
    await browser.action.setBadgeText({ tabId, text });
}
