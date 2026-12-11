// The batching bench's capture (bench/capture.spec.js, make bench-capture). It
// loads real pages over the network, so it is kept apart from make test.
import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
    testDir: ".",
    testMatch: "capture.spec.js",
    // A page's batchings load together or one right after another, so they see
    // nearly the same news. Two at a time, like the extension tests: more make
    // the Mac stutter.
    fullyParallel: true,
    workers: 2,
    timeout: 120_000,
    reporter: "list",
    outputDir: "../test-results/bench",
    projects: [
        {
            name: "webkit",
            // Real pages' Content-Security-Policy would refuse the injected content.js.
            use: { ...devices["Desktop Safari"], bypassCSP: true },
        },
    ],
});
