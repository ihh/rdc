# make test     compile all models, run Prolog and WASM test suites
# make bench    throughput on a 256x256 grid
MODELS = decay rps cavern_tiny cavern_large
SWIPL  = swipl

all: $(MODELS:%=out/%/model.wasm)

out/%/model.wasm: models/%.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/$* --check --vectors=$(if $(filter cavern_large,$*),3000,all)

models/cavern_tiny.pl models/cavern_large.pl: models/cavern_rules.inc
	@echo "note: $@ embeds models/cavern_rules.inc; regenerate by hand if the rules change"

test: all
	$(SWIPL) -g run_tests -t halt tests/test_compiler.pl
	node tests/test_wasm.mjs out/rps
	node tests/test_wasm.mjs out/cavern_tiny
	node tests/test_wasm.mjs out/cavern_large
	node tests/test_sim.mjs
	cd v0 && $(SWIPL) -q -g run_tests -t halt -s tests/test_compiler.pl && node tests/test_runtime.mjs

bench: all
	node tests/bench.mjs $(MODELS)

clean:
	rm -rf out

.PHONY: all test bench clean
