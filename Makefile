# make test     compile all models, run Prolog and WASM test suites
# make bench    throughput on a 256x256 grid
MODELS = decay rps cavern_tiny cavern_large counter
SWIPL  = swipl

all: $(MODELS:%=out/%/model.wasm)

out/%/model.wasm: models/%.pl lib/*.pl rdc.pl
	mkdir -p out
	$(SWIPL) rdc.pl -- $< out/$* --check --vectors=$(if $(filter cavern_large counter,$*),3000,all)

out/%-prof/model.wasm: models/%.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/$*-prof --profile

models/cavern_tiny.pl models/cavern_large.pl: models/cavern_rules.inc
	@echo "note: $@ embeds models/cavern_rules.inc; regenerate by hand if the rules change"

PROF = rps cavern_tiny cavern_large

test: all $(PROF:%=out/%-prof/model.wasm)
	$(SWIPL) -g run_tests -t halt tests/test_compiler.pl
	node tests/test_wasm.mjs out/rps
	node tests/test_wasm.mjs out/cavern_tiny
	node tests/test_wasm.mjs out/cavern_large
	for m in cavern_tiny cavern_large; do node tests/harvest.mjs $$m && \
	  $(SWIPL) rdc.pl -- models/$$m.pl out/$$m --vectors-from=out/$$m/harvest.json > /dev/null && \
	  node tests/test_wasm.mjs out/$$m vectors-harvest.json || exit 1; done
	node tests/test_sim.mjs
	node tests/test_rng.mjs
	N=64 WINDOWS=2 SWEEPS=10 node tests/perf.mjs $(PROF)
	cd v0 && $(SWIPL) -q -g run_tests -t halt -s tests/test_compiler.pl && node tests/test_runtime.mjs

bench: all
	node tests/bench.mjs decay rps cavern_tiny cavern_large

perf: all $(PROF:%=out/%-prof/model.wasm)
	node tests/perf.mjs $(PROF)

clean:
	rm -rf out

# Viewer catalogue: fast and profiling builds of each model, checked in so the
# viewer works as a static page.
viewer: all
	@set -e; echo '[' > viewer/models/index.json.tmp; first=1; \
	for spec in cavern_large rps cavern_tiny decay; do \
	  mkdir -p viewer/models/$$spec; \
	  cp out/$$spec/model.wasm out/$$spec/model.json viewer/models/$$spec/; \
	  $(SWIPL) rdc.pl -- models/$$spec.pl out/$$spec-prof --profile > /dev/null; \
	  cp out/$$spec-prof/model.wasm viewer/models/$$spec/model-prof.wasm; \
	  cp out/$$spec-prof/model.json viewer/models/$$spec/model-prof.json; \
	done
	@printf '[\n {"name":"cavern_large","title":"Cavern: 8 tribes, 3 signal channels","profile":true},\n {"name":"cavern_tiny","title":"Cavern: small","profile":true},\n {"name":"rps","title":"Rock-paper-scissors","profile":true},\n {"name":"decay","title":"Decay (time calibration)","profile":true}\n]\n' > viewer/models/index.json
	@rm -f viewer/models/index.json.tmp
	@du -sh viewer/models

fuzz:
	tests/fuzz.sh 50 1

.PHONY: all test bench perf clean viewer fuzz
