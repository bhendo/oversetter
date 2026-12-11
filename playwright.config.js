// The extension tests (tests/extension) run in Playwright's WebKit, the engine
// Safari uses. `make setup` downloads it; `make test-extension` runs them.
import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
    testDir: "tests/extension",
    fullyParallel: true,
    // Locally, the default (half the cores) launches enough WebKit processes to
    // make the Mac stutter. CI has its runner to itself and keeps the default.
    workers: process.env.CI ? undefined : 2,
    forbidOnly: !!process.env.CI,
    reporter: process.env.CI ? [["list"], ["github"]] : "list",
    projects: [{ name: "webkit", use: { ...devices["Desktop Safari"] } }],
});
