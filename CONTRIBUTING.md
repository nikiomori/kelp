# Contributing

**Simple things should be simple.** What people do every day takes one step and no setup; the rest stays out of the way
until someone goes looking for it. A change that makes a simple thing harder to do or to explain is the wrong change.

1. `scripts/build-ghostty.sh` and `scripts/build-voice.sh` once, then `swift build` and `swift test`.
   `KELP_BUILD=CoreTests swift test` builds and runs one test module, or several (`KELP_BUILD="CoreTests ArchitectureTests"`):
   after a change in `Core`, seconds instead of minutes. Every module's are `<Module>Tests`: the browser's are
   `BuiltinBrowserTests`.
2. Lint with `swiftlint`, format with `swift format -r -i Sources Tests`.
3. Read [docs/architecture.md](docs/architecture.md) first: module boundaries (the app talks to the daemon only through JSON-RPC) are enforced
   by `Tests/ArchitectureTests`.
4. One focused change per pull request, against `main`; new features go in as an extension (see `docs/extensions.md`).
5. What's merged ships in the next Kelp Beta and the next release: [docs/releasing.md](docs/releasing.md).
