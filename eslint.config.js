import js from "@eslint/js";
import globals from "globals";

export default [
  js.configs.recommended,
  {
    // Safari loads these as classic scripts: background.js from the manifest,
    // content.js through scripting.executeScript. Neither is a module.
    files: ["extension/**/*.js"],
    languageOptions: {
      sourceType: "script",
      globals: { ...globals.browser, ...globals.webextensions },
    },
  },
  {
    // Playwright tests, and the bench's capture, run in Node. The callbacks they
    // pass to page.evaluate() run in the page, and use only window and document from it.
    files: ["tests/**/*.js", "bench/**/*.js", "playwright.config.js"],
    languageOptions: {
      globals: { ...globals.node, window: "readonly", document: "readonly" },
    },
  },
];
