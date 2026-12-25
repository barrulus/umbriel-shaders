# Development

The installable plugin is `umbriel-shaders/`. `panel.luau` is the UI; `lib/` holds the
logic and is covered by unit tests in `tests/`.

## Checks

```sh
nix-shell --run "python3 tests/run.py"   # or: python3 tests/run.py /path/to/luau
stylua --check umbriel-shaders tests
noctalia plugins lint umbriel-shaders
```

The tests run the real `lib/` modules with the stock `luau` CLI. They do not exercise
the panel, Umbriel or the network; check those live with a local `path` source.

The optional native harness uses an existing Noctalia Meson/Ninja build (including
the `plugin_process_test` target) and its development environment:

```sh
nix develop /path/to/noctalia --command python3 tests/native/run.py \
  /path/to/noctalia/build-debug /path/to/catalogue.json
```

It compares incremental decoding with Noctalia's native decoder, enforces the actual
25 ms callback budget, and tests the panel with mocked transport: cold and warm cache,
stale cache offline, malformed JSON, retry, and close/reopen during loading. It needs
no display or network and does not edit user configuration. `--worker-only` profiles
a larger generated catalogue without repeating the panel scenarios.

The loader delegates JSON values of at most 8 KiB to the native decoder and splits
larger containers cooperatively. Inputs over 8 MiB, nesting over 64, and individual
scalars over 8 KiB fail visibly rather than running an unbounded decode callback.
Catalogue jobs target 4 ms per frame; keep checkpoints inside any new indexing loops.

## Translations and artwork

Edit only `umbriel-shaders/translations/en.json`, using nested lowercase keys and
`noctalia.tr()` with named substitutions. `python3 tools/thumbnail.py` regenerates the
illustrative card artwork (needs FFmpeg).

## Official repository submission

Copy only `umbriel-shaders/` into `noctalia-dev/official-plugins`, keep the ID
`barrulus/umbriel-shaders` unless maintainers ask otherwise, and run upstream's validator
and `noctalia plugins lint`. Do not copy this repository's root files or edit upstream's
generated `catalog.toml`.
