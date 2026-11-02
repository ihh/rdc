% Run from the project root:  swipl -g run_tests -t halt tests/test_compiler.pl
:- use_module('../lib/rd_load').
:- use_module('../lib/rd_type').
:- use_module('../lib/rd_ref').
:- use_module('../lib/rd_analyze').
:- use_module('../lib/rd_unfold').
:- use_module('../lib/rd_check').
:- use_module('../lib/rd_codegen').
:- use_module(library(plunit)).

compile(File, M, IR, Log) :-
    load_model(File, [inference_limit(2_000_000)], M),
    infer_cell_type(M, CT),
    unfold_reactions(M, [], CT, RCs, Log),
    analyze_clauses(M, [], RCs, IR).

exhaustive_ok(File) :-
    compile(File, M, IR, _),
    check_ir_exhaustive(M, IR, report(_, Bad)),
    assertion(Bad == []).

rejects(File, Kind) :-
    catch((compile(File, _, IR, _), ir_wasm(IR, _, _), Got = compiled),
          rd(Got0, _), Got = Got0),
    assertion(Got == Kind).

:- begin_tests(semantics).

test(set_semantics_within_clause_additive_across) :-
    compile('models/test/set_semantics.pl', M, IR, _),
    ref_channels(M, x, y, Ch1), assertion(Ch1 == [(y-x)-0.1]),
    ref_channels(M, y, x, Ch2), Ch2 = [(x-y)-R], assertion(abs(R-0.3) < 1e-12),
    check_ir_exhaustive(M, IR, report(_, Bad)), assertion(Bad == []).

test(unfolding_refused_when_branches_overlap) :-
    compile('models/test/overlapping_helper.pl', M, IR, Log),
    assertion(\+ memberchk(unfolded(_,_,step/2,_,_,_), Log)),
    ref_channels(M, c(1), c(0), Ch), assertion(Ch == [(c(2)-c(0))-1.0]),
    check_ir_exhaustive(M, IR, report(_, Bad)), assertion(Bad == []).

test(unfolding_accepted_when_branches_disjoint) :-
    compile('models/cavern_tiny.pl', _, _, Log),
    assertion(memberchk(unfolded(_,_,rate/2,1,_,_), Log)).

test(tabled_recursion_in_guard) :-
    compile('models/test/recursion.pl', M, IR, _),
    ref_channels(M, at(e), at(e), Ch), assertion(Ch == [(at(d)-at(e))-0.5]),
    ref_channels(M, at(a), at(a), Ch2), length(Ch2, 3),   % b, c, d
    check_ir_exhaustive(M, IR, report(_, Bad)), assertion(Bad == []).

test(copy_demoted_when_types_differ) :-
    compile('models/test/demotion.pl', M, ir(_,_,Cases,_,_), _),
    assertion(( member(case(_,_,_,_,_,_,_,info(_,_,Dem)), Cases), Dem \== [] )),
    exhaustive_ok('models/test/demotion.pl'), _ = M.

test(stratified_negation) :-
    exhaustive_ok('models/test/negation.pl').

test(rps_exhaustive) :- exhaustive_ok('models/rps.pl').
test(decay_exhaustive) :- exhaustive_ok('models/decay.pl').
test(cavern_tiny_exhaustive) :- exhaustive_ok('models/cavern_tiny.pl').

test(cavern_large_sampled) :-
    compile('models/cavern_large.pl', M, IR, _),
    check_ir_sampled(M, IR, 500, report(_, Bad)), assertion(Bad == []).

test(bound_is_exact_for_rps) :-
    compile('models/rps.pl', M, ir(_,_,_,Bound,_), _),
    exact_bound(M, E), assertion(abs(Bound - E) < 1e-12).

test(bound_is_valid_cavern_tiny) :-
    compile('models/cavern_tiny.pl', M, ir(_,_,_,Bound,_), _),
    exact_bound(M, E), assertion(Bound >= E - 1e-12).

test(copy_through_not_tabulated) :-
    % Tribe and profession are never read by movement: key is energy only.
    compile('models/cavern_large.pl', _, ir(_,_,Cases,_,_), _),
    assertion(( member(case(_,'3.3',_,_,KCs,_,_,info(_,['E'],_)), Cases), length(KCs, 1) )).

test(diffusion_unfolded_per_channel) :-
    compile('models/cavern_large.pl', _, ir(_,_,_,_,stats(_,Entries,_)), Log),
    assertion(memberchk(unfolded(8,_,diffuse/4,3,_,_), Log)),
    assertion(Entries < 2000).

test(encode_decode_roundtrip) :-
    load_model('models/cavern_tiny.pl', [], M), infer_cell_type(M, CT),
    ref_cells(M, Cells), ct_count(CT, N), length(Cells, N),
    forall(member(C, Cells), (encode(CT, C, K), decode(CT, K, C2), C2 == C)).

test(type_product_not_enumerated) :-
    % 263,680 states; inference must not enumerate them (it splits the cell/1
    % body into independent components).
    load_model('models/cavern_large.pl', [inference_limit(200_000)], M),
    infer_cell_type(M, CT), ct_count(CT, 263680).

:- end_tests(semantics).

:- begin_tests(rejections).

test(unbound_output)      :- rejects('models/test/reject_unbound_output.pl', unbound_output).
test(illegal_output)      :- rejects('models/test/reject_illegal_output.pl', illegal_output_state).
test(nonfunctional_rate)  :- rejects('models/test/reject_nonfunctional_rate.pl', nonfunctional_rate).
test(negative_rate)       :- rejects('models/test/reject_negative_rate.pl', rate_not_finite_nonnegative).
test(infinite_cells)      :- rejects('models/test/reject_infinite_cells.pl', compile_budget_exceeded).
test(directive)           :- rejects('models/test/reject_directive.pl', directive_not_allowed).
test(impure_builtin)      :- rejects('models/test/reject_impure.pl', predicate_not_allowed).
test(unstratified)        :- rejects('models/test/reject_unstratified.pl', unstratified_negation).
test(table_budget)        :- rejects('models/test/reject_table_budget.pl', case_table_over_budget).
test(overlapping_cells)   :- rejects('models/test/reject_overlapping_cells.pl', overlapping_cell_clauses).
test(unconstrained_cell)  :- rejects('models/test/reject_unconstrained_cell.pl', unconstrained_cell_variable).
test(state_too_wide)      :- rejects('models/test/reject_too_wide.pl', state_encoding_too_wide).

:- end_tests(rejections).
