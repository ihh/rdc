% Run from the project root:  swipl -g run_tests -t halt tests/test_compiler.pl
:- use_module('../lib/rd_load').
:- use_module('../lib/rd_type').
:- use_module('../lib/rd_ref').
:- use_module('../lib/rd_analyze').
:- use_module('../lib/rd_unfold').
:- use_module('../lib/rd_check').
:- use_module('../lib/rd_codegen').
:- use_module('../lib/rd_dir').
:- use_module('../lib/rd_texpr').
:- use_module(library(plunit)).

compile(File, M, IR, Log) :-
    load_model(File, [inference_limit(2_000_000)], M),
    infer_cell_type(M, CT),
    model_ir(M, CT, [], IR, Log).

exhaustive_ok(File) :-
    compile(File, M, IR, _),
    check_ir_exhaustive(M, IR, report(_, Bad)),
    assertion(Bad == []).

rejects(File, Kind) :-
    catch((compile(File, _, IR, _), ir_wasm(IR, _, _), Got = compiled),
          rd(Got0, _), Got = Got0),
    assertion(Got == Kind).

:- begin_tests(semantics).

% a state wider than a word: two words, no field straddling one, and the IR
% agrees with the reference
test(state_wider_than_a_word, [nondet]) :-
    load_model('models/test/wide_fields.pl', [inference_limit(2_000_000)], M),
    infer_cell_type(M, CT0), model_ir(M, CT0, [wide(true)], IR, _),
    IR = ir(CT, _, _, _, _), ct_words(CT, K), assertion(K == 2),
    CT = ct(_, TagW, Alts),
    forall(( member(alt(_, Fs, _), Alts), member(fld(_, O, FT), Fs) ),
           ( field_type_width(FT, W), A is TagW + O, assertion(A // 64 =:= (A + W - 1) // 64) )),
    check_ir_sampled(M, IR, 100, report(_, Bad)), assertion(Bad == []),
    ir_wasm(IR, _, Meta), assertion(Meta.cell_words == 2).

test(set_semantics_within_clause_additive_across) :-
    compile('models/test/set_semantics.pl', M, IR, _),
    ref_channels(M, x, y, Ch1), assertion(Ch1 == [(y-x)-0.1]),
    ref_channels(M, y, x, Ch2), Ch2 = [(x-y)-R], assertion(abs(R-0.3) < 1e-12),
    check_ir_exhaustive(M, IR, report(_, Bad)), assertion(Bad == []).

test(distinct_rates_within_a_clause_add) :-
    compile('models/test/distinct_rates.pl', M, IR, _),
    ref_channels(M, a, a, Ch), Ch = [(b-a)-R], assertion(abs(R-0.3) < 1e-12),
    check_ir_exhaustive(M, IR, report(_, Bad)), assertion(Bad == []).

test(unfolding_refused_when_branches_overlap) :-
    compile('models/test/overlapping_helper.pl', M, IR, Log),
    assertion(\+ memberchk(unfolded(_,_,step/2,_,_,_), Log)),
    ref_channels(M, c(1), c(0), Ch), assertion(Ch == [(c(2)-c(0))-1.0]),
    check_ir_exhaustive(M, IR, report(_, Bad)), assertion(Bad == []).

test(negated_helper_unfolded_over_the_type) :-
    compile('models/test/negation_unfold.pl', M, IR, Log),
    assertion(memberchk(unfolded(_,_,not(blocked/1),2,_,_), Log)),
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

test(world_vocabulary_side) :-
    load_world(side, [], world(side, 4, _, facts(Fs, Ex, periodic))),
    assertion(Ex == [is_up/1, is_down/1, is_level/1, is_mirror/2]),
    assertion(memberchk(is_down(1), Fs)), assertion(memberchk(is_up(3), Fs)),
    assertion(memberchk(is_mirror(0, 2), Fs)),
    assertion(\+ memberchk(is_next_dir(_, _), Fs)).

test(world_vocabulary_compass) :-
    load_world(compass, [], world(compass, 8, _, facts(Fs, _, _))),
    assertion(memberchk(compass(6, north), Fs)), assertion(memberchk(is_opposite(2, 6), Fs)).

test(world_declared_in_model) :-
    load_model('models/test/world_hex.pl', [], M), model_world(M, world(hex, 6, _, facts(_, _, sheared(2)))).

test(species_desugar) :-
    compile('models/sand.pl', M, _, _),
    ref_cells(M, Cells), assertion(Cells == [empty, sand, stone]).

test(direction_in_r6) :-
    % sand falls at 3 and slides at 0.5 a unit, and never rises
    compile('models/sand.pl', M, _, _),
    findall(D-R, ( between(0, 3, D), model_direction(M, D, Md), ref_channels(Md, sand, empty, Chs),
                   ( member((empty-sand)-R, Chs) -> true ; R = 0 ) ), DRs),
    assertion(DRs == [0-0.5, 1-3.0, 2-0.5, 3-0]).

test(time_rates_match_reference_at_several_times) :-
    forall(member(F, ['models/test/seasonal.pl', 'models/test/timed_mix.pl']),
           ( compile(F, M, IR, _),
             forall(member(T, [0.0, 0.7, 2.5, 9.1]),
                    ( nb_setval(rd_time, T), check_ir_exhaustive(M, IR, report(_, Bad)), assertion(Bad == []) )) )),
    nb_setval(rd_time, 0.0).

test(piecewise_linear_recognized) :-
    % the daily.pl night pulse, day 10: 1 at midnight, 0 from 2.5 to 7.5
    F = acos(cos(2*pi*'$t'/10))/pi,
    texpr_pl(max(0, 1 - 2*F), P, Ks), assertion(abs(P - 10) < 1e-12),
    pairs_keys_values(Ks, Xs, Vs), assertion(maplist([X,Y]>>(abs(X-Y) < 1e-9), Xs, [0, 2.5, 7.5])),
    assertion(maplist([X,Y]>>(abs(X-Y) < 1e-12), Vs, [1, 0, 0])),
    % the four pulses sum to the constant 1
    G = acos(cos(2*pi*('$t'/10 - 6/24)))/pi,
    texpr_pl(max(0, 1-2*F) + max(0, 2*F-1) + max(0, 1-2*G) + max(0, 2*G-1), _, [_-One]),
    assertion(abs(One - 1) < 1e-12),
    % a crossing between knots becomes a knot
    texpr_pl(max(0.3, 1 - 2*F), _, Ks2), length(Ks2, 3),
    % products of time-dependent factors and sin/cos are not piecewise linear
    assertion(\+ texpr_pl(F*F, _, _)), assertion(\+ texpr_pl(1 + sin('$t'), _, _)).

test(time_rate_bound_is_static_rate) :-
    compile('models/test/seasonal.pl', _, ir(_,_,_,Bound,_), _), assertion(abs(Bound - 0.6) < 1e-12).

% the reaction syntax (A + B => C + D @ R :- Body) means the r forms
test(arrow_syntax_is_the_r_forms) :-
    compile('models/test/arrow.pl', _, IR1, _), compile('models/test/arrow_ref.pl', _, IR2, _),
    ir_wasm(IR1, W1, _), ir_wasm(IR2, W2, _), assertion(W1 == W2).
test(arrow_chain_with_neighbor) :-
    compile('models/test/arrow_chain.pl', _, IR1, _), compile('models/test/chain.pl', _, IR2, _),
    ir_wasm(IR1, W1, _), ir_wasm(IR2, W2, _), assertion(W1 == W2).

% derived keys (lib/rd_derived.pl): a sum of one-field lookups compared or
% used in arithmetic is keyed on; a sum that is an output, or a lookup that
% fails for some value, keeps the raw keys; each clause agrees with the
% reference either way, and none is keyed on a sum with --no-derived
derived_roots(IR, Rs) :-
    IR = ir(_, _, Cases, _, _),
    findall(R, ( member(case(_, I, _, _, KCs, _, _, _), Cases), memberchk(kd(_, _, _), KCs),
                 rd_analyze:clause_root(I, R) ), Rs0), sort(Rs0, Rs).
test(derived_keys_where_they_apply) :-
    once(compile('models/test/derived_edges.pl', M, IR, _)),
    derived_roots(IR, Rs), assertion(Rs == [1, 4]),
    check_ir_exhaustive(M, IR, report(_, Bad)), assertion(Bad == []),
    load_model('models/test/derived_edges.pl', [], M2), infer_cell_type(M2, CT2),
    once(model_ir(M2, CT2, [derived(false)], IR2, _)),
    derived_roots(IR2, Rs2), assertion(Rs2 == []),
    check_ir_exhaustive(M2, IR2, report(_, Bad2)), assertion(Bad2 == []).

:- end_tests(semantics).

% The pair program's IR (lib/rd_ir.pl): its lowering and its interval
% analysis. (Every bundled model's module is byte-identical to the code
% generator's before the IR, and M is computed from it on every compile;
% `rdc.pl --ir-check` checks the clock bounds key by key, make test.)
:- begin_tests(pair_ir).

test(lower_unit) :-
    nb_setval(rd_words, 1),
    rd_ir:ir_lower([unit(none, attempt, [guard(a, 3, 1), key(op(i32_add, [c(i32, 2), field(b, 4, 2, i32)]), below(5)), exit])], Is),
    assertion(Is == [block([ local_get(0), i64_const(3), i64_and, i64_const(1), i64_ne, br_if(0),
                             i32_const(2), local_get(1), i64_const(4), i64_shr_u, i64_const(3), i64_and, i32_wrap_i64, i32_add,
                             local_tee(3), i32_const(5), i32_ge_u, br_if(0), local_get(3), local_set(3),
                             br(0) ])]).

test(lower_walk_draw) :-
    rd_ir:ir_lower([walk(24, 3, [draw(ent(f64, 0), [ret(c(i32, 1))])])], Is),
    assertion(Is == [loop([ local_get(4), local_get(5), i32_ge_u, br_if(1),
                            local_get(2), local_get(4), f64_load(0), f64_sub, local_tee(2), f64_const(0.0), f64_lt,
                            if([i32_const(1), return]),
                            local_get(4), i32_const(24), i32_add, local_set(4), br(0) ])]).

% a field with some bits known: the values its unknown bits allow
test(abstract_field) :-
    rd_ir:abs_expr(field(a, 2, 3, i32), in(w(0b01000, 0b01000), w(0, 0)), V),
    assertion(V == [2, 3, 6, 7]),
    rd_ir:abs_expr(field(a, 2, 3, i32), in(w(0b11100, 0b10100), w(0, 0)), V1),
    assertion(V1 == [5]).

% a class map over a field: the classes of the codes; a code past the
% field's radix is no legal state's
test(abstract_class_map) :-
    In = in(w(0, 0), w(0, 0)),
    rd_ir:abs_expr(tload(cmap(0, 1, [0, 1, 0]), ranged(3, field(a, 0, 2, i32))), In, V),
    assertion(V == [0, 1]),
    rd_ir:abs_expr(op(i32_add, [op(i32_mul, [ranged(3, field(a, 0, 2, i32)), c(i32, 4)]), field(b, 0, 2, i32)]), In, K),
    length(K, NK), assertion(NK == 12).

% the hazard of a program: the largest row total over the keys a unit can
% read, summed over the units, the largest over the switch's arms
test(hazard) :-
    rd_ir:ir_bounds_reset,
    U1 = pu(u(t(0,0,0,0), [], 4, [0-[o(0.5,0,0,0)], 1-[o(1.0,0,0,0), o(0.25,0,0,0)], 3-[o(2.0,0,0,0)]], [[]], []), 1000, 0, 0, 24, 2),
    U2 = pu(u(t(0,0,0,0), [], 1, [0-[o(0.125,0,0,0)]], [[]], []), 2000, 0, 0, 24, 1),
    Key = key(field(a, 0, 2, i32), none),
    P = [ switch(field(b, 0, 1, i32), [0, 1], 2,
                 [ [unit(U1, attempt, [Key, row(1000), walk(24, 2, [])]), unit(U2, attempt, [key(c(i32, 0), none), row(2000), walk(24, 1, [])])],
                   [unit(U2, attempt, [guard(a, 4, 4), key(c(i32, 0), none), row(2000), walk(24, 1, [])])] ]) ],
    rd_ir:ir_hazard(P, w(0, 0), w(0, 0), plain, H), assertion(H =:= 2.125),
    rd_ir:ir_hazard(P, w(3, 1), w(0, 0), plain, H1), assertion(H1 =:= 1.375),
    rd_ir:ir_hazard(P, w(3, 2), w(1, 0), plain, H2), assertion(H2 =:= 0.125),
    rd_ir:ir_hazard(P, w(4, 0), w(1, 1), plain, H3), assertion(H3 =:= 0.0).

% units of code: the largest sum over the inputs of the bounds of the units
% whose guards can pass together (b's low bits 0 and 1 exclude each other;
% an unguarded unit goes with either)
test(code_units_agree) :-
    nb_setval(rd_clique_budget, 4096),
    rd_ir:agree_max([t(0,0,7,0)-1.0, t(0,0,7,1)-2.0, t(0,0,0,0)-0.5], H), assertion(H =:= 2.5),
    rd_ir:agree_max([t(1,1,0,0)-1.0, t(0,0,1,1)-2.0], H2), assertion(H2 =:= 3.0).

% the code lowering's choice: forced by line, by option, or table
test(lower_mode) :-
    rd_lower:lower_mode([lower_lines('12,40')], 40, M1), assertion(M1 == code),
    rd_lower:lower_mode([lower(auto)], 7, M2), assertion(M2 == auto),
    rd_lower:lower_mode([], 7, M3), assertion(M3 == (table)).

:- end_tests(pair_ir).

:- begin_tests(rejections).

test(arrow_no_rate)        :- rejects('models/test/reject_arrow_no_rate.pl', reaction_without_rate).
test(arrow_rate_twice)     :- rejects('models/test/reject_arrow_rate_twice.pl', rate_given_twice).
test(arrow_shape)          :- rejects('models/test/reject_arrow_reaction_shape.pl', reaction_shape).
test(arrow_site_dir)       :- rejects('models/test/reject_arrow_site_dir.pl', qualifier_not_allowed).
test(arrow_pair_tally)     :- rejects('models/test/reject_arrow_pair_tally.pl', qualifier_not_allowed).
test(arrow_site_carry)     :- rejects('models/test/reject_arrow_site_carry.pl', qualifier_not_allowed).
test(release_without_bonds) :- rejects('models/test/reject_release_without_bonds.pl', release_without_bonds).
test(arrow_site_release)   :- rejects('models/test/reject_arrow_site_release_neighbor.pl', qualifier_not_allowed).

test(unbound_output)      :- rejects('models/test/reject_unbound_output.pl', unbound_output).
test(illegal_output)      :- rejects('models/test/reject_illegal_output.pl', illegal_output_state).
test(redefines_builtin)   :- rejects('models/test/reject_builtin.pl', redefines_builtin).
test(basis_nonlinear)     :- rejects('models/test/reject_basis_nonlinear.pl', basis_not_linear).
test(basis_defined)       :- rejects('models/test/reject_basis_defined.pl', reserved_predicate).
test(negative_rate)       :- rejects('models/test/reject_negative_rate.pl', rate_not_finite_nonnegative).
test(infinite_cells)      :- rejects('models/test/reject_infinite_cells.pl', compile_budget_exceeded).
test(directive)           :- rejects('models/test/reject_directive.pl', directive_not_allowed).
test(impure_builtin)      :- rejects('models/test/reject_impure.pl', predicate_not_allowed).
test(unstratified)        :- rejects('models/test/reject_unstratified.pl', unstratified_negation).
test(table_budget)        :- rejects('models/test/reject_table_budget.pl', case_table_over_budget).
test(overlapping_cells)   :- rejects('models/test/reject_overlapping_cells.pl', overlapping_cell_clauses).
test(unconstrained_cell)  :- rejects('models/test/reject_unconstrained_cell.pl', unconstrained_cell_variable).
test(state_too_wide)      :-
    load_model('models/test/wide_fields.pl', [], M), infer_cell_type(M, CT),
    catch((model_ir(M, CT, [], _, _), Got = compiled), rd(Got0, _), Got = Got0),
    assertion(Got == state_encoding_too_wide).

test(unexported_world_predicate) :- rejects('models/test/reject_unexported.pl', predicate_not_allowed).
test(world_predicate_redefined)   :- rejects('models/test/reject_world_redefined.pl', redefines_world_predicate).
test(world_mismatch, [throws(rd(world_mismatch, _))]) :-
    load_model('models/test/world_hex.pl', [world(vn)], _).

test(time_in_guard)        :- rejects('models/test/reject_time_guard.pl', time_used_outside_rate).
test(time_rate_unbounded)  :- rejects('models/test/reject_time_unbounded.pl', time_rate_unbounded).
test(time_rate_negative)   :- rejects('models/test/reject_time_negative.pl', time_rate_may_be_negative).
test(dir_3_removed)        :- rejects('models/test/reject_dir3.pl', direction_weights_removed).
test(time_in_output)       :- rejects('models/test/reject_time_output.pl', time_in_output).

:- end_tests(rejections).
