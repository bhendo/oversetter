// Injected by background.js when the toolbar button is clicked. The first click
// translates the page; later clicks toggle between English and the original.
// Re-injection runs this file again in the same isolated world, so the global
// below survives between clicks.
(() => {
    if (window.__oversetter) {
        window.__oversetter.toggle();
        return;
    }

    // Elements whose text is not prose, or must not be rewritten.
    const SKIP_TAGS = new Set([
        "script",
        "style",
        "noscript",
        "template",
        "code",
        "pre",
        "kbd",
        "samp",
        "var",
        "textarea",
        "input",
        "select",
        "option",
        "canvas",
        "iframe",
        "object",
    ]);
    // Elements that show a placeholder: the page's text, unlike what is typed there.
    const FIELDS = "input[placeholder], textarea[placeholder]";
    const HTML_NS = "http://www.w3.org/1999/xhtml";
    const TOAST_ID = "__oversetter-toast";
    const HAS_LETTER = /\p{L}/u;

    // Batch sizes in characters. The first batch is small so text on screen turns
    // English within about a second; later ones are larger for fewer round trips.
    // The model costs ~0.14 s per request plus ~3 ms per character and runs one
    // request at a time, so between batches nextBatch() re-reads the viewport to
    // follow scrolling. #6 measured other sizes: none did better overall.
    const FIRST_BATCH_CHARS = 150;
    const BATCH_CHARS = 800;
    const BATCH_UNITS = 30;

    // A unit is the text nodes of one block (a paragraph, list item, link label)
    // up to a line break, in document order. It is translated as one piece so a
    // sentence keeps its context across links and bold text, and each node gets
    // back its own part of the translation. A field's placeholder is a unit of its
    // own, with the attribute's Attr node in place of a text node: both hold their
    // text in nodeValue.
    const units = new Set(); // every unit on the page
    const pending = new Set(); // units waiting for a translation
    const unitOf = new Map(); // Text or Attr node -> its unit
    const original = new Map(); // Text or Attr node -> its Norwegian value
    const applied = new Map(); // Text or Attr node -> the value we wrote into it
    const norwegianOf = new Map(); // English placeholder -> the Norwegian it came from
    const cache = new Map(); // unit key -> translated runs
    let mode = "translated"; // or "original"
    let running = false;
    let failed = false;
    let batches = 0;
    let pumpTimer = 0;

    // --- Collecting units ----------------------------------------------------

    function rejectElement(el) {
        return (
            el.namespaceURI !== HTML_NS || // SVG, MathML
            SKIP_TAGS.has(el.localName) ||
            keepsOriginal(el) ||
            el.id === TOAST_ID
        );
    }

    function keepsOriginal(el) {
        return (
            el.isContentEditable ||
            el.getAttribute("translate") === "no" ||
            el.classList.contains("notranslate")
        );
    }

    function insideRejected(node) {
        for (
            let el = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
            el;
            el = el.parentElement
        ) {
            if (rejectElement(el)) return true;
        }
        return false;
    }

    const displays = new WeakMap();
    function isInline(el) {
        let d = displays.get(el);
        if (d === undefined) displays.set(el, (d = getComputedStyle(el).display));
        return d === "inline" || d === "contents";
    }

    // The nearest ancestor that is not inline: the box the text flows in.
    function blockOf(node) {
        let el = node.parentElement;
        while (el && el !== document.body && isInline(el)) el = el.parentElement;
        return el ?? document.documentElement;
    }

    function collect(root) {
        if (root.nodeType === Node.TEXT_NODE) {
            if (!original.has(root) && !insideRejected(root)) addUnit([root], blockOf(root));
            return;
        }
        if (root.nodeType !== Node.ELEMENT_NODE) return;
        if (root.matches(FIELDS)) {
            collectPlaceholder(root);
            return;
        }
        if (insideRejected(root)) return;

        // Consecutive text nodes form one unit while they share a block and no line
        // break, nested block or skipped element (inline <code>, say) lies between.
        let boundary = 0;
        const walker = document.createTreeWalker(
            root,
            NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT,
            {
                acceptNode(n) {
                    if (n.nodeType === Node.ELEMENT_NODE && rejectElement(n)) {
                        boundary++;
                        if (n.matches(FIELDS)) {
                            flush(); // keep the units in document order
                            collectPlaceholder(n);
                        }
                        return NodeFilter.FILTER_REJECT;
                    }
                    return NodeFilter.FILTER_ACCEPT;
                },
            }
        );
        let nodes = [];
        let block = null;
        let unitBoundary = -1;
        const flush = () => {
            if (nodes.length) addUnit(nodes, block);
            nodes = [];
        };
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
            if (n.nodeType === Node.ELEMENT_NODE) {
                if (n.localName === "br" || !isInline(n)) boundary++;
                continue;
            }
            if (original.has(n)) {
                flush(); // already part of another unit
                continue;
            }
            const b = blockOf(n);
            if (b !== block || boundary !== unitBoundary) {
                flush();
                block = b;
                unitBoundary = boundary;
            }
            nodes.push(n);
        }
        flush();
    }

    function collectPlaceholder(field) {
        const attr = field.getAttributeNode("placeholder");
        if (original.has(attr) || keepsOriginal(field)) return;
        if (field.parentElement && insideRejected(field.parentElement)) return;
        addUnit([attr], field);
    }

    // The Norwegian of a node. Pages build fields from other fields, so a new one can
    // start out with a placeholder we translated: Wikipedia's search field does, when
    // it is clicked. The copy's Norwegian is the first field's.
    function sourceText(node) {
        const copied = node.nodeType === Node.ATTRIBUTE_NODE && norwegianOf.get(node.nodeValue);
        return copied || node.nodeValue;
    }

    function addUnit(nodes, block) {
        // Whitespace-only nodes at the ends carry nothing; inner ones separate words.
        let i = 0;
        let j = nodes.length;
        while (i < j && !nodes[i].nodeValue.trim()) i++;
        while (j > i && !nodes[j - 1].nodeValue.trim()) j--;
        nodes = nodes.slice(i, j);
        if (!nodes.some((t) => HAS_LETTER.test(t.nodeValue))) return;

        const runs = nodes.map((t) => sourceText(t).replace(/\s+/g, " "));
        runs[0] = runs[0].trimStart();
        runs[runs.length - 1] = runs[runs.length - 1].trimEnd();
        const unit = { nodes, runs, block, key: runs.join("␞") };
        for (const t of nodes) {
            const src = sourceText(t);
            original.set(t, src);
            unitOf.set(t, unit);
            // A copy of our English, added while the original shows.
            if (mode === "original" && t.nodeValue !== src) t.nodeValue = src;
        }
        units.add(unit);
        pending.add(unit);
    }

    function dropUnit(unit) {
        for (const t of unit.nodes) {
            original.delete(t);
            applied.delete(t);
            unitOf.delete(t);
        }
        units.delete(unit);
        pending.delete(unit);
    }

    // An Attr node is never connected itself; the element it is on can be.
    function isOnPage(node) {
        return (node.ownerElement ?? node).isConnected;
    }

    // --- Translating ---------------------------------------------------------

    function apply(unit, translated) {
        unit.nodes.forEach((t, k) => {
            if (!isOnPage(t)) return;
            const src = original.get(t);
            let value = translated[k] ?? src;
            // addUnit trimmed the unit's outer edges, so their whitespace goes back.
            // Spacing between its nodes is the translation's: "I 2022 " + "signerte X"
            // is "In 2022" + ", X signed", and the Norwegian space would split it.
            if (k === 0) value = src.match(/^\s*/)[0] + value.trimStart();
            if (k === unit.nodes.length - 1) value = value.trimEnd() + src.match(/\s*$/)[0];
            applied.set(t, value);
            if (t.nodeType === Node.ATTRIBUTE_NODE) norwegianOf.set(value, src);
            if (t.nodeValue !== value) t.nodeValue = value;
        });
    }

    // Writes every pending unit that is already translated, and forgets units the
    // page has removed.
    function applyCached() {
        if (mode !== "translated") return;
        for (const unit of pending) {
            if (!unit.nodes.some(isOnPage)) {
                dropUnit(unit);
                continue;
            }
            const hit = cache.get(unit.key);
            if (hit) {
                apply(unit, hit);
                pending.delete(unit);
            }
        }
    }

    // 0 for a block in the viewport, otherwise its distance from it in pixels.
    // Hidden blocks go last: zero-size boxes, and the 1×1 px boxes of
    // screen-reader-only text (nrk.no's "Publisert klokken" before every time).
    function distance(block, viewportHeight, rects) {
        let r = rects.get(block);
        if (!r) rects.set(block, (r = block.getBoundingClientRect()));
        if (r.width <= 1 && r.height <= 1) return Infinity;
        if (r.bottom < 0) return -r.bottom * 2; // above the fold: less likely to be read next
        if (r.top > viewportHeight) return r.top - viewportHeight;
        return 0;
    }

    function nextBatch() {
        const vh = window.innerHeight;
        const rects = new Map();
        const order = [...pending]
            .map((u) => [distance(u.block, vh, rects), u])
            .sort((a, b) => a[0] - b[0]);
        const limit = batches === 0 ? FIRST_BATCH_CHARS : BATCH_CHARS;
        const batch = [];
        const seen = new Set();
        let chars = 0;
        for (const [, unit] of order) {
            if (seen.has(unit.key)) continue;
            seen.add(unit.key);
            batch.push(unit);
            chars += unit.key.length;
            if (chars >= limit || batch.length >= BATCH_UNITS) break;
        }
        return batch;
    }

    async function pump() {
        if (running || failed || mode !== "translated") return;
        running = true;
        try {
            for (;;) {
                applyCached();
                if (mode !== "translated") break;
                const batch = nextBatch();
                badge();
                if (batch.length === 0) break;
                batches++;
                const res = await browser.runtime.sendMessage({
                    type: "translate",
                    units: batch.map((u) => u.runs),
                });
                if (!res || res.error || !Array.isArray(res.translations)) {
                    fail(res?.error ?? "No response from the Oversetter app extension.");
                    break;
                }
                batch.forEach((unit, i) => cache.set(unit.key, res.translations[i] ?? []));
            }
        } catch (e) {
            fail(String(e?.message ?? e));
        } finally {
            running = false;
            badge();
        }
    }

    function schedulePump() {
        clearTimeout(pumpTimer);
        pumpTimer = setTimeout(pump, 150);
    }

    // --- Toggle, progress, errors --------------------------------------------

    function toggle() {
        if (failed) {
            // Clicking after an error retries rather than toggling.
            failed = false;
            hideToast();
            pump();
            return;
        }
        if (mode === "translated") {
            mode = "original";
            for (const [t, value] of original)
                if (isOnPage(t) && t.nodeValue !== value) t.nodeValue = value;
            applied.clear();
            badge();
        } else {
            mode = "translated";
            for (const unit of units) pending.add(unit);
            pump();
        }
    }

    function badge() {
        let text = "";
        if (failed) text = "!";
        else if (mode === "translated" && pending.size > 0)
            text = pending.size > 999 ? "999+" : String(pending.size);
        else if (mode === "translated") text = "EN";
        browser.runtime.sendMessage({ type: "badge", text }).catch(() => {});
    }

    function fail(message) {
        failed = true;
        console.error("Oversetter:", message);
        showToast(`Oversetter: ${message}`);
        badge();
    }

    function showToast(message) {
        hideToast();
        const el = document.createElement("div");
        el.id = TOAST_ID;
        el.setAttribute("role", "alert");
        el.textContent = message;
        el.style.cssText = [
            "all: initial",
            "position: fixed",
            "z-index: 2147483647",
            "top: 12px",
            "right: 12px",
            "max-width: 360px",
            "padding: 10px 14px",
            "border-radius: 8px",
            "background: #1d1d1f",
            "color: #fff",
            "font: 13px/1.4 -apple-system, system-ui, sans-serif",
            "box-shadow: 0 4px 16px rgba(0,0,0,.3)",
            "cursor: pointer",
        ].join(";");
        el.addEventListener("click", hideToast);
        document.documentElement.appendChild(el);
        setTimeout(hideToast, 10000);
    }

    function hideToast() {
        document.getElementById(TOAST_ID)?.remove();
    }

    // --- Content that changes later ------------------------------------------

    const observer = new MutationObserver((records) => {
        let added = false;
        for (const rec of records) {
            if (rec.type !== "childList") {
                const t =
                    rec.type === "attributes"
                        ? rec.target.getAttributeNode("placeholder")
                        : rec.target;
                const unit = unitOf.get(t);
                if (!unit) {
                    collect(rec.target);
                    added = true;
                    continue;
                }
                // Our own writes, or our restore of the original.
                if (
                    applied.get(t) === t.nodeValue ||
                    (mode === "original" && original.get(t) === t.nodeValue)
                )
                    continue;
                // The page rewrote a node we had handled. Put the rest of its unit
                // back in Norwegian and collect the block again as new source text.
                for (const n of unit.nodes) {
                    if (n !== t && applied.get(n) === n.nodeValue) n.nodeValue = original.get(n);
                }
                dropUnit(unit);
                collect(unit.block);
                added = true;
            } else {
                for (const n of rec.addedNodes) {
                    collect(n);
                    added = true;
                }
            }
        }
        if (added) schedulePump();
    });

    window.__oversetter = { toggle };
    collect(document.body ?? document.documentElement);
    observer.observe(document.documentElement, {
        childList: true,
        subtree: true,
        characterData: true,
        attributeFilter: ["placeholder"],
    });
    pump();
})();
