// The content-script tests (tests/extension) run in Playwright's WebKit, the engine
// Safari uses. `make setup` downloads it; `make test-extension` runs them.
import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
    testDir: "tests/extension",
    fullyParallel: true,
    forbidOnly: !!process.env.CI,
    reporter: process.env.CI ? [["list"], ["github"]] : "list",
    projects: [{ name: "webkit", use: { ...devices["Desktop Safari"] } }],
});
