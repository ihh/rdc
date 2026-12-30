# Working on rdc

rdc compiles Prolog models of reaction–diffusion cellular automata to
WebAssembly. [README.md](README.md) introduces the language and the front end;
[docs/](docs/) holds the reference. This file is for whoever changes the code.

## Commands

```bash
swipl rdc.pl -- models/rps.pl out/rps --check --summary   # compile a model, checked against the reference
tools/demo.sh models/rps.pl                               # compile into the viewer (untracked) and serve it
make test                                                 # everything (long: it compiles Pipeline)
node tests/test_snake.mjs out/snake                       # one test; its build line is in the Makefile
node tests/test_readme.mjs                                # README listings and links
make viewer                                               # rebuild viewer/models and the browser compiler's bundle
node tools/web_bundle.mjs                                 # only the bundle, viewer/compiler/sources.json
make web-check                                            # browser compiler against native, every model
make perf                                                 # measured instructions per attempt against the certificate
make fuzz                                                 # 50 random models, each checked exhaustively
make bench                                                # attempts per second on 256 x 256
```

Needs SWI-Prolog (tested with 9.0.4) and Node.js. `tests/test_meanfield.py` needs
Python with SciPy. `npm install` adds test dependencies only: the page tests use
puppeteer-core and the Chrome named by `CHROME`, the GPU tests use `webgpu`, and
both skip when those are missing. As root, `CHROME` must be a wrapper that passes
`--no-sandbox`.

## Where things are

| | |
|---|---|
| `rdc.pl` | the compiler's entry point; `rdsim.pl` simulates in pure Prolog, `rdmf.pl` exports mean-field equations |
| `lib/` | the compiler. The pipeline is `rd_load`, `rd_type`, `rd_unfold`, `rd_analyze` (or `rd_lower`), `rd_units`, `rd_ir`, `rd_codegen`, `rd_wasm`. `rd_ref` is the reference semantics |
| `worlds/` | lattices: their neighbours, and the direction vocabulary models see |
| `runtime/` | JavaScript that runs a module: `rd_runtime` (simulation), `rd_game` (game layer), `rd_env`, `rd_ppo`, `rd_trainer` (learning). No DOM code |
| `viewer/` | the front end. `viewer/models/` and `viewer/compiler/` are build output, checked in |
| `index.html` | the Pages landing page |
| `models/` | bundled models; `models/test/` are fixtures, `models/sandbox/` the sandbox's modules, `models/lib/` headers |
| `spec/`, `*_plan.md` | the formal definition, and design notes and plans |
| `v0/` | an earlier prototype, kept for the record |

## Rules

- **The reference decides.** `lib/rd_ref.pl` implements the semantics directly and
  the compiler never uses it. Any change to the compiler must agree with it
  (`--check`, `--vectors`, `tests/test_wasm.mjs`).
- **Kernels sample the same law.** A change to one is tested against the others and
  against closed forms, not only against its own earlier output.
- **The certificate is a bound.** No attempt may execute more instructions than
  `model.json` certifies; `make perf` fails if one does.
- **Native and browser builds are identical.** `model.wasm` must match byte for byte.
- **Checked-in builds go stale.** After changing `rdc.pl`, `lib/`, `worlds/` or any
  model, run `node tools/web_bundle.mjs`. After changing what a bundled model
  compiles to, rebuild its folder in `viewer/models/`. `viewer/models/index.json`,
  the catalogue, is edited by hand.
- **The site is static.** GitHub Pages serves the root of `main` with no build step,
  so every path must be relative.
- **README listings are quotations.** Change the model, then the listing;
  `tests/test_readme.mjs` compares them.

## Writing things down

- The README is an introduction for newcomers. Keep measurements, history and
  internals out of it.
- Reference goes in `docs/language.md`, `docs/games.md`, `docs/viewer.md` or
  `docs/compiler.md`.
- Experiments and timings go in `docs/results.md`, with the machine and settings.
- What tests check goes in `docs/testing.md`; Pipeline's build log is
  `docs/pipeline.md`.
