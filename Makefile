# make test     compile all models, run Prolog and WASM test suites
# make bench    throughput on a 256x256 grid
MODELS = decay rps cavern_tiny cavern_large counter runtumble excitable sand
TOPOS = vn hex moore
SWIPL  = swipl

all: $(MODELS:%=out/%/model.wasm)

out/two_speed/model.wasm: models/test/two_speed.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/two_speed
out/geology_alone/model.wasm: models/world/geology_alone.pl models/world/geology.pl models/world/parameters.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/geology_alone
out/%/model.wasm: models/%.pl lib/*.pl rdc.pl worlds/*.pl
	mkdir -p out
	$(SWIPL) rdc.pl -- $< out/$* --check --vectors=$(if $(filter cavern_large counter,$*),3000,all)

# topology-specific test models, one build per topology
out/walker-%/model.wasm: models/test/walker.pl lib/*.pl rdc.pl worlds/*.pl
	$(SWIPL) rdc.pl -- $< out/walker-$* --world=$* --check --vectors=all
out/pointer-%/model.wasm: models/test/pointer.pl lib/*.pl rdc.pl worlds/*.pl
	$(SWIPL) rdc.pl -- $< out/pointer-$* --world=$*
out/runtumble-%/model.wasm: models/runtumble.pl lib/*.pl rdc.pl worlds/*.pl
	$(SWIPL) rdc.pl -- $< out/runtumble-$* --world=$* --vectors=all
out/decay-%/model.wasm: models/decay.pl lib/*.pl rdc.pl worlds/*.pl
	$(SWIPL) rdc.pl -- $< out/decay-$* --world=$*
out/counter-%/model.wasm: models/counter.pl lib/*.pl rdc.pl worlds/*.pl
	$(SWIPL) rdc.pl -- $< out/counter-$* --world=$*
out/decay_clock-%/model.wasm: models/test/decay_clock.pl lib/*.pl rdc.pl worlds/*.pl
	$(SWIPL) rdc.pl -- $< out/decay_clock-$* --world=$*
# clock test models
out/clocks_mixed/model.wasm: models/test/clocks_mixed.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/clocks_mixed --vectors=all
out/decay_clock/model.wasm: models/test/decay_clock.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/decay_clock --vectors=all
out/seasonal/model.wasm: models/test/seasonal.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/seasonal --vectors=all
out/timed_mix/model.wasm: models/test/timed_mix.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/timed_mix --vectors=all --epoch-batch=0
out/sinusoidal/model.wasm: models/test/sinusoidal.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/sinusoidal --vectors=all --check
out/harmonics/model.wasm: models/test/harmonics.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/harmonics --vectors=all --check
out/seasonal_clocked/model.wasm: models/test/seasonal.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/seasonal_clocked --clocked
out/daily_decay/model.wasm: models/test/daily_decay.pl models/lib/daily.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/daily_decay --vectors=all
out/daily_rps/model.wasm: models/test/daily_rps.pl models/lib/daily.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/daily_rps --vectors=all --check
out/daily_alt/model.wasm: models/test/daily_alt.pl models/lib/daily.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/daily_alt --vectors=all --check
out/seasonal_thin/model.wasm: models/test/seasonal.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/seasonal_thin --no-harmonic
# the same time models with Exp(1) gaps between attempts
out/%_exact/model.wasm: models/test/%.pl models/lib/daily.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/$*_exact --exact-epochs
out/seasonal_thin_exact/model.wasm: models/test/seasonal.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/seasonal_thin_exact --no-harmonic --exact-epochs
out/decay_exact/model.wasm: models/decay.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/decay_exact --exact-epochs
# and with mean steps
out/%_mean/model.wasm: models/test/%.pl models/lib/daily.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/$*_mean --epoch-batch=0
out/decay_mean/model.wasm: models/decay.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/decay_mean --epoch-batch=0
# constant-rate models default to mean steps; this one asks for batches
out/decay_batch/model.wasm: models/decay.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/decay_batch --epoch-batch=64
# basis mode: forced on models other modes cover (for comparison), and the
# mixed models it exists for
out/basis_decay/model.wasm: models/test/basis_decay.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/basis_decay --basis
out/basis_decay_exact/model.wasm: models/test/basis_decay.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/basis_decay_exact --basis --exact-epochs
out/basis_decay_mean/model.wasm: models/test/basis_decay.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/basis_decay_mean --basis --epoch-batch=0
out/basis_pulses/model.wasm: models/test/basis_pulses.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/basis_pulses
out/basis_pulses_thin/model.wasm: models/test/basis_pulses.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/basis_pulses_thin --no-basis
out/%_basis/model.wasm: models/test/%.pl models/lib/daily.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/$*_basis --basis --vectors=all
out/ticker/model.wasm: models/test/ticker.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/ticker --vectors=40
out/ticker_slow/model.wasm: models/test/ticker_slow.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/ticker_slow
DIRTESTS = $(TOPOS:%=out/walker-%/model.wasm) $(TOPOS:%=out/pointer-%/model.wasm) $(TOPOS:%=out/runtumble-%/model.wasm)
EXACTTESTS = $(foreach m,seasonal seasonal_thin daily_decay daily_rps daily_alt decay,out/$(m)_exact/model.wasm) $(foreach m,seasonal daily_decay decay,out/$(m)_mean/model.wasm) out/decay/model.wasm out/decay_batch/model.wasm
BASISTESTS = $(foreach m,basis_decay basis_decay_exact basis_decay_mean basis_pulses basis_pulses_thin timed_mix_basis daily_rps_basis daily_decay_basis daily_alt_basis,out/$(m)/model.wasm)
CLOCKTESTS = $(EXACTTESTS) $(BASISTESTS) out/harmonics/model.wasm out/sinusoidal/model.wasm out/seasonal/model.wasm out/seasonal_clocked/model.wasm out/daily_decay/model.wasm out/daily_rps/model.wasm out/daily_alt/model.wasm out/seasonal_thin/model.wasm out/timed_mix/model.wasm out/clocks_mixed/model.wasm $(TOPOS:%=out/decay_clock-%/model.wasm) out/ticker/model.wasm out/ticker_slow/model.wasm
WORLDTESTS = $(TOPOS:%=out/decay-%/model.wasm) $(TOPOS:%=out/counter-%/model.wasm)

out/%-prof/model.wasm: models/%.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/$*-prof --profile

models/cavern_tiny.pl models/cavern_large.pl: models/cavern_rules.inc
	@echo "note: $@ embeds models/cavern_rules.inc; regenerate by hand if the rules change"

PROF = rps cavern_tiny cavern_large

# surface CRN manifests (models/scrn) imported by tools/scrn_import.pl
SCRN = rates pair hex_wrap hex_edge
out/scrn/%.pl: models/scrn/%.txt tools/scrn_import.pl
	@mkdir -p out/scrn
	$(SWIPL) tools/scrn_import.pl -- $< out/scrn/$*
out/scrn/rates.pl: models/scrn/rates_rules.txt
out/scrn/%/model.wasm: out/scrn/%.pl lib/*.pl rdc.pl
	$(SWIPL) rdc.pl -- $< out/scrn/$*
scrn: $(SCRN:%=out/scrn/%/model.wasm)
	node tests/test_scrn.mjs
.PRECIOUS: out/scrn/%.pl
# the surface CRN simulator's own examples (GPL-3, not included): import
# every manifest of a checkout of github.com/sclamons/surface_crns, compile
# those with at most 400 species, and check the Rule 110 example's output.
#   make scrn-examples SCRN_EXAMPLES=path/to/surface_crns/examples
scrn-examples:
	@test -d "$(SCRN_EXAMPLES)" || { echo "set SCRN_EXAMPLES to the examples folder of a surface_crns checkout"; exit 2; }
	@mkdir -p out/scrn-examples
	@find "$(SCRN_EXAMPLES)" -name '*manifest*.txt' | while read f; do b=$$(basename "$$f" .txt); \
	  $(SWIPL) tools/scrn_import.pl -- "$$f" out/scrn-examples/$$b > /dev/null 2> out/scrn-examples/$$b.err \
	    || { echo "not imported: $$b: $$(cat out/scrn-examples/$$b.err)"; continue; }; \
	  n=$$(grep -c '^cell' out/scrn-examples/$$b.pl); \
	  if [ $$n -gt 400 ]; then echo "skipped: $$b ($$n species)"; continue; fi; \
	  $(SWIPL) rdc.pl -- out/scrn-examples/$$b.pl out/scrn-examples/$$b | grep compiled; done
	node tests/scrn_rule110.mjs out/scrn-examples

test: all out/two_speed/model.wasm out/excitable/model.wasm out/decay_clock/model.wasm $(PROF:%=out/%-prof/model.wasm) $(DIRTESTS) $(CLOCKTESTS) $(WORLDTESTS) out/geology_alone/model.wasm $(SCRN:%=out/scrn/%/model.wasm)
	$(SWIPL) -g run_tests -t halt tests/test_compiler.pl
	node tests/test_wasm.mjs out/rps
	$(SWIPL) rdc.pl -- models/test/heading.pl out/test_heading --check --vectors=all > /dev/null
	node tests/test_wasm.mjs out/test_heading
	$(SWIPL) rdc.pl -- models/test/heading_site.pl out/test_heading_site --check --vectors=all > /dev/null
	node tests/test_wasm.mjs out/test_heading_site
	node tests/test_r6.mjs out/test_heading out/test_heading_site
	$(SWIPL) rdc.pl -- models/test/indicators.pl out/test_indicators --check --vectors=all > /dev/null
	$(SWIPL) rdc.pl -- models/test/indicators_game.pl out/test_indicators_game > /dev/null
	node tests/test_wasm.mjs out/test_indicators
	$(SWIPL) rdc.pl -- models/test/indicators_site.pl out/test_indicators_site --check --vectors=all > /dev/null
	node tests/test_wasm.mjs out/test_indicators_site
	node tests/test_indicators.mjs out/test_indicators out/test_indicators_game out/test_indicators_site
	$(SWIPL) rdc.pl -- models/test/cursor_effects.pl out/test_cursor_effects --check --vectors=all > /dev/null
	node tests/test_wasm.mjs out/test_cursor_effects
	node tests/test_cursor_effects.mjs out/test_cursor_effects
	$(SWIPL) rdc.pl -- models/test/clocked_keys.pl out/test_clocked_keys --check --vectors=all > /dev/null
	node tests/test_wasm.mjs out/test_clocked_keys
	$(SWIPL) rdc.pl -- models/test/clocked_keys.pl out/test_clocked_keys-prof --profile > /dev/null
	$(SWIPL) rdc.pl -- models/test/clocked_heading.pl out/test_clocked_heading --check --vectors=all > /dev/null
	node tests/test_wasm.mjs out/test_clocked_heading
	node tests/test_clock_sat.mjs out/test_clocked_keys out/test_clocked_keys-prof out/test_clocked_heading
	node tests/test_wasm.mjs out/cavern_tiny
	node tests/test_wasm.mjs out/cavern_large
	for m in cavern_tiny cavern_large; do node tests/harvest.mjs $$m && \
	  $(SWIPL) rdc.pl -- models/$$m.pl out/$$m --vectors-from=out/$$m/harvest.json > /dev/null && \
	  node tests/test_wasm.mjs out/$$m vectors-harvest.json || exit 1; done
	node tests/test_sim.mjs
	node tests/test_rng.mjs
	node tests/test_dir.mjs $(TOPOS:%=out/walker-%) $(TOPOS:%=out/runtumble-%)
	node tests/test_geometry.mjs
	node tests/test_clock.mjs
	node tests/test_time.mjs
	node tests/test_geology.mjs
	node tests/test_scrn.mjs
	python3 tests/test_meanfield.py
	$(SWIPL) -g run_tests -t halt tests/test_rdsim.pl
	# the clock and direction bounds against the interval analysis of the pair program (lib/rd_ir.pl)
	for m in cavern_tiny cavern_large games/snake bench/fire test/heading test/clocked_heading test/derived_key test/derived_edges test/ticker; do \
	  $(SWIPL) rdc.pl -- models/$$m.pl out/ir_check --ir-check --no-cache > /dev/null 2> out/ir_check.log || { cat out/ir_check.log; exit 1; }; \
	  grep 'ir check' out/ir_check.log; done
	$(SWIPL) rdc.pl -- models/test/walker.pl out/ir_check --world=moore --ir-check --no-cache > /dev/null 2> out/ir_check.log || { cat out/ir_check.log; exit 1; }
	$(SWIPL) rdc.pl -- models/test/tools.pl out/test_tools > /dev/null
	node tests/test_tools.mjs out/test_tools out/rps out/decay
	node tools/web_bundle.mjs > /dev/null
	node tests/test_web_compiler.mjs
	node tests/test_kernels.mjs out/decay out/two_speed out/rps
	$(SWIPL) rdc.pl -- models/test/game.pl out/test_game > /dev/null
	$(SWIPL) rdc.pl -- models/games/pusher.pl out/pusher > /dev/null
	$(SWIPL) rdc.pl -- models/test/headed.pl out/test_headed > /dev/null
	$(SWIPL) rdc.pl -- models/games/gems.pl out/gems > /dev/null
	$(SWIPL) rdc.pl -- models/test/arcade.pl out/test_arcade > /dev/null
	$(SWIPL) rdc.pl -- models/games/dungeon.pl out/dungeon > /dev/null
	$(SWIPL) rdc.pl -- models/test/hexsight.pl out/test_hexsight > /dev/null
	$(SWIPL) rdc.pl -- models/test/life.pl out/test_life > /dev/null
	$(SWIPL) rdc.pl -- models/test/ising.pl out/test_ising > /dev/null
	$(SWIPL) rdc.pl -- models/test/ising_hot.pl out/test_ising_hot > /dev/null
	$(SWIPL) rdc.pl -- models/test/tally2.pl out/test_tally2 > /dev/null
	$(SWIPL) rdc.pl -- models/test/life_sync.pl out/test_life_sync > /dev/null
	$(SWIPL) rdc.pl -- models/test/spike_mix.pl out/test_spike_mix > /dev/null
	node tests/test_tally.mjs out/test_life out/test_ising out/test_ising_hot out/test_tally2 out/test_life_sync out/test_spike_mix
	node tests/test_detmath.mjs
	node tests/test_env.mjs out/gems
	$(SWIPL) rdc.pl -- models/games/gems_train.pl out/gems_train > /dev/null
	node tests/test_agent.mjs out/gems_train
	$(SWIPL) rdc.pl -- models/test/corridor.pl out/test_corridor > /dev/null
	node tests/test_learn.mjs out/test_corridor
	node tests/test_gpu_nn.mjs out/gems_train out/test_corridor
	node tests/test_trainer.mjs out/test_corridor
	$(SWIPL) rdc.pl -- models/test/duo.pl out/test_duo > /dev/null
	node tests/test_rollout.mjs out/gems out/test_duo out/test_corridor
	node tests/test_train_page.mjs
	node tests/test_sandbox_page.mjs
	node tests/test_viewer_page.mjs
	node tests/test_pending_clock.mjs
	$(SWIPL) rdc.pl -- models/test/memory.pl out/test_memory > /dev/null
	$(SWIPL) rdc.pl -- models/games/sokoban.pl out/sokoban > /dev/null
	node tests/test_sokoban.mjs out/sokoban
	$(SWIPL) rdc.pl -- models/games/keys.pl out/keys > /dev/null
	node tests/test_keys.mjs out/keys
	$(SWIPL) rdc.pl -- models/games/snake.pl out/snake > /dev/null
	node tests/test_snake.mjs out/snake
	$(SWIPL) rdc.pl -- models/games/pipeline.pl out/pipeline > /dev/null
	node tests/test_pipeline.mjs out/pipeline
	node tests/test_bonds.mjs
	node tests/test_hood.mjs
	node tests/test_rna.mjs
	node tests/test_polymers.mjs
	node tests/test_photons.mjs
	node tests/test_bresenham.mjs
	node tests/test_runtumble_mass.mjs
	node tests/test_liquid.mjs
	$(SWIPL) rdc.pl -- models/circuits/circuits.pl out/circuits > /dev/null
	node tests/test_circuits.mjs out/circuits
	$(SWIPL) rdc.pl -- models/test/dir_merged.pl out/test_dir_merged > /dev/null
	node tests/test_rates.mjs out/test_dir_merged out/test_heading out/test_heading_site out/test_clocked_heading out/walker-moore out/runtumble-moore out/rps out/cavern_large out/snake out/pipeline out/circuits
	# the clocked and sum kernels at the sum of the direction bounds: the same law as at deg x M_alt and as uniformized
	node tests/test_directions.mjs out/test_heading out/test_heading_site out/walker-moore out/runtumble-hex out/sand out/test_clocked_heading --pipeline=out/pipeline
	$(SWIPL) rdc.pl -- models/test/derived_key.pl out/test_derived_key --vectors=4000 > /dev/null
	$(SWIPL) rdc.pl -- models/test/derived_key.pl out/test_derived_key_raw --no-derived > /dev/null
	node tests/test_wasm.mjs out/test_derived_key
	node tests/test_derived.mjs out/test_derived_key out/test_derived_key_raw
	# the code lowering (lib/rd_lower.pl) against the tables, pair by pair, and against the reference
	$(SWIPL) rdc.pl -- models/test/derived_key.pl out/test_derived_key_code --lower=code --vectors=4000 > /dev/null
	node tests/test_wasm.mjs out/test_derived_key_code
	node tests/test_lower.mjs out/test_derived_key_code out/test_derived_key --sweep-every=20
	$(SWIPL) rdc.pl -- models/test/lower_code.pl out/test_lower_code_table > /dev/null
	$(SWIPL) rdc.pl -- models/test/lower_code.pl out/test_lower_code --lower=code --vectors=all > /dev/null
	node tests/test_wasm.mjs out/test_lower_code
	node tests/test_lower.mjs out/test_lower_code out/test_lower_code_table
	# symbolic unions (a whole neighbor as a key), rates with key indicators, copies into fields of another type
	$(SWIPL) rdc.pl -- models/test/scale_bag.pl out/test_scale_bag > /dev/null
	$(SWIPL) rdc.pl -- models/test/scale_bag.pl out/test_scale_bag_code --lower=code --vectors=3000 > /dev/null
	node tests/test_wasm.mjs out/test_scale_bag_code
	node tests/test_lower.mjs out/test_scale_bag_code out/test_scale_bag --per-alt=300
	# compile cost against the state count (10^3 to 10^9 states, the same program)
	node tests/test_scale.mjs
	# a six-slot bag (83,886,146 states): code, symbolic unions, key rates, classes of slot values in the icon table
	$(SWIPL) rdc.pl -- models/test/bag.pl out/test_bag --lower=auto --vectors=3000 > /dev/null
	node tests/test_wasm.mjs out/test_bag
	node tests/test_bag.mjs out/test_bag
	$(SWIPL) rdc.pl -- models/test/cursor_effects.pl out/test_cursor_effects_code --lower=code > /dev/null
	node tests/test_cursor_effects.mjs out/test_cursor_effects_code
	node tests/test_rates.mjs out/test_derived_key out/test_derived_key_raw
	$(SWIPL) rdc.pl -- models/test/hands.pl out/test_hands --vectors=1000 > /dev/null
	node tests/test_wasm.mjs out/test_hands
	node tests/test_hands.mjs out/test_hands
	node tests/test_sandbox.mjs
	$(SWIPL) rdc.pl -- models/test/route.pl out/test_route > /dev/null
	node tests/test_viewer_goto.mjs out/test_route
	node tests/test_drift.mjs
	$(SWIPL) rdc.pl -- models/test/drift.pl out/test_drift > /dev/null
	node tests/test_viewer_drift.mjs out/test_drift
	$(SWIPL) rdc.pl -- models/test/wide_game.pl out/test_wide_game > /dev/null
	$(SWIPL) rdc.pl -- models/test/lights.pl out/test_lights > /dev/null
	$(SWIPL) rdc.pl -- models/test/wide_game_words.pl out/test_wide_game_words --wide > /dev/null
	node tests/test_game.mjs out/test_game out/pusher out/test_headed out/gems out/test_arcade out/test_hexsight out/test_memory out/test_route out/test_wide_game out/test_lights out/test_wide_game_words
	# descriptions (describe/2, describe/3, called/2) and light through cells (transmits/2)
	$(SWIPL) rdc.pl -- models/test/describe.pl out/test_describe > /dev/null
	node tests/test_describe.mjs out/test_describe
	# light that follows the game time (a time basis, basis/2, sinusoidal/2), with flicker; rays kept between frames
	$(SWIPL) rdc.pl -- models/test/daylight.pl out/test_daylight > /dev/null
	node tests/test_daylight.mjs out/test_daylight
	# latest-held keys against independent keys, on the same masks (make latest-keys-pipeline adds Pipeline's two builds)
	for k in latest independent; do $(SWIPL) rdc.pl -- models/test/indicators.pl out/lk_ind_$$k --keys=$$k > /dev/null && \
	  $(SWIPL) rdc.pl -- models/test/indicators.pl out/lk_clk_$$k --keys=$$k --kernel=clocked > /dev/null && \
	  $(SWIPL) rdc.pl -- models/test/clocked_keys.pl out/lk_ck_$$k --keys=$$k > /dev/null || exit 1; done
	$(SWIPL) rdc.pl -- models/games/pusher.pl out/lk_pusher_independent --keys=independent > /dev/null
	$(SWIPL) rdc.pl -- models/test/hands.pl out/lk_hands_independent --keys=independent > /dev/null
	node tests/test_latest_keys.mjs $(LK_ARGS)
	$(SWIPL) rdc.pl -- models/test/inert.pl out/test_inert > /dev/null
	node tests/test_stop.mjs out/excitable out/ticker out/clocks_mixed out/decay_clock out/test_inert
	# states wider than 64 bits, and the cell layouts
	$(SWIPL) rdc.pl -- models/test/wide_state.pl out/test_wide_state --wide --vectors=40 > /dev/null
	node tests/test_wasm.mjs out/test_wide_state
	$(SWIPL) rdc.pl -- models/test/wide_clocked.pl out/test_wide_clocked --wide > /dev/null
	node tests/test_wide.mjs out/test_wide_state out/test_wide_clocked
	# site reactions under the clocked kernel at a site bound per clock class and key value
	$(SWIPL) rdc.pl -- models/test/site_classes.pl out/test_site_classes --check --vectors=all > /dev/null
	$(SWIPL) rdc.pl -- models/test/site_classes.pl out/test_site_classes_indep --keys=independent > /dev/null
	$(SWIPL) rdc.pl -- models/test/clocked_site.pl out/test_clocked_site > /dev/null
	$(SWIPL) rdc.pl -- models/test/site_daily_clocked.pl out/test_site_daily_clocked > /dev/null
	node tests/test_wasm.mjs out/test_site_classes
	node tests/test_site_bounds.mjs out/test_site_classes out/test_site_classes_indep out/test_clocked_site:1.1 out/test_site_daily_clocked \
	  out/test_heading_site:4 out/test_wide_clocked:4 --avoid=seg
	node tests/test_site_bounds.mjs out/pipeline --bounds-only \
	  '--states=puddle(earth);puddle(grass);ground(mud);fixed(window);fixed(rock);floor;pj(ray,go,0,0,earth);me(k(thief,none,none,none),8,6,1,0,none)'
	node tests/test_rates.mjs out/test_site_classes out/test_site_classes_indep out/test_wide_clocked
	$(SWIPL) rdc.pl -- models/test/site_long.pl out/test_site_long > /dev/null
	node tests/test_site_long.mjs out/test_site_long
	$(SWIPL) rdc.pl -- models/test/wide_state.pl out/test_wide_state_aligned --wide --layout=aligned > /dev/null
	node tests/test_layout.mjs out/test_wide_state out/test_wide_state_aligned --per-alt=25
	for m in cavern_tiny cavern_large; do $(SWIPL) rdc.pl -- models/$$m.pl out/$${m}_aligned --layout=aligned > /dev/null || exit 1; done
	node tests/test_layout.mjs out/cavern_tiny out/cavern_tiny_aligned
	node tests/test_layout.mjs out/cavern_large out/cavern_large_aligned --per-alt=40
	$(SWIPL) rdc.pl -- models/test/chain.pl out/test_chain > /dev/null
	$(SWIPL) rdc.pl -- models/test/chain.pl out/test_chain_aligned --layout=aligned > /dev/null
	node tests/test_layout.mjs out/test_chain out/test_chain_aligned
	$(SWIPL) rdc.pl -- models/test/hands.pl out/test_hands_aligned --wide --layout=aligned > /dev/null
	node tests/test_layout.mjs out/test_hands out/test_hands_aligned --per-alt=30
	N=64 WINDOWS=2 SWEEPS=10 node tests/perf.mjs $(PROF)
	cd v0 && $(SWIPL) -q -g run_tests -t halt -s tests/test_compiler.pl && node tests/test_runtime.mjs

LK_ARGS = out/lk_ind_latest out/lk_ind_independent out/lk_clk_latest out/lk_clk_independent out/lk_ck_latest out/lk_ck_independent \
  out/pusher out/lk_pusher_independent out/test_hands out/lk_hands_independent
# the same with Pipeline, latest against independent (two builds of 12 minutes or so each)
latest-keys-pipeline:
	$(SWIPL) rdc.pl -- models/games/pipeline.pl out/pipeline > /dev/null
	$(SWIPL) rdc.pl -- models/games/pipeline.pl out/pipeline-indep --keys=independent > /dev/null
	node tests/test_latest_keys.mjs $(LK_ARGS) out/pipeline out/pipeline-indep

bench: all
	node tests/bench.mjs decay rps cavern_tiny cavern_large

perf: all $(PROF:%=out/%-prof/model.wasm)
	node tests/perf.mjs $(PROF)

# Every model through the browser compiler, against native (a few minutes).
web-check:
	node tools/web_bundle.mjs
	node tests/test_web_compiler.mjs --all

clean:
	rm -rf out

# Viewer catalogue: fast and profiling builds of each model, checked in so the
# viewer works as a static page.
viewer: all out/runtumble-hex/model.wasm
	@set -e; echo '[' > viewer/models/index.json.tmp; first=1; \
	for spec in sand excitable runtumble cavern_large rps cavern_tiny decay; do \
	  mkdir -p viewer/models/$$spec; \
	  cp out/$$spec/model.wasm out/$$spec/model.json viewer/models/$$spec/; \
	  $(SWIPL) rdc.pl -- models/$$spec.pl out/$$spec-prof --profile > /dev/null; \
	  cp out/$$spec-prof/model.wasm viewer/models/$$spec/model-prof.wasm; \
	  cp out/$$spec-prof/model.json viewer/models/$$spec/model-prof.json; \
	done
	@mkdir -p viewer/models/runtumble_hex; cp out/runtumble-hex/model.wasm out/runtumble-hex/model.json viewer/models/runtumble_hex/
	@$(SWIPL) rdc.pl -- models/runtumble.pl out/runtumble-hex-prof --world=hex --profile > /dev/null
	@cp out/runtumble-hex-prof/model.wasm viewer/models/runtumble_hex/model-prof.wasm; cp out/runtumble-hex-prof/model.json viewer/models/runtumble_hex/model-prof.json
	@mkdir -p viewer/models/pusher; $(SWIPL) rdc.pl -- models/games/pusher.pl viewer/models/pusher > /dev/null
	@mkdir -p viewer/models/gems; $(SWIPL) rdc.pl -- models/games/gems.pl viewer/models/gems > /dev/null
	@mkdir -p viewer/models/dungeon; $(SWIPL) rdc.pl -- models/games/dungeon.pl viewer/models/dungeon > /dev/null
	@mkdir -p viewer/models/sokoban; $(SWIPL) rdc.pl -- models/games/sokoban.pl viewer/models/sokoban > /dev/null
	@mkdir -p viewer/models/keys; $(SWIPL) rdc.pl -- models/games/keys.pl viewer/models/keys > /dev/null
	@mkdir -p viewer/models/snake; $(SWIPL) rdc.pl -- models/games/snake.pl viewer/models/snake > /dev/null
	@mkdir -p viewer/models/pipeline; $(SWIPL) rdc.pl -- models/games/pipeline.pl viewer/models/pipeline > /dev/null
	@mkdir -p viewer/models/circuits; $(SWIPL) rdc.pl -- models/circuits/circuits.pl viewer/models/circuits > /dev/null
	@mkdir -p viewer/models/hexsight; $(SWIPL) rdc.pl -- models/test/hexsight.pl viewer/models/hexsight > /dev/null
	@mkdir -p viewer/models/fire; $(SWIPL) rdc.pl -- models/bench/fire.pl viewer/models/fire > /dev/null
	@mkdir -p viewer/models/runtumble_mass; $(SWIPL) rdc.pl -- models/runtumble_mass.pl viewer/models/runtumble_mass > /dev/null
	@printf '[\n {"name":"hexsight","title":"Hex world: line of sight (test)","source":"models/test/hexsight.pl","world":"hex"},\n {"name":"dungeon","title":"Game: Dungeon (arrows, space fires)","source":"models/games/dungeon.pl"},\n {"name":"gems","title":"Game: Gems (arrows move, WASD drop stones)","source":"models/games/gems.pl"},\n {"name":"sokoban","title":"Game: Sokoban (generated levels; arrows push, R gives up)","source":"models/games/sokoban.pl"},\n {"name":"keys","title":"Game: Keys (a generated dungeon; one key at a time)","source":"models/games/keys.pl"},\n {"name":"snake","title":"Game: Snake (arrows steer; eat apples)","source":"models/games/snake.pl"},\n {"name":"pipeline","title":"Game: Pipeline (runners of four classes or a snake; arrows move; d, o and g take and drop, t throws, u uses, q drinks, f fires)","source":"models/games/pipeline.pl"},\n {"name":"circuits","title":"Circuits: gates, a latch, an oscillator and perceptrons built from polymers (arrows walk, space flips a switch)","source":"models/circuits/circuits.pl"},\n {"name":"pusher","title":"Game: Pusher (arrow keys)","source":"models/games/pusher.pl"},\n {"name":"fire","title":"Forest fire (rates over ten orders of magnitude)","pace":"time","source":"models/bench/fire.pl"},\n {"name":"sand","title":"Falling sand (side-view world)","profile":true},\n {"name":"excitable","title":"Excitable medium (gamma clocks, shape 12)","profile":true},\n {"name":"runtumble","title":"Run-and-tumble swimmers (von Neumann)","profile":true},\n {"name":"runtumble_hex","title":"Run-and-tumble swimmers (hex)","profile":true,"source":"models/runtumble.pl","world":"hex"},\n {"name":"runtumble_mass","title":"Run-and-tumble swimmers with mass (heavier pass lighter)","source":"models/runtumble_mass.pl"},\n {"name":"cavern_large","title":"Cavern: 8 tribes, 3 signal channels","profile":true},\n {"name":"cavern_tiny","title":"Cavern: small","profile":true},\n {"name":"rps","title":"Rock-paper-scissors","profile":true},\n {"name":"decay","title":"Decay (time calibration)","profile":true}\n]\n' > viewer/models/index.json
	@rm -f viewer/models/index.json.tmp
	@node tools/web_bundle.mjs
	@du -sh viewer/models

# Storage vs work curve for one model (SPECTRUM_MODEL), over merge caps and
# with or without equivalence classes.
SPECTRUM_MODEL ?= cavern_large
spectrum:
	@rm -rf out/spectrum; for cap in 1 64 256 1024 4096 16384; do \
	  for c in class noclass; do flag=$$( [ $$c = noclass ] && echo --no-classes ); \
	    $(SWIPL) rdc.pl -- models/$(SPECTRUM_MODEL).pl out/spectrum/$$c-$$cap --max-merge=$$cap $$flag > /dev/null; \
	    $(SWIPL) rdc.pl -- models/$(SPECTRUM_MODEL).pl out/spectrum/$$c-$$cap-prof --max-merge=$$cap $$flag --profile > /dev/null; \
	  done; done
	node tests/spectrum.mjs

fuzz:
	tests/fuzz.sh 50 1

# Food webs: mean field and pair approximation from the rule table, then the
# lattice and a shuffled (well-mixed) control.
FOODWEBS = chain web
foodweb:
	@for w in $(FOODWEBS); do \
	  swipl rdmf.pl -- models/foodweb/$$w.pl out/$${w}_mf.json && \
	  python3 tools/meanfield.py out/$${w}_mf.json --pair --t=1500 --json=out/$${w}_mfres.json && \
	  swipl rdc.pl -- models/foodweb/$$w.pl out/$$w && \
	  node tests/foodweb_run.mjs out/$$w out/$${w}_mfres.json 128 1500 2 || exit 1; done

# Mean field and pair approximation (rdmf.pl, tools/meanfield.py): the tests,
# then both closures on the bundled models small enough to export quickly,
# each with its classification (lib/rd_mf.pl).
MFMODELS = models/rps.pl models/decay.pl models/excitable.pl models/runtumble.pl \
  models/world/geology_alone.pl models/test/daily_rps.pl models/test/timed_mix.pl
meanfield:
	python3 tests/test_meanfield.py
	@mkdir -p out/mf
	@for m in $(MFMODELS); do b=$$(basename $$m .pl); \
	  swipl rdmf.pl -- $$m out/mf/$$b.json > /dev/null && \
	  python3 tools/meanfield.py out/mf/$$b.json --pair --t=200 --json=out/mf/$${b}_res.json || exit 1; echo; done

# Kernels: simulated time per second under each kernel and under auto
KBMODELS = models/rps.pl models/cavern_tiny.pl models/cavern_large.pl models/foodweb/web.pl \
  models/settle/settle.pl models/runtumble.pl models/world/geology_alone.pl models/bench/fire.pl
kernel-bench:
	@mkdir -p out/kb bench
	@for m in $(KBMODELS); do swipl rdc.pl -- $$m out/kb/$$(basename $$m .pl) > /dev/null || exit 1; done
	node tools/kernel_bench.mjs $(foreach m,$(KBMODELS),out/kb/$(basename $(notdir $(m)))) --secs=3 --json=bench/kernels.json

.PHONY: web-check all test bench perf clean viewer fuzz spectrum foodweb scrn scrn-examples meanfield kernel-bench latest-keys-pipeline
