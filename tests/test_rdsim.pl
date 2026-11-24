% Run from the project root:  swipl -g run_tests -t halt tests/test_rdsim.pl
%
% Quick checks of the pure Prolog simulator. The statistical tests use fixed
% seeds and a threshold of 4 standard deviations, so they are deterministic on
% a given SWI-Prolog version.
:- use_module('../rdsim').
:- use_module('../lib/rd_load').
:- use_module('../lib/rd_ref').
:- use_module(library(plunit)).
:- use_module(library(assoc)).
:- use_module(library(lists)).

:- begin_tests(rdsim).

% The table holds what the reference generator says, for every ordered pair.
test(table_matches_reference) :-
    File = 'models/rps.pl',
    rdsim_load(File, 4, Sim),
    load_model(File, [], Model),
    rdsim_states(Sim, States),
    forall(( member(A, States), member(B, States) ),
           ( ref_channels(Model, A, B, Want),
             rdsim_channels(Sim, A, B, Got),
             assertion(Got == Want) )).

test(bound_is_largest_pair_total) :-
    rdsim_load('models/rps.pl', 4, Sim),
    rdsim_bound(Sim, M),
    assertion(abs(M - 1.37) < 1.0e-12).

% Guards the seeding workaround: nearby small seeds must give distinct streams.
test(nearby_seeds_differ) :-
    findall(X, ( between(0, 99, S), rdsim_seed(S), X is random_float ), Xs),
    sort(Xs, Distinct),
    length(Distinct, 100).

test(same_seed_same_run) :-
    rdsim_load('models/rps.pl', 8, Sim),
    run_counts(Sim, 42, C1),
    run_counts(Sim, 42, C2),
    run_counts(Sim, 43, C3),
    assertion(C1 == C2),
    assertion(C1 \== C3).

test(sites_conserved) :-
    rdsim_load('models/rps.pl', 8, Sim),
    run_counts(Sim, 7, Counts),
    sum_list(Counts, 64).

% Each site decays independently at hazard 0.3 k = 1.2.
test(decay_matches_closed_form) :-
    rdsim_seed(11),
    N = 48, T = 0.5,
    rdsim_load('models/decay.pl', N, Sim),
    rdsim_init(Sim, G0),
    rdsim_run(Sim, 0, T, G0, G, _, _),
    rdsim_counts(Sim, G, [A, _]),
    P is exp(-1.2 * T),
    Cells is N * N,
    Z is (A / Cells - P) / sqrt(P * (1 - P) / Cells),
    assertion(abs(Z) < 4).

% A state with all direction weights zero never initiates.
test(mute_state_never_acts) :-
    rdsim_seed(5),
    rdsim_load('models/test/mute_dir.pl', 8, Sim),
    rdsim_init(Sim, G0),
    rdsim_counts(Sim, G0, [A0|_]),
    rdsim_run(Sim, 0, 3, G0, G, _, _),
    rdsim_counts(Sim, G, [A1|_]),
    assertion(A0 == A1).

% One biased walker on an empty board: weight 3 east and 1 elsewhere, so it
% steps east at rate 4 * 3/6 = 2 and west at 4 * 1/6, and its mean x
% displacement at time T is (2 - 2/3) T with variance (2 + 2/3) T.
test(direction_weights_bias_walker) :-
    rdsim_seed(3),
    N = 9, Centre = 40, T = 0.5, Reps = 300,
    rdsim_load('models/test/walker.pl', N, Sim),
    Cells is N * N,
    findall(S, ( between(1, Cells, I), ( I =:= Centre + 1 -> S = w ; S = e ) ), Terms),
    rdsim_grid(Sim, Terms, G0),
    findall(DX, ( between(1, Reps, _),
                  rdsim_run(Sim, 0, T, G0, G, _, _),
                  walker_dx(Sim, G, N, Centre, DX) ), DXs),
    sum_list(DXs, Sum),
    Mean is Sum / Reps,
    Want is (2 - 2 / 3) * T,
    SE is sqrt((2 + 2 / 3) * T / Reps),
    assertion(abs(Mean - Want) < 4 * SE).

test(rejects_clock, [throws(rd(unsupported_clock, _))]) :-
    rdsim_load('models/test/decay_clock.pl', 4, _).
test(rejects_time, [throws(rd(unsupported_time_dependent_rate, _))]) :-
    rdsim_load('models/test/seasonal.pl', 4, _).
test(rejects_time_basis, [throws(rd(unsupported_time_dependent_rate, _))]) :-
    rdsim_load('models/test/basis_decay.pl', 4, _).
test(rejects_sheared_world, [throws(rd(unsupported_sheared_world, _))]) :-
    rdsim_load('models/test/world_hex.pl', 4, _).
test(rejects_small_grid, [throws(rd(grid_too_small, _))]) :-
    rdsim_load('models/decay.pl', 2, _).

:- end_tests(rdsim).

run_counts(Sim, Seed, Counts) :-
    rdsim_seed(Seed),
    rdsim_init(Sim, G0),
    rdsim_run(Sim, 0, 1.0, G0, G, _, _),
    rdsim_counts(Sim, G, Counts).

% The walker's x displacement from the centre column, wrapped to -4..4.
walker_dx(Sim, Grid, N, Centre, DX) :-
    rdsim_states(Sim, States),
    nth1(W, States, w),
    assoc_site(Grid, W, Site),
    DX0 is (Site mod N) - (Centre mod N),
    DX is ((DX0 + 4) mod N) - 4.

assoc_site(Grid, State, Site) :-
    assoc_to_list(Grid, Pairs),
    memberchk(Site-State, Pairs).
