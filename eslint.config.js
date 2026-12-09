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
];
