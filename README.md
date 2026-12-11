# Oversetter

A Safari extension that translates Norwegian (Bokmål) web pages to English on your device, with Apple's Translation framework. Page text never leaves the Mac or iPhone.

## Features

- **On-device translation** — Apple Intelligence's translation model, through the Translation framework; no server, no API key
- **One click** — the toolbar button translates the page; click again to switch between English and the original
- **Sentences stay whole** — a paragraph with links or bold text is translated as one sentence and written back into its original elements
- **Viewport first** — text on screen turns English within about a second; the rest of the page follows, nearest first, re-ordered as you scroll. Content that loads later is translated too
- **No site access** — runs only on the tab where you click the button (`activeTab`)

## Requirements

- macOS 26.4 or later, with Apple Intelligence turned on (only its models translate Norwegian). iOS 26.4+ builds but is untested
- [Xcode](https://developer.apple.com/xcode/) 27.2
- [mise](https://mise.jdx.dev/) — manages Node and pnpm for the linters and the extension tests

## Quick Start

```bash
git clone https://github.com/bhendo/oversetter.git
cd oversetter
make setup
make run
```

`make run` builds the app and opens it. Then in Safari:

1. Turn on Allow Unsigned Extensions in the developer settings (the build is signed ad hoc). Safari turns this off again when it quits.
2. Turn on Oversetter in Settings ▸ Extensions.
3. If the app says Norwegian isn't downloaded, download it there.

## Development

```bash
make run       # Build and launch the macOS app
make build     # Build macOS and iOS
make test      # Extension scripts in WebKit (Playwright), Swift with swift test
make check     # Format check, lint, tests, and both builds (what CI runs)
make lint      # ESLint + swift-format lint
make format    # Auto-format all code
make clean     # Remove build products
```

`make bench-capture` and `make bench` compare batching strategies on real pages with the real model; they need the network and Apple Intelligence, so they run locally only. See `docs/plans/2026-12-10-batching-strategies-design.md`.

## Project Structure

```
extension/     Web extension (manifest, background and content scripts)
Oversetter/    Xcode project: macOS + iOS app and native extension handler
tests/         Extension tests (Playwright) and Swift tests (Package.swift)
bench/         Batching bench: page capture (Playwright) and the bench (Package.swift)
docs/          Design doc and project notes
```

## License

[MIT](LICENSE)
