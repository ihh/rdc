:- module(rd_lower, [ lower_case/8,        % +Model, +Opts, +CT, +KeyRecs, +PassRecs, +Clause, +Where, -Result
                      lower_mode/3,         % +Opts, +Line, -Mode (table | code | auto)
                      sym_truth/4,          % +Model, +KeyRecs, +Body, -Truth (true | false | unknown)
                      sym_paths/4,          % +Model, +KeyRecs, +Outs-Body, -Paths-Leaves
                      code_key_bounds/4     % +Leaves, +Arms, +NV, -Bounds (one per key value)
                    ]).

/** <module> The code lowering: a clause body as code of the pair program.

The table lowering runs a clause body for every tuple of its key fields
and stores the outcomes. The code lowering runs it once, with the key
fields symbolic, each an attributed variable:

  s(E, Set)    a field of integers: E its value (an i32 expression of the
               pair program, lib/rd_ir.pl), Set the values it can take;
  e(E, Pairs)  any other field of at most 65,536 codes: E its code, Pairs
               the codes it can have, each with its value (a ground term);
  f(E, Lo, Hi) a double computed from them, in [Lo, Hi].

Joint fields and fields with more codes are split: their codes are the key
of a switch, and each arm holds the paths of one combination. The body is
interpreted goal by goal (sx/2):

  - X is E with symbolic operands gives a symbolic X: an integer expression
    with its value set (every combination of the operands' values), or a
    double with its interval; a subexpression with a transcendental
    function is tabulated over its operands' values, so the stored doubles
    are Prolog's;
  - a comparison the value sets do not decide branches: the path continues
    with the condition and with its negation;
  - unifying a symbolic value with a constant adds the equality to the path
    (the attributes' hooks); with a pattern, a guard on the codes that match
    it, and each variable of the pattern becomes a function of the code;
  - a model predicate called with symbolic arguments is a leaf function
    when it has at most one answer (as a set) for every combination of
    their values: its outputs become table loads (integers, doubles, or
    codes of an enumeration of their own), and a table of flags guards the
    combinations with no answer. The condition of an if-then-else and a
    negated goal become tables of the goal's first answer. Any other call
    is interpreted clause by clause (to a depth of 24), and as a last
    resort its symbolic arguments are split, a path per value.

A path is its steps (registers set, guards), its outputs (the constant bits
and each computed field's code shifted into place) and its rate. Set
semantics within an arm: two paths are proved distinct when a guard of one
contradicts a guard of the other, when their outputs differ in a bit
neither computes, or when their constant rates differ; otherwise the later
path checks at run time that no earlier one gave the same answer. An arm's
bound is the largest sum of its paths' rates over the assignments of the
input expressions they test (arm_bound/2).

A clause is lowered only if every output field's value set lies within its
field's type, every rate is a nonnegative number (no key, idle or time
indicator), no goal carries or releases a bond, no cut, and nothing else
falls outside what the interpreter handles; otherwise it is tabulated.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(ordsets)).
:- use_module(library(aggregate)).
:- use_module(library(pairs)).
:- use_module(library(assoc)).

opt(Opts, Name, Default, V) :- Opt =.. [Name, V], ( memberchk(Opt, Opts) -> true ; V = Default ).

%!  lower_mode(+Opts, +Line, -Mode) is det.
%   --lower=table (the default), code, auto; --lower-lines=L1,L2 forces
%   code on those clauses (by line).
lower_mode(Opts0, Line, Mode) :-
    ( nb_current(rd_lower_opts, LOs) -> append(Opts0, LOs, Opts) ; Opts = Opts0 ),
    (   opt(Opts, lower_lines, none, Ls), Ls \== none, line_listed(Ls, Line) -> Mode = code
    ;   opt(Opts, lower, (table), Mode0), ( memberchk(Mode0, [(table), code, auto]) -> Mode = Mode0 ; Mode = (table) ) ).

line_listed(Ls, Line) :-
    ( atom(Ls) -> atomic_list_concat(As, ',', Ls), maplist([A, N]>>atom_number(A, N), As, Ns) ; integer(Ls) -> Ns = [Ls] ; Ns = Ls ),
    memberchk(Line, Ns).

:- discontiguous attr_unify_hook/2.
:- dynamic leaf/3.        % leaf(Id, Type, Values): the tables made while lowering a case

%!  lower_case(+Model, +Opts, +CT, +KeyRecs, +PassRecs, +Clause, +Where, -Result) is semidet.
%   Result = code(Spec, Stats); fails when the clause is not lowerable,
%   and the caller tabulates it. Spec = cspec(SplitComps, Arms, Leaves, Bound)
%     SplitComps: k(Src, Off, W, Radix, Stride) of the split fields (the
%       switch's key); Arms: Key-[p(Conds, CExpr, DExpr, Rate, Effects,
%       Dedupe)]; Leaves: [leaf(Id, Type, Values)]; Bound: the largest sum
%       of the rates' upper ends over an arm.
lower_case(Model, Opts, CT, KeyRecs, PassRecs, Clause, Where, Result) :-
    catch(( lower_case1(Model, Opts, CT, KeyRecs, PassRecs, Clause, Where, Result) -> true ; lower_fail(failed, Where), fail ),
          lower(E), ( lower_fail(E, Where), fail )).

lower_case1(Model, Opts, CT, KeyRecs, PassRecs, t(PA,PB,PC,PD,PR-TVs,Body,_Names), I-Line-Desc, code(Spec, Stats)) :-
    TVs == [],
    \+ ( sub_term(X, Body), compound(X), functor(X, F, _),
         memberchk(F, ['$rd_carry', '$rd_release', '$rd_site_carry', time, input]) ),
    retractall(leaf(_, _, _)), nb_setval(rd_lower_leaf_n, 0), nb_setval(rd_lower_model, Model),
    ( getenv('RDC_LOWER_DEBUG', _) -> format(user_error, "lowering ~q~n", [I-Line-Desc]) ; true ),
    ( nb_current(rd_lower_opts, LOs) -> append(Opts, LOs, Opts1) ; Opts1 = Opts ),
    model_module(Model, M),
    partition(sym_rec, KeyRecs, SymRecs, SplitRecs),
    % (the split fields: their codes are the switch's key; few values each)
    maplist(split_comp, SplitRecs, SC0), strides(SC0, 1, SplitComps),
    foldl([k(_,_,_,R,_), P0, P1]>>(P1 is P0 * R), SplitComps, 1, KeySpace),
    opt(Opts1, max_lower_arms, 4096, MaxArms), KeySpace =< MaxArms,
    maplist(rd_analyze:pass_value, PassRecs, PVs),
    opt(Opts1, max_lower_paths, 4096, MaxP), nb_setval(rd_lower_npaths, 0),
    ( nb_current(rd_lower_cap, Cap) -> true ; Cap = 8_000_000 ),
    % (the interpretation is bounded: at most MaxP paths (4,096), and Cap
    % inferences (rd_analyze), past which the clause is tabulated)
    catch(call_with_inference_limit(findall(Key-p(Gs, PC1, PD1, PR1, Es, PVs),
                  ( b_setval('$rd_guards', []), b_setval('$rd_nreg', n(0, 0)), b_setval('$rd_depth', 0),
                    split_fields(SplitRecs, SplitComps, 0, Key),
                    maplist(sym_key, SymRecs),
                    with_effects(sx(M, Body), Es),
                    ( ground(Es) -> true ; throw(lower(effect_with_a_symbolic_value)) ),
                    b_getval('$rd_guards', Gs0), reverse(Gs0, Gs1), b_getval('$rd_nreg', NR), Gs = Gs1-NR,
                    plain(PC, PC1), plain(PD, PD1), plain(PR, PR1),
                    nb_getval(rd_lower_npaths, NP0), NP1 is NP0 + 1, nb_setval(rd_lower_npaths, NP1),
                    ( NP1 > MaxP -> throw(lower(too_many_paths)) ; true ) ),
                  Raw), Cap, LimR),
          E, ( lower_fail(E, I-Line-Desc), fail )),
    ( LimR == inference_limit_exceeded -> lower_fail(inference_limit, I-Line-Desc), fail ; true ),
    ( getenv('RDC_LOWER_DEBUG', _) -> forall(member(K1-p(G1-_, C1, D1, R1, _, _), Raw), format(user_error, "path ~w: ~q + ~q @ ~q~n   guards ~q~n", [K1, C1, D1, R1, G1])) ; true ),
    maplist(path_outcome(CT, PassRecs, I-Line-Desc), Raw, Outs0),
    exclude(==(none), Outs0, Outs),
    keysort(Outs, Sorted), group_pairs_by_key(Sorted, Arms0),
    maplist(dedupe_arm, Arms0, Arms),
    findall(leaf(Id, T, Vs), leaf(Id, T, Vs), Leaves),
    maplist(arm_bound_exact(Leaves), Arms, Bs), max_list([0.0|Bs], Bound),
    length(Arms, NA), aggregate_all(sum(N), ( member(_-arm(Ps, _), Arms), length(Ps, N) ), NP),
    aggregate_all(sum(N), ( member(leaf(_, _, Vs1), Leaves), length(Vs1, N) ), NLeaf),
    Spec = cspec(SplitComps, Arms, Leaves, Bound),
    aggregate_all(sum(N), ( member(_-arm(Ps, _), Arms), member(p(St, _, _, _, _, _, _, _), Ps), length(St, N) ), NSteps),
    Stats = lower(paths(NP), arms(NA), key_space(KeySpace), leaf_entries(NLeaf), steps(NSteps)),
    ignore(( PA = PA, PB = PB )).

%!  sym_truth(+Model, +KeyRecs, +Body, -Truth) is det.
%   Body run once with its key fields symbolic (a one-cell question, such
%   as which states a tool may overwrite): true if some path holds with no
%   guard (Body holds for every value of the fields), false if no path
%   holds (for none), unknown otherwise or if the interpreter declines.
sym_truth(Model, KeyRecs, Body, Truth) :-
    model_module(Model, M), nb_setval(rd_lower_model, Model),
    retractall(leaf(_, _, _)), nb_setval(rd_lower_leaf_n, 0),
    (   maplist(sym_rec, KeyRecs),
        catch(findall(Gs, ( b_setval('$rd_guards', []), b_setval('$rd_nreg', n(0, 0)), b_setval('$rd_depth', 0),
                            maplist(sym_key, KeyRecs), with_effects(sx(M, Body), _),
                            b_getval('$rd_guards', Gs) ), Paths),
              _, fail)
    ->  (   Paths == [] -> Truth = false
        ;   memberchk([], Paths) -> Truth = true
        ;   Truth = unknown )
    ;   Truth = unknown ).

%!  sym_paths(+Model, +KeyRecs, +Outs-Body, -Paths-Leaves) is semidet.
%   Body run once with its key fields symbolic: each path as its guards
%   and registers and its outputs Outs (symbolic values as '$sym'(A)), and
%   the leaf tables made (at most 4,096 paths and a million inferences).
sym_paths(Model, KeyRecs, Outs-Body, Paths-Leaves) :-
    model_module(Model, M), nb_setval(rd_lower_model, Model),
    retractall(leaf(_, _, _)), nb_setval(rd_lower_leaf_n, 0),
    maplist(sym_rec, KeyRecs),
    call_with_inference_limit(
        findnsols(4097, Gs-PO, ( b_setval('$rd_guards', []), b_setval('$rd_nreg', n(0, 0)), b_setval('$rd_depth', 0),
                                 maplist(sym_key, KeyRecs), with_effects(sx(M, Body), _),
                                 b_getval('$rd_guards', Gs), plain(Outs, PO) ), Paths0),
        1_000_000, R), !,
    R \== inference_limit_exceeded, length(Paths0, NP), NP =< 4096,
    Paths = Paths0,
    findall(leaf(Id, T, Vs), leaf(Id, T, Vs), Leaves).

lower_fail(E, Where) :-
    ( getenv('RDC_LOWER_DEBUG', _) -> format(user_error, "lower: ~q: ~q~n", [Where, E]) ; true ).

% a field of integers is a symbolic integer; any other field of at most
% 65,536 codes is a symbolic enumerated value, and a larger one a symbolic
% union; a joint field of at most 256 tuples is split, and a larger one is
% a symbolic enumerated value of its tuples
sym_rec(whole(_, _, _, _)).
sym_rec(joint(_, _, _, _, Ts)) :- length(Ts, N), N > 256, N =< 65536.

int_union(ct(_, _, Alts), Vs) :- Alts \== [], maplist([alt(V, [], _), V]>>integer(V), Alts, Vs).

split_comp(whole(_, Src, Off, CT), k(Src, Off, W, R, _)) :- ct_width(CT, W), ct_maxcode(CT, Max), R is Max + 1, R =< 256.
split_comp(joint(_, Src, Off, W, Ts), k(Src, Off, W, R, _)) :- length(Ts, R), R =< 256.

strides([], _, []).
strides([k(S,O,W,R,_)|T], St, [k(S,O,W,R,St)|T2]) :- St2 is St * R, strides(T, St2, T2).

split_fields([], [], K, K).
split_fields([R|Rs], [k(_,_,_,_,St)|Ks], K0, K) :-
    (   R = whole(V, _, _, CT) -> type_member(CT, V, Code)
    ;   R = joint(Hs, _, _, _, Ts) -> nth0(Code, Ts, Hs) ),
    K1 is K0 + Code * St,
    split_fields(Rs, Ks, K1, K).

% a key field made symbolic; a variable the pattern names twice (a field
% of a and one of b, say) is made symbolic once and unified with the
% second field's value, which adds their equality
sym_key(R) :-
    ( R = whole(V, _, _, _) ; R = joint(V, _, _, _, _) ), !,
    (   ( R = whole(_, _, _, _), nonvar(V) ; term_variables(V, Vs), member(X, Vs), attvar(X) )
    ->  R =.. [F, _|As], R1 =.. [F, V1|As], copy_term(V, V1), sym_field(R1), V = V1
    ;   sym_field(R) ).

% an integer field: its value, decoded from its code (contiguous: the code
% plus the smallest value; else a table of the values); a field of more
% than 65,536 codes, a symbolic union (u/3); a joint field, an enumerated
% value of its tuples, each hole a function of its code
sym_field(joint(Hs, Src, Off, W, Ts)) :- !,
    length(Ts, R), findall(C-T, nth0(C, Ts, T), Pairs),
    put_attr(J, rd_lower, e(ranged(R, field(Src, Off, W, i32)), Pairs)),
    J = Hs.
sym_field(whole(V, Src, Off, CT)) :-
    \+ int_union(CT, _), ct_maxcode(CT, Max), Max >= 65536, !,
    put_attr(V, rd_lower, u(Src, Off, CT)).
sym_field(whole(V, Src, Off, CT)) :-
    \+ int_union(CT, _), !,
    ct_width(CT, W), ct_maxcode(CT, Max), R is Max + 1,
    findall(C-X, type_member(CT, X, C), Pairs0), keysort(Pairs0, Pairs),
    put_attr(V, rd_lower, e(ranged(R, field(Src, Off, W, i32)), Pairs)).
sym_field(whole(V, Src, Off, CT)) :-
    int_union(CT, Vs), ct_width(CT, W), length(Vs, R),
    F = ranged(R, field(Src, Off, W, i32)),
    Vs = [Lo|_], last(Vs, Hi),
    (   Hi - Lo + 1 =:= R -> ( Lo =:= 0 -> E = F ; E = op(i32_add, [F, c(i32, Lo)]) )
    ;   new_leaf(i32, Vs, Id), E = tload(ltab(Id, i32), F) ),
    sort(Vs, Set), put_attr(V, rd_lower, s(E, Set)).

new_leaf(Type, Vs, Id) :-
    (   leaf(Id0, Type, Vs) -> Id = Id0
    ;   nb_getval(rd_lower_leaf_n, Id), Id1 is Id + 1, nb_setval(rd_lower_leaf_n, Id1),
        assertz(leaf(Id, Type, Vs)) ).

%% Symbolic values ------------------------------------------------------------
% s(E, Set): an integer; f(E, Lo, Hi): an f64 in [Lo, Hi]

attr_unify_hook(s(E, Set), Y) :-
    (   integer(Y) -> ord_memberchk(Y, Set), add_guard(op(i32_eq, [E, c(i32, Y)]))
    ;   var(Y), get_attr(Y, rd_lower, s(E2, Set2))
    ->  ord_intersection(Set, Set2, S), S \== [], put_attr(Y, rd_lower, s(E2, S)),
        add_guard(op(i32_eq, [E, E2]))
    ;   var(Y), get_attr(Y, rd_lower, f(E2, _, _)) -> add_guard(op(f64_eq, [op(f64_convert_i32_s, [E]), E2]))
    ;   var(Y), get_attr(Y, rd_lower, e(E2, P2))
    ->  ( e_int(E2, P2, VE2, Set2) -> ord_intersection(Set, Set2, S), S \== [], add_guard(op(i32_eq, [E, VE2])) ; throw(lower(enumerated_value_against_a_number)) )
    ;   var(Y) -> put_attr(Y, rd_lower, s(E, Set))
    ;   float(Y) -> Y =:= truncate(Y), I is truncate(Y), ord_memberchk(I, Set), add_guard(op(i32_eq, [E, c(i32, I)]))
    ;   fail ).
attr_unify_hook(f(E, Lo, Hi), Y) :-
    (   number(Y) -> Y >= Lo, Y =< Hi, F is float(Y), add_guard(op(f64_eq, [E, c(f64, F)]))
    ;   var(Y), get_attr(Y, rd_lower, f(E2, _, _)) -> add_guard(op(f64_eq, [E, E2]))
    ;   var(Y), get_attr(Y, rd_lower, s(E2, _)) -> add_guard(op(f64_eq, [E, op(f64_convert_i32_s, [E2])]))
    ;   var(Y), get_attr(Y, rd_lower, e(_, _)) -> throw(lower(enumerated_value_against_a_number))
    ;   var(Y) -> put_attr(Y, rd_lower, f(E, Lo, Hi))
    ;   fail ).

% e(CE, Pairs): an enumerated value, CE its code (an i32 expression) and
% Pairs the codes it can have with their values (ground terms), by code
attr_unify_hook(e(E, Pairs), Y) :-
    (   var(Y), get_attr(Y, rd_lower, e(E2, P2))
    ->  (   P2 == Pairs -> ( E == E2 -> true ; add_guard(op(i32_eq, [E, E2])) )
        ;   % (another enumeration: E's codes mapped to the codes of Y's
            % equal values, -1 where Y has none)
            findall(C-C2, ( member(C-X, Pairs), ( member(C2-X2, P2), X2 == X -> true ; C2 = -1 ) ), Map),
            \+ forall(member(_-C2, Map), C2 =:= -1),
            code_table(Map, -1, Id, Lo), ix_off(E, Lo, Ix),
            add_guard(op(i32_eq, [tload(ltab(Id, i32), Ix), E2])) )
    ;   var(Y), ( get_attr(Y, rd_lower, s(_, _)) ; get_attr(Y, rd_lower, f(_, _, _)) )
    ->  ( e_int(E, Pairs, VE, Set) -> put_attr(Z, rd_lower, s(VE, Set)), Z = Y ; throw(lower(enumerated_value_against_a_number)) )
    ;   var(Y) -> put_attr(Y, rd_lower, e(E, Pairs))
    ;   ground(Y)
    ->  findall(C, ( member(C-X, Pairs), X == Y ), Cs), codes_guard(E, Pairs, Cs)
    ;   % (a pattern: the codes whose values match it, and each of its
        % variables a function of the code)
        term_variables(Y, Vs),
        ( member(V, Vs), attvar(V) -> throw(lower(pattern_with_symbolic_parts)) ; true ),
        findall(C-Vals, ( member(C-X, Pairs), copy_term(Y-Vs, Y1-Vals), subsumes_term(Y1, X), Y1 = X ), CVs),
        pairs_keys(CVs, Cs), codes_guard(E, Pairs, Cs),
        length(Vs, NV), numlist(1, NV, Is),
        maplist(code_function(E, CVs), Is, Vs) ).

% guard: the code is one of Cs (none: the path fails)
codes_guard(E, Pairs, Cs) :-
    Cs \== [], length(Pairs, N), length(Cs, NC),
    (   NC =:= N -> true
    ;   Cs = [C] -> add_guard(op(i32_eq, [E, c(i32, C)]))
    ;   NC =:= N - 1, member(C-_, Pairs), \+ memberchk(C, Cs) -> add_guard(op(i32_ne, [E, c(i32, C)]))
    ;   % (a flag for every code the value can have, so that the index is
        % in the table whatever the code)
        findall(C-F, ( member(C-_, Pairs), ( memberchk(C, Cs) -> F = 1 ; F = 0 ) ), Map), code_table(Map, 0, Id, Lo), ix_off(E, Lo, Ix),
        add_guard(op(i32_ne, [tload(ltab(Id, i32), Ix), c(i32, 0)])) ).

% the I-th variable of a pattern as a function of the code: a constant, a
% symbolic integer (a table of its values) or an enumerated value (a table
% of codes of its own)
code_function(E, CVs, I, V) :-
    findall(C-X, ( member(C-Vals, CVs), nth1(I, Vals, X) ), CXs),
    pairs_values(CXs, Xs), sort(Xs, Set),
    (   Set = [X] -> V = X
    ;   maplist(integer, Set)
    ->  code_table(CXs, 0, Id, Lo), ix_off(E, Lo, Ix), let(i32, tload(ltab(Id, i32), Ix), LE),
        put_attr(V, rd_lower, s(LE, Set))
    ;   findall(K-X, nth0(K, Set, X), Local),
        findall(C-K, ( member(C-X, CXs), nth0(K, Set, X1), X1 == X ), Map),
        code_table(Map, 0, Id, Lo), ix_off(E, Lo, Ix), let(i32, tload(ltab(Id, i32), Ix), LE),
        put_attr(V, rd_lower, e(LE, Local)) ).

% a table over codes from the smallest listed (Lo) to the largest, Default
% where none is listed
code_table(Map, Default, Id, Lo) :-
    pairs_keys(Map, Ks), min_list(Ks, Lo), max_list(Ks, Hi), Span is Hi - Lo + 1,
    ( Span =< 65536 -> true ; throw(lower(table_too_large(Span))) ),
    findall(I-X, ( member(C-X, Map), I is C - Lo ), IMap),
    ios_dense(IMap, Span, Dense), dense_default(Dense, Default, Vals),
    new_leaf(i32, Vals, Id).
dense_default([], _, []).
dense_default([O|Os], D, [X|Xs]) :- ( O == '$none' -> X = D ; X = O ), dense_default(Os, D, Xs).
ix_off(E, 0, E) :- !.
ix_off(E, Lo, op(i32_sub, [E, c(i32, Lo)])).

% an enumerated value whose values are all integers, as a symbolic integer
e_int(E, Pairs, VE, Set) :-
    pairs_values(Pairs, Vs), maplist(integer, Vs), sort(Vs, Set),
    (   forall(member(C-X, Pairs), X - C =:= 0) -> VE = E
    ;   code_table(Pairs, 0, Id, Lo), ix_off(E, Lo, Ix), let(i32, tload(ltab(Id, i32), Ix), VE) ).

% u(Src, Off, CT): a value of a union type CT of more than 65,536 codes, the
% field of input Src at bit Off. Its code is never enumerated: it is
% compared whole (its code against a constant's, or another union's), and
% matched against a pattern by testing its tag, after which each field of
% the alternative is a symbolic value in turn (union_alt/5)
attr_unify_hook(u(Src, Off, CT), Y) :-
    (   var(Y), get_attr(Y, rd_lower, u(S2, O2, CT2))
    ->  (   S2 == Src, O2 == Off -> true
        ;   CT2 =@= CT -> union_code(Src, Off, CT, E1), union_code(S2, O2, CT2, E2), add_guard(op(i64_eq, [E1, E2]))
        ;   throw(lower(union_against_another_type)) )
    ;   var(Y), get_attr(Y, rd_lower, _) -> throw(lower(union_against_a_value))
    ;   var(Y) -> put_attr(Y, rd_lower, u(Src, Off, CT))
    ;   ground(Y)
    ->  once(type_member(CT, Y, C)), union_code(Src, Off, CT, E), add_guard(op(i64_eq, [E, c(i64, C)]))
    ;   % (a pattern: each alternative it can match, its tag tested)
        functor(Y, N, A), CT = ct(_, _, Alts),
        rd_analyze:alt_with_functor(Alts, N, A, 0, I, Alt),
        union_alt(Src, Off, CT, I-Alt, S),
        S = Y ).

% the code of a symbolic union, an i64 expression
union_code(Src, Off, CT, field(Src, Off, W, i64)) :- ct_width(CT, W).

% the I-th alternative of a symbolic union: its tag tested, its skeleton
% with each field a symbolic value (an integer, an enumerated value, or a
% union again)
union_alt(Src, Off, ct(_, TagW, Alts), I-Alt, S) :-
    length(Alts, NA),
    ( TagW > 0 -> add_guard(op(i32_eq, [ranged(NA, field(Src, Off, TagW, i32)), c(i32, I)])) ; true ),
    alt_holes_copy(Alt, S, Fs),
    maplist(union_field(Src, Off, TagW), Fs).
union_field(Src, Off, TagW, fld(Hs, FOff, FT)) :-
    Abs is Off + TagW + FOff,
    (   FT = sub(CT2), Hs = [H] -> sym_field(whole(H, Src, Abs, CT2))
    ;   FT = joint(W, Ts), length(Ts, N), N =< 65536 -> sym_field(joint(Hs, Src, Abs, W, Ts))
    ;   throw(lower(joint_field_too_large)) ).

attribute_goals(_) --> [].

add_guard(C) :- b_getval('$rd_guards', G), b_setval('$rd_guards', [guard(C)|G]).

% a value worth computing once: a register of the path (rr(Type, K)), set
% by a step let(Register, E) in order with the guards
let(_, E, E) :- simple(E), !.
let(T, E, R) :-
    b_getval('$rd_nreg', n(NI, NF)),
    ( T == i32 -> R = rr(i32, NI), NI1 is NI + 1, NF1 = NF ; R = rr(f64, NF), NF1 is NF + 1, NI1 = NI ),
    b_setval('$rd_nreg', n(NI1, NF1)),
    b_getval('$rd_guards', G), b_setval('$rd_guards', [let(R, E)|G]).
simple(c(_, _)).
simple(rr(_, _)).
simple(ranged(_, field(_, _, _, _))).
simple(field(_, _, _, _)).
simple(op(i32_add, [ranged(_, field(_, _, _, _)), c(_, _)])).

is_sym(X) :- attvar(X), get_attr(X, rd_lower, A), ( A = s(_, _) ; A = f(_, _, _) ; A = e(_, _) ; A = u(_, _, _) ), !.
is_enum(X) :- attvar(X), get_attr(X, rd_lower, e(_, _)).
is_union(X) :- attvar(X), get_attr(X, rd_lower, u(_, _, _)).

% a term with each enumerated value whose values are integers replaced by a
% symbolic integer (for arithmetic and comparisons); any other enumerated
% value is not a number
ints_of_enums(T, T1) :-
    term_attvars(T, Vs0), include(is_enum, Vs0, Vs),
    (   Vs == [] -> T1 = T
    ;   maplist([V, V-N]>>( get_attr(V, rd_lower, e(E, P)),
                            ( e_int(E, P, VE, Set) -> put_attr(N, rd_lower, s(VE, Set)) ; throw(lower(enumerated_value_in_arithmetic)) ) ),
                Vs, Sub),
        subst(T, Sub, T1) ).
subst(T, Sub, T1) :- var(T), !, ( member(V-N, Sub), V == T -> T1 = N ; T1 = T ).
subst(T, _, T) :- atomic(T), !.
subst(T, Sub, T1) :- T =.. [F|As], maplist({Sub}/[A, B]>>subst(A, Sub, B), As, Bs), T1 =.. [F|Bs].
has_sym(T) :- term_attvars(T, Vs), member(V, Vs), is_sym(V), !.

% a term with each symbolic value replaced by '$sym'(Attr) (outside the
% interpreter, which findall would otherwise copy with its attributes)
plain(T, P) :- var(T), get_attr(T, rd_lower, A), !, P = '$sym'(A).
plain(T, T) :- var(T), !.
plain(T, T) :- atomic(T), !.
plain(T, P) :- T =.. [F|As], maplist(plain, As, Ps), P =.. [F|Ps].

%% The interpreter --------------------------------------------------------------

sx(_, G) :- var(G), !, throw(lower(unbound_goal)).
sx(_, true) :- !.
sx(_, !) :- !, throw(lower(cut)).            % (a cut in the body: tabulated)
sx(M, (A, B)) :- !, sx(M, A), sx(M, B).
sx(M, (C -> T ; E)) :- !, ite(M, C, T, E).
sx(M, (C *-> T ; E)) :- !, ( has_sym(C) -> throw(lower(soft_cut)) ; ( sx(M, C) *-> sx(M, T) ; sx(M, E) ) ).
sx(M, (A ; B)) :- !, ( sx(M, A) ; sx(M, B) ).
sx(M, (C -> T)) :- !, ite(M, C, T, fail).
sx(M, \+ G) :- !, ( has_sym(G) -> neg(M, G) ; \+ sx(M, G) ).
sx(_, X is E) :- !, sym_is(X, E).
sx(_, G) :- cmp(G, Op, A, B), !, ( has_sym(A-B) -> sym_cmp(Op, A, B) ; call(G) ).
sx(_, X == Y) :- !, ( has_sym(X-Y) -> b_setval('$rd_eq_kind', strict), sym_eq(X, Y, true) ; X == Y ).
sx(_, X \== Y) :- !, ( has_sym(X-Y) -> b_setval('$rd_eq_kind', strict), sym_eq(X, Y, false) ; X \== Y ).
sx(_, X = Y) :- !, X = Y.
sx(_, X \= Y) :- !, ( has_sym(X-Y) -> b_setval('$rd_eq_kind', unify), sym_eq(X, Y, false) ; X \= Y ).
sx(M, G) :- has_sym(G), !, sym_call(M, G).
sx(M, G) :- call(M:G).

cmp(A < B, lt, A, B).
cmp(A > B, gt, A, B).
cmp(A =< B, le, A, B).
cmp(A >= B, ge, A, B).
cmp(A =:= B, eq, A, B).
cmp(A =\= B, ne, A, B).

% if-then-else: a test of symbolic values branches; any other condition
% with symbolic values splits them first
ite(M, C, T, E) :-
    (   \+ has_sym(C) -> ( sx(M, C) -> sx(M, T) ; sx(M, E) )
    ;   test(C) -> ( test_true(C), sx(M, T) ; test_false(C), sx(M, E) )
    ;   cond_table(M, C, first, Tab, Outs)
    ->  % (a goal's first answer for each combination of its arguments:
        % the then branch where it has one, the else branch where not)
        Tab = lt(_, _, IOs, _, NC), length(IOs, NIO),
        (   NIO =:= NC -> leaf_outputs(Tab, Outs), sx(M, T)
        ;   NIO =:= 0 -> sx(M, E)
        ;   cond_args(C, SymArgs),
            ( leaf_flag(Tab, ne), narrow(SymArgs, Tab), leaf_outputs(Tab, Outs), sx(M, T)
            ; leaf_flag(Tab, eq), narrow_not(SymArgs, Tab), sx(M, E) ) )
    ;   split_syms(C), ite(M, C, T, E) ).

neg(M, G) :-
    (   test(G) -> test_false(G)
    ;   cond_table(M, G, first, Tab, _)
    ->  Tab = lt(_, _, IOs, _, NC), length(IOs, NIO),
        ( NIO =:= 0 -> true ; NIO < NC -> leaf_flag(Tab, eq), cond_args(G, SymArgs), narrow_not(SymArgs, Tab) ; fail )
    ;   split_syms(G), \+ sx(M, G) ).

test(G) :- cmp(G, _, _, _), !.
test(_ == _). test(_ \== _). test(_ \= _).
test((A, B)) :- test(A), test(B).

test_true((A, B)) :- !, test_true(A), test_true(B).
test_true(G) :- sx(none, G).
test_false((A, B)) :- !, ( test_false(A) ; test_true(A), test_false(B) ).
test_false(G) :- cmp(G, Op, A, B), !, negate(Op, Op1), ( has_sym(A-B) -> sym_cmp(Op1, A, B) ; G1 =.. [_, A, B], cmp(G2, Op1, A, B), \+ call(G1), call(G2) ).
test_false(X == Y) :- !, sx(none, X \== Y).
test_false(X \== Y) :- !, sx(none, X == Y).
test_false(X \= Y) :- !, sx(none, X = Y).

negate(lt, ge). negate(ge, lt). negate(gt, le). negate(le, gt). negate(eq, ne). negate(ne, eq).

% split every symbolic value in a term: one path per value (the hook adds
% each equality); a float cannot be split
split_syms(T) :-
    term_attvars(T, Vs), include(is_sym, Vs, Ss),
    (   Ss == [] -> true
    ;   maplist(split_sym, Ss) ).
split_sym(V) :-
    (   get_attr(V, rd_lower, u(Src, Off, CT))
    ->  CT = ct(_, _, Alts), nth0(I, Alts, Alt), union_alt(Src, Off, CT, I-Alt, S), del_attr(V, rd_lower), V = S
    ;   get_attr(V, rd_lower, e(_, Pairs)) -> length(Pairs, N), ( N =< 4096 -> true ; throw(lower(split_too_large(N))) ), member(_-X, Pairs), V = X
    ;   get_attr(V, rd_lower, s(_, Set)) -> length(Set, N), ( N =< 4096 -> true ; throw(lower(split_too_large(N))) ), member(X, Set), V = X
    ;   throw(lower(split_float)) ).

% == and \== of symbolic values compare numbers; an atom is never one
sym_eq(X, Y, Pos) :-
    (   is_union(Y), \+ is_union(X) -> union_eq(Y, X, Pos)
    ;   is_union(X) -> union_eq(X, Y, Pos)
    ;   is_enum(Y), \+ is_enum(X) -> enum_eq(Y, X, Pos)
    ;   is_enum(X) -> enum_eq(X, Y, Pos)
    ;   nonvar(X), nonvar(Y), \+ ( compound(X), arith(X) ), \+ ( compound(Y), arith(Y) ),
        \+ ( functor(X, F, N), functor(Y, F, N) )
    ->  % (terms of different functors: never equal, nor unifiable)
        Pos == false
    ;   ( compound(X), \+ arith(X) ; compound(Y), \+ arith(Y) )
    ->  % (terms with symbolic parts: their values split, then compared)
        split_syms(X-Y), b_getval('$rd_eq_kind', K),
        (   K == unify -> X \= Y
        ;   Pos == true -> X == Y
        ;   X \== Y )
    ;   num_eq(X, Y, Pos) ).

% a symbolic union against a ground term or a union of its type: its code
% compared; against anything else, split by its tag and compared field by
% field
union_eq(X, Y, Pos) :-
    get_attr(X, rd_lower, u(Src, Off, CT)), union_code(Src, Off, CT, E),
    ( Pos == true -> Op = i64_eq ; Op = i64_ne ),
    (   ground(Y)
    ->  (   once(type_member(CT, Y, C)) -> add_guard(op(Op, [E, c(i64, C)]))
        ;   Pos == false )
    ;   is_union(Y), get_attr(Y, rd_lower, u(S2, O2, CT2)), CT2 =@= CT
    ->  union_code(S2, O2, CT2, E2), ( E2 == E -> Pos == true ; add_guard(op(Op, [E, E2])) )
    ;   split_sym(X), b_getval('$rd_eq_kind', K),
        (   K == unify -> sx(none, X \= Y)
        ;   Pos == true -> sx(none, X == Y)
        ;   sx(none, X \== Y) ) ).

% an enumerated value against a ground term or another enumerated value
% (Pos true: ==, false: \== or \=)
enum_eq(X, Y, Pos) :-
    get_attr(X, rd_lower, e(E, Pairs)),
    (   ground(Y)
    ->  findall(C, ( member(C-V, Pairs), ( Pos == true -> V == Y ; V \== Y ) ), Cs), codes_guard(E, Pairs, Cs)
    ;   is_enum(Y), get_attr(Y, rd_lower, e(E2, P2)), P2 == Pairs
    ->  ( Pos == true -> add_guard(op(i32_eq, [E, E2])) ; add_guard(op(i32_ne, [E, E2])) )
    ;   is_enum(Y)
    ->  get_attr(Y, rd_lower, e(E2, P2)),
        findall(C-C2, ( member(C-V, Pairs), ( member(C2-V2, P2), V2 == V -> true ; C2 = -1 ) ), Map),
        code_table(Map, -1, Id, Lo), ix_off(E, Lo, Ix),
        ( Pos == true -> Op = i32_eq ; Op = i32_ne ),
        add_guard(op(Op, [tload(ltab(Id, i32), Ix), E2]))
    ;   nonvar(Y), \+ has_sym(Y), \+ ground(Y), b_getval('$rd_eq_kind', strict)
    ->  % (== against a term with variables: a ground value is never equal)
        Pos == false
    ;   Pos == false, nonvar(Y), \+ has_sym(Y)
    ->  % (\= against a pattern: no value unifies with it)
        findall(C, ( member(C-V, Pairs), \+ V \= Y ), Bad), findall(C, ( member(C-_, Pairs), \+ memberchk(C, Bad) ), Cs),
        codes_guard(E, Pairs, Cs)
    ;   throw(lower(comparison_of_enumerated_value(X, Y))) ).

num_eq(X, Y, Pos) :-
    (   ( atom(X) ; atom(Y) ; compound(X), \+ arith(X) ; compound(Y), \+ arith(Y) )
    ->  Pos == false
    ;   ( Pos == true -> sym_cmp(eq, X, Y) ; sym_cmp(ne, X, Y) ) ).
arith(X) :- compound(X), functor(X, F, N), memberchk(F/N, [(+)/2, (-)/2, (*)/2, (/)/2, (//)/2, mod/2, min/2, max/2, abs/1, (-)/1, float/1]).

% a comparison: decided by the value sets, or a branch on the condition
sym_cmp(Op, A0, B0) :-
    ints_of_enums(A0-B0, A-B),
    sym_value(A, EA, TA, DA), sym_value(B, EB, TB, DB),
    dom_range(DA, LoA, HiA), dom_range(DB, LoB, HiB),
    (   always(Op, LoA, HiA, LoB, HiB) -> true
    ;   never(Op, LoA, HiA, LoB, HiB) -> fail
    ;   promote(TA, EA, TB, EB, T, EA1, EB1),
        cmp_op(T, Op, IOp), add_guard(op(IOp, [EA1, EB1])),
        refine(Op, A, B) ).

% (a symbolic integer compared with a constant: its set narrowed)
refine(Op, A, B) :-
    (   var(A), get_attr(A, rd_lower, s(E, S)), integer(B)
    ->  include({Op, B}/[X]>>holds(Op, X, B), S, S1), S1 \== [], put_attr(A, rd_lower, s(E, S1))
    ;   var(B), get_attr(B, rd_lower, s(E, S)), integer(A)
    ->  include({Op, A}/[X]>>holds(Op, A, X), S, S1), S1 \== [], put_attr(B, rd_lower, s(E, S1))
    ;   true ).

holds(lt, X, Y) :- X < Y.
holds(gt, X, Y) :- X > Y.
holds(le, X, Y) :- X =< Y.
holds(ge, X, Y) :- X >= Y.
holds(eq, X, Y) :- X =:= Y.
holds(ne, X, Y) :- X =\= Y.

always(lt, _, HA, LB, _) :- HA < LB.
always(gt, LA, _, _, HB) :- LA > HB.
always(le, _, HA, LB, _) :- HA =< LB.
always(ge, LA, _, _, HB) :- LA >= HB.
always(eq, LA, HA, LB, HB) :- LA =:= HA, LB =:= HB, LA =:= LB.
always(ne, LA, HA, LB, HB) :- ( HA < LB ; LA > HB ).
never(Op, LA, HA, LB, HB) :- negate(Op, Op1), always(Op1, LA, HA, LB, HB).

cmp_op(i32, lt, i32_lt_s). cmp_op(i32, gt, i32_gt_s). cmp_op(i32, le, i32_le_s).
cmp_op(i32, ge, i32_ge_s). cmp_op(i32, eq, i32_eq). cmp_op(i32, ne, i32_ne).
cmp_op(f64, lt, f64_lt). cmp_op(f64, gt, f64_gt). cmp_op(f64, le, f64_le).
cmp_op(f64, ge, f64_ge). cmp_op(f64, eq, f64_eq). cmp_op(f64, ne, f64_ne).

promote(i32, A, i32, B, i32, A, B) :- !.
promote(TA, A, TB, B, f64, A1, B1) :- to_f64(TA, A, A1), to_f64(TB, B, B1).
to_f64(f64, E, E) :- !.
to_f64(i32, c(i32, V), c(f64, F)) :- !, F is float(V).
to_f64(i32, E, op(f64_convert_i32_s, [E])).

dom_range(set(S), Lo, Hi) :- S = [Lo|_], last(S, Hi).
dom_range(range(Lo, Hi), Lo, Hi).

% sym_value(+T, -E, -Type, -Dom): an arithmetic term as an expression, its
% type and its values (set(S) or range(Lo, Hi))
sym_value(T, E, Ty, D) :-
    term_attvars(T, Vs0), include(is_sym, Vs0, Vs),
    (   Vs == [] -> ( catch(V is T, _, throw(lower(not_arithmetic(T)))) -> true ; true ),
        num_const(V, E, Ty, D)
    ;   to_expr(T, E, Ty), dom_of(T, Vs, Ty, D) ).

num_const(V, c(i32, V), i32, set([V])) :- integer(V), !.
num_const(V, c(f64, F), f64, range(F, F)) :- F is float(V).

% the values of an expression: every combination of its operands' values
% (up to 65,536), else its range by intervals
dom_of(T, Vs, Ty, D) :-
    maplist([V, S]>>( get_attr(V, rd_lower, s(_, S)) -> true ; S = float ), Vs, Ss),
    (   \+ memberchk(float, Ss), foldl([S, P0, P1]>>( length(S, N), P1 is P0 * N ), Ss, 1, P), P =< 65536
    ->  findall(X, ( copy_term(Vs-T, Vs1-T1), attvars_plain(Vs1), maplist(member, Vs1, Ss), X is T1 ), Xs),
        (   Ty == i32 -> sort(Xs, S0), D = set(S0)
        ;   min_list(Xs, Lo0), max_list(Xs, Hi0), Lo is float(Lo0), Hi is float(Hi0), D = range(Lo, Hi) )
    ;   interval(T, Lo, Hi), D = range(Lo, Hi) ).

attvars_plain(Vs) :- maplist([V]>>del_attr(V, rd_lower), Vs).

interval(T, Lo, Hi) :- var(T), !,
    (   get_attr(T, rd_lower, s(_, S)) -> S = [Lo|_], last(S, Hi)
    ;   get_attr(T, rd_lower, f(_, Lo, Hi)) ).
interval(T, T, T) :- number(T), !.
interval(A + B, Lo, Hi) :- !, interval(A, L1, H1), interval(B, L2, H2), Lo is L1 + L2, Hi is H1 + H2.
interval(A - B, Lo, Hi) :- !, interval(A, L1, H1), interval(B, L2, H2), Lo is L1 - H2, Hi is H1 - L2.
interval(-A, Lo, Hi) :- !, interval(A, L1, H1), Lo is -H1, Hi is -L1.
interval(A * B, Lo, Hi) :- !, interval(A, L1, H1), interval(B, L2, H2),
    Ps = [L1*L2, L1*H2, H1*L2, H1*H2], maplist([X, Y]>>(Y is X), Ps, Vs), min_list(Vs, Lo), max_list(Vs, Hi).
interval(min(A, B), Lo, Hi) :- !, interval(A, L1, H1), interval(B, L2, H2), Lo is min(L1, L2), Hi is min(H1, H2).
interval(max(A, B), Lo, Hi) :- !, interval(A, L1, H1), interval(B, L2, H2), Lo is max(L1, L2), Hi is max(H1, H2).
interval(T, _, _) :- throw(lower(no_interval(T))).

% to_expr(+T, -E, -Type): the expression of an arithmetic term
to_expr(T, E, Ty) :- var(T), !,
    (   get_attr(T, rd_lower, s(E, _)) -> Ty = i32
    ;   get_attr(T, rd_lower, f(E, _, _)) -> Ty = f64
    ;   throw(lower(unbound_in_arithmetic)) ).
to_expr(T, c(i32, T), i32) :- integer(T), !.
to_expr(T, c(f64, F), f64) :- number(T), !, F is float(T).
to_expr(T, E, Ty) :- \+ has_sym(T), !, V is T, num_const(V, E, Ty, _).
to_expr(T, E, f64) :- transcendental(T), !, tabulate_expr(T, E).
to_expr(A + B, E, Ty) :- !, binop(add, A, B, E, Ty).
to_expr(A - B, E, Ty) :- !, binop(sub, A, B, E, Ty).
to_expr(A * B, E, Ty) :- !, binop(mul, A, B, E, Ty).
to_expr(A / B, op(f64_div, [EA1, EB1]), f64) :- !,
    to_expr(A, EA, TA), to_expr(B, EB, TB), to_f64(TA, EA, EA1), to_f64(TB, EB, EB1).
to_expr(A // B, op(i32_div_s, [EA, EB]), i32) :- !, to_expr(A, EA, i32), to_expr(B, EB, i32).
to_expr(A mod B, op(i32_rem_s, [EA, EB]), i32) :- !,
    to_expr(A, EA, i32), to_expr(B, EB, i32),
    interval(A, LA, _), interval(B, LB, _), ( LA >= 0, LB > 0 -> true ; throw(lower(mod_of_negative)) ).
to_expr(-A, E, Ty) :- !, to_expr(0 - A, E, Ty).
to_expr(float(A), E, f64) :- !, to_expr(A, E0, T0), to_f64(T0, E0, E).
to_expr(min(A, B), E, Ty) :- !, minmax(lt, A, B, E, Ty).
to_expr(max(A, B), E, Ty) :- !, minmax(gt, A, B, E, Ty).
to_expr(abs(A), E, Ty) :- !, to_expr(A, EA0, Ty), let(Ty, EA0, EA),
    ( Ty == i32 -> E = op(select, [op(i32_sub, [c(i32, 0), EA]), EA, op(i32_lt_s, [EA, c(i32, 0)])]) ; E = op(f64_abs, [EA]) ).
to_expr(T, _, _) :- throw(lower(unsupported_arithmetic(T))).

binop(Op, A, B, op(IOp, [EA1, EB1]), T) :-
    to_expr(A, EA, TA), to_expr(B, EB, TB), promote(TA, EA, TB, EB, T, EA1, EB1),
    atomic_list_concat([T, '_', Op], IOp).

% (Prolog's min and max of two integers, or of two floats)
minmax(Rel, A, B, op(select, [EA2, EB2, op(C, [EA2, EB2])]), T) :-
    to_expr(A, EA, TA), to_expr(B, EB, TB), promote(TA, EA, TB, EB, T, EA1, EB1),
    let(T, EA1, EA2), let(T, EB1, EB2),
    cmp_op(T, Rel, C).

transcendental(T) :- compound(T), functor(T, F, N), memberchk(F/N, [exp/1, log/1, sqrt/1, sin/1, cos/1, (**)/2, (^)/2, atan/1, tan/1, log2/1]), !.
transcendental(T) :- compound(T), T =.. [_|As], member(A, As), compound(A), transcendental(A), !.

% a subexpression with a transcendental function, tabulated over its
% operands' values: index sum_i (v_i - lo_i) * stride_i (up to 4,096
% entries; an index no combination reaches holds 0)
tabulate_expr(T, tload(ltab(Id, f64), Ix)) :-
    term_attvars(T, Vs0), include(is_sym, Vs0, Vs), Vs \== [],
    maplist([V, k(E, Lo, Span, S)]>>( get_attr(V, rd_lower, s(E, S)) -> S = [Lo|_], last(S, Hi), Span is Hi - Lo + 1
                                    ; throw(lower(transcendental_of_float)) ), Vs, Ks),
    foldl([k(_, _, Sp, _), P0, P1]>>(P1 is P0 * Sp), Ks, 1, Size),
    ( Size =< 4096 -> true ; throw(lower(table_too_large(Size))) ),
    expr_values(0, Size, Vs, Ks, T, Vals),
    new_leaf(f64, Vals, Id),
    ix_expr(Ks, 1, Ix).

% (a plain loop: a lambda would copy the term and the keys at every index)
expr_values(I, Size, _, _, _, []) :- I >= Size, !.
expr_values(I, Size, Vs, Ks, T, [X|Xs]) :-
    (   ix_values(Ks, I, Ys), copy_term(Vs-T, Vs1-T1), attvars_plain(Vs1), Vs1 = Ys,
        catch(X0 is T1, _, fail) -> X is float(X0) ; X = 0.0 ),
    I1 is I + 1, expr_values(I1, Size, Vs, Ks, T, Xs).
ix_values([], _, []).
ix_values([k(_, Lo, Sp, S)|Ks], I, [V|Vs]) :- D is I mod Sp, V is Lo + D, ord_memberchk(V, S), I1 is I // Sp, ix_values(Ks, I1, Vs).
ix_expr([], _, c(i32, 0)).
ix_expr([k(E, Lo, Sp, _)|Ks], St, X) :-
    ( Lo =:= 0 -> X0 = E ; X0 = op(i32_sub, [E, c(i32, Lo)]) ),
    ( St =:= 1 -> X1 = X0 ; X1 = op(i32_mul, [X0, c(i32, St)]) ),
    St1 is St * Sp,
    (   Ks == [] -> X = X1
    ;   ix_expr(Ks, St1, X2), X = op(i32_add, [X1, X2]) ).

% X is E with symbolic operands
sym_is(X, E0) :-
    ints_of_enums(E0, E),
    (   \+ has_sym(E) -> X is E
    ;   sym_value(E, Ex, Ty, D),
        let(Ty, Ex, Ex1),
        (   Ty == i32, D = set(S) -> put_attr(V, rd_lower, s(Ex1, S))
        ;   Ty == i32 -> throw(lower(integer_range_too_large))
        ;   dom_range(D, Lo, Hi), put_attr(V, rd_lower, f(Ex1, Lo, Hi)) ),
        X = V ).

% a model predicate called with symbolic arguments: a leaf function when it
% has at most one answer for every combination of their values (numeric
% outputs, or one constant), else the arguments are split
sym_call(M, G) :-
    G =.. [_|Args],
    (   include(is_sym_or_attr, Args, SymArgs), SymArgs \== [],
        \+ ( member(A, Args), compound(A), has_sym(A) ),
        term_variables(G, Vs0), exclude(is_sym, Vs0, Outs),
        leaf_function(M, G, SymArgs, Outs) -> true
    ;   model_pred(G), ( b_getval('$rd_depth', D0) -> D0 < 24 ; true ) -> unfold_call(M, G)
    ;   split_syms(G), sx(M, G) ).

model_pred(G) :-
    nb_getval(rd_lower_model, Model), model_hclauses(Model, hclauses(HCs, _)),
    functor(G, F, N), functor(H0, F, N), memberchk(hc(H0, _, _), HCs).

% a model predicate's clauses, interpreted: the head unified with the call
% (a symbolic argument against a number adds the equality), then the body
% (to a depth of 24)
unfold_call(M, G) :-
    nb_getval(rd_lower_model, Model), model_hclauses(Model, hclauses(HCs, _)),
    functor(G, F, N),
    ( b_getval('$rd_depth', D0) -> true ; D0 = 0 ), D1 is D0 + 1,
    b_setval('$rd_depth', D1),
    member(hc(H1, B1, _), HCs), functor(H1, F, N),
    copy_term(H1-B1, H2-B2),
    H2 = G,
    sx(M, B2).
is_sym_or_attr(A) :- var(A), is_sym(A).

leaf_function(M, G, SymArgs, Outs) :-
    leaf_table(M, G, SymArgs, Outs, det, T),
    T = lt(_, _, IOs, _, NC),
    length(IOs, NIO), ( NIO < NC -> IOs \== [], leaf_flag(T, ne), narrow(SymArgs, T) ; true ),
    leaf_outputs(T, Outs).

% (a table of one symbolic argument: past its flag's guard, the argument
% has only the values with an answer)
narrow([V], lt([k(_, Lo, _, _)], _, IOs, _, _)) :- !,
    pairs_keys(IOs, Is0), sort(Is0, Is),
    (   get_attr(V, rd_lower, e(E, Pairs))
    ->  include(code_listed(Is, Lo), Pairs, P1), P1 \== [], put_attr(V, rd_lower, e(E, P1))
    ;   get_attr(V, rd_lower, s(E, Set))
    ->  include(value_listed(Is, Lo), Set, S1), S1 \== [], put_attr(V, rd_lower, s(E, S1))
    ;   true ).
narrow(_, _).
narrow_not([V], lt([k(_, Lo, _, _)], _, IOs, _, _)) :- !,
    pairs_keys(IOs, Is0), sort(Is0, Is),
    (   get_attr(V, rd_lower, e(E, Pairs))
    ->  exclude(code_listed(Is, Lo), Pairs, P1), P1 \== [], put_attr(V, rd_lower, e(E, P1))
    ;   get_attr(V, rd_lower, s(E, Set))
    ->  exclude(value_listed(Is, Lo), Set, S1), S1 \== [], put_attr(V, rd_lower, s(E, S1))
    ;   true ).
narrow_not(_, _).
% (the table's indices with an answer, Is, an ordered set of integers)
code_listed(Is, Lo, C-_) :- I is C - Lo, ord_memberchk(I, Is).
value_listed(Is, Lo, X) :- I is X - Lo, ord_memberchk(I, Is).
cond_args(C, SymArgs) :- C =.. [_|Args], include(is_sym_or_attr, Args, SymArgs).

% leaf_table(+M, +G, +SymArgs, +Outs, +Mode, -lt(Ks, Ix, IOs, Size, NCombos)):
% the call's answer for each combination of its symbolic arguments' values
% (Ix the combination's index expression, IOs its index and outputs where
% it has one): det, every answer as a set, at most one; first, the first
% answer (the condition of an if-then-else). No side effects; the outputs
% are ground.
leaf_table(M, G, SymArgs, Outs, Mode, lt(Ks, Ix, IOs, Size, NC)) :-
    maplist(arg_dom, SymArgs, Ks),
    foldl([k(_, _, Sp, _), P0, P1]>>(P1 is P0 * Sp), Ks, 1, Size), Size =< 65536,
    % (the answers depend on the goal and the arguments' values, not on
    % the expressions that hold them: the same leaf recurs in each
    % direction a clause is analyzed in, and is looked up by a hash of
    % them, leaf_memo/2, forgotten with each model's analysis)
    copy_term(SymArgs-Outs-G, SA0-O0-G0), term_attvars(SA0-O0-G0, AVs), attvars_plain(AVs),
    findall(CVs, member(k(_, _, _, CVs), Ks), Doms),
    variant_sha1(M-Mode-SA0-O0-G0-Doms, Key),
    (   leaf_memo(Key, R0) -> true
    ;   ( leaf_combos(M, G, SymArgs, Outs, Mode, Ks, NC0, IOs0) -> R0 = t(NC0, IOs0) ; R0 = none ),
        assertz(leaf_memo(Key, R0)) ),
    R0 = t(NC, IOs),
    ix_expr(Ks, 1, Ix).
:- dynamic leaf_memo/2.
leaf_memo_reset :- retractall(leaf_memo(_, _)).
leaf_combos(M, G, SymArgs, Outs, Mode, Ks, NC, IOs) :-
    findall(Xs-Sol, ( copy_term(SymArgs-Outs-G, SA1-O1-G1), attvars_plain(SA1),
                      maplist(dom_value, Ks, SA1), Xs = SA1,
                      (   Mode == first
                      ->  ( b_getval('$rd_effects', E0), call(M:G1), b_getval('$rd_effects', E1) -> ( E1 == E0 -> Sol = [O1] ; Sol = effects ) ; Sol = [] )
                      ;   findall(O1-Ok, ( b_getval('$rd_effects', E0), call(M:G1), b_getval('$rd_effects', E1), ( E1 == E0 -> Ok = 1 ; Ok = 0 ) ), Sol0),
                          ( memberchk(_-0, Sol0) -> Sol = effects ; pairs_keys(Sol0, Sol1), sort(Sol1, Sol) ) ) ), Combos),
    forall(member(_-Sol, Combos), ( Sol = [] ; Sol = [_] )),
    \+ ( member(_-[O], Combos), \+ ground(O) ),
    length(Combos, NC),
    findall(I-O, ( member(Xs-[O], Combos), combo_index(Ks, Xs, 1, 0, I) ), IOs).

% a guard on the table of flags (ne: the combination has an answer; eq: none)
leaf_flag(lt(_, Ix, IOs, Size, _), Op) :-
    ios_dense(IOs, Size, Dense), dense_flags(Dense, Flags),
    new_leaf(i32, Flags, FId),
    ( Op == ne -> IOp = i32_ne ; IOp = i32_eq ),
    add_guard(op(IOp, [tload(ltab(FId, i32), Ix), c(i32, 0)])).

leaf_outputs(lt(_, Ix, IOs, Size, _), Outs) :-
    length(Outs, NO), NO1 is NO - 1, ( NO =:= 0 -> true ; numlist(0, NO1, Poss), maplist(leaf_output(IOs, Size, Ix), Outs, Poss) ).

% the condition of an if-then-else, or a negation, as a table: a call of
% one goal whose symbolic arguments are plain variables
cond_table(M, C, Mode, T, Outs) :-
    callable(C), \+ control(C), C =.. [_|Args],
    include(is_sym_or_attr, Args, SymArgs), SymArgs \== [],
    \+ ( member(A, Args), compound(A), has_sym(A) ),
    term_variables(C, Vs0), exclude(is_sym, Vs0, Outs),
    catch(leaf_table(M, C, SymArgs, Outs, Mode, T), _, fail).
control((_, _)). control((_ ; _)). control((_ -> _)). control((_ *-> _)). control(\+ _).

% a symbolic argument's index: k(Expr, Lo, Span, Codes-Values), the index
% of a value its code less Lo (an integer's code is its value)
% (an enumerated value whose codes are sparse, a field of a union whose
% alternatives have fields of different widths, is indexed by its code's
% place among its codes, through a table of them, so that a table over
% several arguments has the product of their value counts, not of their
% code spans)
arg_dom(V, K) :-
    (   get_attr(V, rd_lower, s(E, S)) -> findall(X-X, member(X, S), CVs)
    ;   get_attr(V, rd_lower, e(E, CVs)) ),
    pairs_keys(CVs, Cs), min_list(Cs, Lo), max_list(Cs, Hi), Span is Hi - Lo + 1,
    length(CVs, N),
    (   get_attr(V, rd_lower, e(_, _)), Span > 2 * N, Span =< 65536
    ->  findall(C-I, nth0(I, Cs, C), Map), code_table(Map, 0, Id, Lo1), ix_off(E, Lo1, Ix),
        let(i32, tload(ltab(Id, i32), Ix), DE),
        findall(I-X, nth0(I, CVs, _-X), DCVs),
        K = k(DE, 0, N, DCVs)
    ;   K = k(E, Lo, Span, CVs) ).

dom_value(k(_, _, _, CVs), X) :- member(_-X, CVs).
combo_index([], [], _, I, I).
combo_index([k(_, Lo, Sp, CVs)|Ks], [X|Xs], St, I0, I) :-
    once(( member(C-X1, CVs), X1 == X )), I1 is I0 + (C - Lo) * St, St1 is St * Sp, combo_index(Ks, Xs, St1, I1, I).

% one output of a leaf function: a constant, a table load of integers or
% doubles, or of codes of an enumeration of its own (any other ground terms)
leaf_output(IOs, Size, Ix, Out, Pos) :-
    findall(X, ( member(_-O, IOs), nth0(Pos, O, X) ), Xs0), sort(Xs0, Set),
    (   Set = [C] -> Out = C
    ;   ios_dense(IOs, Size, Dense),
        (   maplist(integer, Set)
        ->  dense_ints(Dense, Pos, Vals),
            new_leaf(i32, Vals, Id), let(i32, tload(ltab(Id, i32), Ix), LE), put_attr(V, rd_lower, s(LE, Set)), Out = V
        ;   maplist(number, Set)
        ->  dense_floats(Dense, Pos, Vals),
            min_list(Set, Lo0), max_list(Set, Hi0), Lo is float(Lo0), Hi is float(Hi0),
            new_leaf(f64, Vals, Id), let(f64, tload(ltab(Id, f64), Ix), LE), put_attr(V, rd_lower, f(LE, Lo, Hi)), Out = V
        ;   findall(K-X, nth0(K, Set, X), Local),
            dense_places(Dense, Pos, Set, Vals),
            new_leaf(i32, Vals, Id), let(i32, tload(ltab(Id, i32), Ix), LE), put_attr(V, rd_lower, e(LE, Local)), Out = V ) ).

% ios_dense(+IOs, +Size, -Dense): the outputs of each index 0 .. Size-1, in
% order, as memberchk(I-O, IOs) finds them (the first pair of an index), or
% '$none'. (A walk of the sorted pairs: a memberchk for each index, in a
% lambda that copies IOs at every call, was quadratic in the table.)
ios_dense(IOs, Size, Dense) :-
    keysort(IOs, Sorted), first_of_keys(Sorted, Firsts),
    dense_fill(0, Size, Firsts, Dense).
first_of_keys([], []).
first_of_keys([K-V|KVs], [K-V|Rest]) :- skip_key(KVs, K, KVs1), first_of_keys(KVs1, Rest).
skip_key([K1-_|KVs], K, Rest) :- K1 == K, !, skip_key(KVs, K, Rest).
skip_key(KVs, _, KVs).
dense_fill(I, Size, _, []) :- I >= Size, !.
dense_fill(I, Size, KVs, [X|Xs]) :-
    ( KVs = [K-V|KVs1], K =:= I -> X = V ; X = '$none', KVs1 = KVs ),
    I1 is I + 1, dense_fill(I1, Size, KVs1, Xs).
dense_ints([], _, []).
dense_ints([O|Os], Pos, [X|Xs]) :- ( O == '$none' -> X = 0 ; nth0(Pos, O, X) ), dense_ints(Os, Pos, Xs).
dense_floats([], _, []).
dense_floats([O|Os], Pos, [X|Xs]) :- ( O == '$none' -> X = 0.0 ; nth0(Pos, O, X0), X is float(X0) ), dense_floats(Os, Pos, Xs).
dense_places([], _, _, []).
dense_places([O|Os], Pos, Set, [K|Ks]) :-
    ( O == '$none' -> K = 0 ; nth0(Pos, O, X), once(( nth0(K, Set, X1), X1 == X )) ),
    dense_places(Os, Pos, Set, Ks).
dense_or_zero([], []).
dense_or_zero([O|Os], [X|Xs]) :- ( O == '$none' -> X = 0 ; X = O ), dense_or_zero(Os, Xs).
dense_flags([], []).
dense_flags([O|Os], [F|Fs]) :- ( O == '$none' -> F = 0 ; F = 1 ), dense_flags(Os, Fs).

%% Paths to outcomes ----------------------------------------------------------

% path_outcome(+CT, +PassRecs, +Where, +Key-p(Guards, PC, PD, PR, Effects), -Key-o(...))
path_outcome(CT, PassRecs, Where, Key-p(Gs-NR, PC, PD, PR0, Es0, PVs), Out) :-
    (   indicator_rate(PR0, Where, PR1, Es0, Es1) -> true ; PR1 = PR0, Es1 = Es0 ),
    path_outcome1(CT, PassRecs, Where, Key-p(Gs-NR, PC, PD, PR1, Es1, PVs), Out).

% a rate with key or idle indicators (key/2, idle/1): an f64 expression of
% the indicators (ind/1 of the pair program) and the path's symbolic values,
% the same tree of operations as the term, so the same doubles as the table
% lowering's thinned expression gives; an outcome whose rate reads a key
% releases the cell's latched taps, as the table lowering's does
indicator_rate(PR, _Where, r(E, Lo, Hi), Es0, Es) :-
    \+ number(PR), \+ PR = '$sym'(_),
    sub_term(X, PR), ( X == '$idle' ; compound(X), X = '$key'(_) ), !,
    \+ ( sub_term(Y, PR), ( Y == '$t' ; compound(Y), Y = '$in'(_) ) ),
    ind_expr(PR, E, Lo, Hi),
    ( sub_term(K, PR), compound(K), K = '$key'(_) -> sort([unlatch|Es0], Es) ; Es = Es0 ).

ind_expr(X, c(f64, F), F, F) :- number(X), !, F is float(X).
% (a symbolic value's interval stays with it, fr(Lo, Hi, E), for the bounds
% per key value: code_key_bounds/4; it lowers to E)
ind_expr('$sym'(s(E, S)), fr(Lo, Hi, op(f64_convert_i32_s, [E])), Lo, Hi) :- !, S = [Lo0|_], last(S, Hi0), Lo is float(Lo0), Hi is float(Hi0).
ind_expr('$sym'(f(E, Lo, Hi)), fr(Lo, Hi, E), Lo, Hi) :- !.
ind_expr('$key'(K), ind('$key'(K)), 0.0, 1.0) :- !.
ind_expr('$idle', ind('$idle'), 0.0, 1.0) :- !.
ind_expr(A + B, op(f64_add, [EA, EB]), Lo, Hi) :- !, ind_expr(A, EA, L1, H1), ind_expr(B, EB, L2, H2), Lo is L1 + L2, Hi is H1 + H2.
ind_expr(A - B, op(f64_sub, [EA, EB]), Lo, Hi) :- !, ind_expr(A, EA, L1, H1), ind_expr(B, EB, L2, H2), Lo is L1 - H2, Hi is H1 - L2.
ind_expr(A * B, op(f64_mul, [EA, EB]), Lo, Hi) :- !, ind_expr(A, EA, L1, H1), ind_expr(B, EB, L2, H2),
    Ps = [L1*L2, L1*H2, H1*L2, H1*H2], maplist([P, V]>>(V is P), Ps, Vs), min_list(Vs, Lo), max_list(Vs, Hi).
ind_expr(T, _, _, _) :- throw(lower(unsupported_indicator_rate(T))).

path_outcome1(CT, PassRecs, Where, Key-p(Gs-NR, PC, PD, PR, Es, PVs), Out) :-
    (   rate_expr(PR, RE, RLo, RHi)
    ->  (   RHi =< 0.0 -> Out = none
        ;   RLo < 0.0 -> throw(lower(negative_rate(Where)))
        ;   enc(CT, PC, PVs-PassRecs, 0, CB, CXs), enc(CT, PD, PVs-PassRecs, 0, DB, DXs),
            out_expr(CB, CXs, CE), out_expr(DB, DXs, DE),
            computed_mask(CXs, CM), computed_mask(DXs, DM),
            Out = Key-o(Gs-NR, CE, DE, RE, RHi, Es, f(CB, CM, DB, DM)) )
    ;   throw(lower(rate_not_numeric(PR))) ).

rate_expr(r(E, Lo, Hi), E, Lo, Hi) :- !.
rate_expr(R, c(f64, F), F, F) :- number(R), !, F is float(R).
rate_expr('$sym'(s(E, S)), op(f64_convert_i32_s, [E]), Lo, Hi) :- !, S = [Lo0|_], last(S, Hi0), Lo is float(Lo0), Hi is float(Hi0).
rate_expr('$sym'(f(E, Lo, Hi)), E, Lo, Hi).

% the bits of an output its computed parts write
computed_mask(Xs, M) :- foldl([Off-W-_, M0, M1]>>( M1 is M0 \/ (((1 << W) - 1) << Off) ), Xs, 0, M).

% enc(+CT, +Term, +PassRecs, +Off, -Bits, -Exprs): the constant bits of an
% output and its computed parts, each Off-W-E: a field of W bits at bit Off
enc(CT, T, PVs-PassRecs, Off, 0, [Off-W-E]) :- var(T), !,
    (   nth0(K, PVs, V), V == T, nth0(K, PassRecs, whole(_, Src, SOff, SCT))
    ->  (   SCT =@= CT -> ct_width(SCT, W), E = field(Src, SOff, W, i64)
        ;   % (a copy into a field of another type: re-encoded, as a
            % symbolic value of its own field)
            sym_field(whole(S, Src, SOff, SCT)), get_attr(S, rd_lower, A),
            sym_code(CT, A, E), ct_width(CT, W) )
    ;   throw(lower(unbound_output)) ).
enc(CT, '$sym'(A), _, Off, 0, [Off-W-E]) :- !, sym_code(CT, A, E), ct_width(CT, W).
enc(ct(_, TagW, Alts), T, PassRecs, Off, Bits, Xs) :-
    functor(T, TN, TA),
    rd_analyze:alt_with_functor(Alts, TN, TA, 0, I, Alt),
    rd_type:alt_holes_copy(Alt, S, Fs),
    subsumes_term(S, T), S = T, !,
    foldl(enc_field(PassRecs, Off, TagW), Fs, 0-[], B0-Xs),
    Bits is B0 \/ (I << Off).
enc(_, T, _, _, _, _) :- throw(lower(output_not_encodable(T))).

enc_field(PassRecs, Off, TagW, fld(Hs, FOff, FT), B0-X0, B-X) :-
    Abs is Off + TagW + FOff,
    (   FT = sub(CT2), Hs = [H] -> enc(CT2, H, PassRecs, Abs, B1, X1), B is B0 \/ B1, append(X0, X1, X)
    ;   FT = joint(_, Ts), ground(Hs), \+ ( sub_term(S, Hs), compound(S), S = '$sym'(_) ),
        rd_analyze:joint_index(Ts, Hs, J) -> B is B0 \/ (J << Abs), X = X0
    ;   FT = joint(W, Ts), PassRecs = PVs-PRs, nth0(K, PVs, PV), PV == Hs, nth0(K, PRs, joint(_, Src, SOff, W, Ts1)), Ts1 == Ts
    ->  % (a joint field copied whole)
        B = B0, append(X0, [Abs-W-field(Src, SOff, W, i64)], X)
    ;   FT = joint(W, Ts) -> joint_code(Hs, Ts, E), B = B0, append(X0, [Abs-W-E], X)
    ;   throw(lower(joint_output)) ).

% a joint field's code from holes some of which are symbolic: a table over
% the combinations of their values (every combination must be one of the
% field's tuples, else the clause is not lowered)
joint_code(Hs, Ts, tload(ltab(Id, i32), Ix)) :-
    findall(V, ( member(H, Hs), nonvar(H), H = '$sym'(_), V = H ), Ss0), list_to_set(Ss0, Ss),
    ( member(H, Hs), \+ ( nonvar(H), H = '$sym'(_) ), \+ ground(H) -> throw(lower(joint_output)) ; true ),
    maplist([S, k(E, Lo, Sp, CVs)]>>( ( S = '$sym'(s(E, Set)) -> findall(X-X, member(X, Set), CVs)
                                      ; S = '$sym'(e(E, CVs)) -> true
                                      ; throw(lower(joint_output)) ),
                                      pairs_keys(CVs, Cs), min_list(Cs, Lo), max_list(Cs, Hi), Sp is Hi - Lo + 1 ), Ss, Ks),
    foldl([k(_, _, Sp, _), P0, P1]>>(P1 is P0 * Sp), Ks, 1, Size), ( Size =< 65536 -> true ; throw(lower(table_too_large(Size))) ),
    findall(I-J, ( maplist([k(_, _, _, CVs), C-X]>>member(C-X, CVs), Ks, CXs),
                   foldl([k(_, Lo, Sp, _), C-_, I0-St0, I1-St1]>>( I1 is I0 + (C - Lo) * St0, St1 is St0 * Sp ), Ks, CXs, 0-1, I-_),
                   pairs_values(CXs, Xs), pairs_keys_values(Sub, Ss, Xs),
                   maplist([H, V]>>( memberchk(H-V0, Sub) -> V = V0 ; V = H ), Hs, Tup),
                   ( rd_analyze:joint_index(Ts, Tup, J) -> true ; throw(lower(output_value_outside_its_field(Tup))) ) ), IJs),
    ios_dense(IJs, Size, Dense), dense_or_zero(Dense, Vals),
    new_leaf(i32, Vals, Id),
    ix_expr(Ks, 1, Ix).

% a symbolic value's code in a field: every value the expression can take
% must be the field's (the output is legal by construction), else the
% clause is not lowered. A symbolic integer's code is its value less a
% constant when the field's codes allow, else a table over its values; an
% enumerated value's code is its own code when the field's codes agree,
% else a table over its codes
sym_code(CT, s(E, S), Code) :- !,
    maplist({CT}/[X, X-C]>>( once(type_member(CT, X, C)) -> true ; throw(lower(output_value_outside_its_field(X))) ), S, VCs),
    S = [SLo|_], memberchk(SLo-C0, VCs), K is SLo - C0,
    (   forall(member(X-C, VCs), X - C =:= K) -> ( K =:= 0 -> Code = E ; Code = op(i32_sub, [E, c(i32, K)]) )
    ;   code_table(VCs, 0, Id, Lo), ix_off(E, Lo, Ix), Code = tload(ltab(Id, i32), Ix) ).
sym_code(CT, e(E, Pairs), Code) :- !,
    maplist({CT}/[C-X, C-C2]>>( once(type_member(CT, X, C2)) -> true ; throw(lower(output_value_outside_its_field(X))) ), Pairs, Map),
    (   forall(member(C-C2, Map), C =:= C2) -> Code = E
    ;   code_table(Map, 0, Id, Lo), ix_off(E, Lo, Ix), Code = tload(ltab(Id, i32), Ix) ).
sym_code(CT, u(Src, Off, CT2), Code) :- !,
    ( CT2 =@= CT -> union_code(Src, Off, CT, Code) ; throw(lower(union_into_another_type)) ).
sym_code(_, f(_, _, _), _) :- throw(lower(float_in_an_output)).

% the output word: its constant bits plus each computed part shifted into
% place
out_expr(Bits, Xs, E) :-
    signed(Bits, SB),
    foldl([Off-_-X, A0, A]>>( ( X = field(_, _, _, i64) -> X64 = X ; X64 = op(i64_extend_i32_u, [X]) ),
                            ( Off =:= 0 -> S = X64 ; S = op(i64_shl, [X64, c(i64, Off)]) ),
                            A = op(i64_add, [A0, S]) ), Xs, c(i64, SB), E).
signed(U, S) :- U0 is U /\ 0xFFFFFFFFFFFFFFFF, ( U0 >= 1 << 63 -> S is U0 - (1 << 64) ; S = U0 ).

%% Set semantics within an arm -------------------------------------------------

% Each path of an arm, p(Steps, CE, DE, Rate, RateHi, Effects, Dedupe,
% Flag): its registers renumbered after the earlier paths' (so that an
% earlier path's values stay readable), Flag a register set when all its
% guards held, and Dedupe the earlier paths whose answer it must not
% repeat, d(Flag, J, Rate), J the earlier path's place in the arm (its
% outputs are in registers of its own, rd_ir). An arm's register count:
% n(NI, NF).
dedupe_arm(Key-Os, Key-arm(Ps, NRegs)) :-
    dedupe_candidates(Os, Cands), empty_assoc(Q0),
    dedupe(Os, Cands, Q0, n(0, 0), 0, Ps, NRegs).
dedupe([], _, _, N, _, [], N).
dedupe([o(Steps0-n(PI, PF), CE0, DE0, RE0, RH, Es, _Fx)|Os], [Cs|Css], Q0, n(I0, F0), J, [p(Steps, CE, DE, RE, RH, Es, Ds, Flag)|Ps], N) :-
    renumber(I0, F0, Steps0, Steps), renumber(I0, F0, CE0, CE), renumber(I0, F0, DE0, DE), renumber(I0, F0, RE0, RE),
    FI is I0 + PI, Flag = rr(i32, FI), I1 is FI + 1, F1 is F0 + PF,
    findall(d(Fl1, J1, R1), ( member(J1, Cs), get_assoc(J1, Q0, q(S1, R1, Fl1, L1)),
                              \+ distinct(Steps0, CE0-DE0-RE0, S1, L1) ), Ds),
    put_assoc(J, Q0, q(Steps0, RE, Flag, CE0-DE0-RE0), Q1),
    J2 is J + 1,
    dedupe(Os, Css, Q1, n(I1, F1), J2, Ps, N).

% For each path of an arm, the earlier paths (latest first) with the same
% effects and whose outputs do not differ in a bit neither computes
% (fixed_bits_differ/2), the only ones distinct/4 is then asked about. The
% paths are grouped by their effects and the masks of the bits they
% compute; between two groups the bits neither computes are one mask, and
% a group's paths are found by their fixed bits under it. (Testing every
% earlier path was quadratic: Pipeline's projectiles have arms of 3,123
% paths.)
dedupe_candidates(Os, Cands) :-
    findall(g(Es, CM, DM)-(J-b(CB, DB)), nth0(J, Os, o(_, _, _, _, _, Es, f(CB, CM, DB, DM))), GJs0),
    keysort(GJs0, GJs), group_pairs_by_key(GJs, Groups),
    findall(J-Js, ( member(g(Es, CMa, DMa)-Ma, Groups), member(g(Es2, CMb, DMb)-Mb, Groups), Es2 == Es,
                    Mc is \ (CMa \/ CMb), Md is \ (DMa \/ DMb),
                    masked_index(Mb, Mc, Md, KA),
                    member(J-b(CB, DB), Ma), C is CB /\ Mc, D is DB /\ Md,
                    get_assoc(C-D, KA, Js0), earlier(Js0, J, Js), Js \== [] ), Pairs0),
    keysort(Pairs0, Pairs), group_pairs_by_key(Pairs, ByJ),
    length(Os, N), cands_list(0, N, ByJ, Cands).
masked_index(Mb, Mc, Md, KA) :-
    findall((C-D)-Jb, ( member(Jb-b(CB, DB), Mb), C is CB /\ Mc, D is DB /\ Md ), KJs0),
    keysort(KJs0, KJs), group_pairs_by_key(KJs, KG), list_to_assoc(KG, KA).
earlier([], _, []).
earlier([X|Xs], J, Ys) :- ( X < J -> Ys = [X|Ys1] ; Ys = Ys1 ), earlier(Xs, J, Ys1).
cands_list(J, N, _, []) :- J >= N, !.
cands_list(J, N, ByJ, [Cs|Css]) :-
    (   ByJ = [J1-Jss|ByJ1], J1 =:= J -> append(Jss, Cs0), sort(0, @>=, Cs0, Cs)
    ;   Cs = [], ByJ1 = ByJ ),
    J2 is J + 1, cands_list(J2, N, ByJ1, Css).

% two outputs differ in a bit that neither computes
fixed_bits_differ(f(CB1, CM1, DB1, DM1), f(CB2, CM2, DB2, DM2)) :-
    (   (CB1 xor CB2) /\ \ (CM1 \/ CM2) =\= 0 -> true
    ;   (DB1 xor DB2) /\ \ (DM1 \/ DM2) =\= 0 ).

renumber(I0, F0, T0, T) :-
    (   T0 = rr(i32, K) -> K1 is K + I0, T = rr(i32, K1)
    ;   T0 = rr(f64, K) -> K1 is K + F0, T = rr(f64, K1)
    ;   compound(T0) -> T0 =.. [F|As], maplist(renumber(I0, F0), As, Bs), T =.. [F|Bs]
    ;   T = T0 ).

% two paths are distinct when a guard of one contradicts a guard of the
% other on values computed by their common steps, or when an output or the
% rate is a constant in both and the constants differ (the paths' own
% register numbers, which agree over their common steps)
distinct(S1, _, S2, _) :- exclusive_steps(S1, S2), !.
distinct(_, C1-D1-R1, _, C2-D2-R2) :- member(X1-X2, [C1-C2, D1-D2, R1-R2]), X1 = c(_, V1), X2 = c(_, V2), V1 =\= V2, !.

exclusive_steps(S1, S2) :-
    common_prefix(S1, S2, P), findall(R, member(let(R, _), P), Defined),
    member(guard(A), S1), member(guard(B), S2), conflict(A, B),
    \+ ( sub_term(X, A-B), compound(X), X = rr(_, _), \+ memberchk(X, Defined) ), !.
common_prefix([X|Xs], [Y|Ys], [X|P]) :- X == Y, !, common_prefix(Xs, Ys, P).
common_prefix(_, _, []).

conflict(op(i32_eq, [E, c(_, X)]), op(i32_eq, [E2, c(_, Y)])) :- E == E2, X =\= Y.
conflict(op(Op, Args), op(Op2, Args2)) :- Args == Args2, negate_op(Op, Op2).
negate_op(i32_lt_s, i32_ge_s). negate_op(i32_ge_s, i32_lt_s). negate_op(i32_gt_s, i32_le_s). negate_op(i32_le_s, i32_gt_s).
negate_op(i32_eq, i32_ne). negate_op(i32_ne, i32_eq).
negate_op(f64_lt, f64_ge). negate_op(f64_ge, f64_lt). negate_op(f64_gt, f64_le). negate_op(f64_le, f64_gt).

% An arm's exact bound: where the input fields its paths read (in guards,
% registers, outputs and rates) have at most 4,096 combinations of codes,
% the arm is run on each (every step, the set-semantics checks, each rate
% now, a rate with indicators at its upper end) and the bound is the
% largest sum of the rates of the paths that fire: for legal inputs it is
% the largest row total the table lowering would have, and the other
% combinations only add candidates, so it is an upper bound. Otherwise,
% or where an expression cannot be evaluated, arm_bound/2.
arm_bound_exact(Leaves, Key-arm(Ps, NR), B) :-
    findall(F, ( member(P, Ps), sub_term(F, P), compound(F), F = field(_, _, _, _) ), Fs0), sort(Fs0, Fs1),
    findall(f(S, O, W), member(field(S, O, W, _), Fs1), FK0), sort(FK0, FKs),
    foldl([f(_, _, W), N0, N1]>>(N1 is N0 * (1 << W)), FKs, 1, NC),
    (   NC =< 4096,
        catch(aggregate_all(max(T), ( maplist([f(S, O, W), f(S, O, X)]>>( M is (1 << W) - 1, between(0, M, X) ), FKs, Asg),
                                      arm_total(Leaves, Asg, Ps, T) ), B0), ev(_), fail)
    ->  B is float(max(0.0, B0))
    ;   arm_bound(Key-arm(Ps, NR), B) ).

% the total rate of the paths of an arm that fire for the inputs Asg
arm_total(Leaves, Asg, Ps, T) :-
    foldl(path_fire(Leaves, Asg), Ps, s([], [], 0.0), s(_, _, T)).
path_fire(Leaves, Asg, p(Steps, CE, DE, RE, RH, _, Ds, Flag), s(R0, Done0, T0), s(R, Done, T)) :-
    (   run_steps(Steps, Leaves, Asg, R0, R1)
    ->  ev(CE, Leaves, Asg, R1, C), ev(DE, Leaves, Asg, R1, D),
        % (a rate with indicators counts at its upper end, and is never
        % taken for an earlier path's: the rates now could differ)
        ( sub_term(X, RE), compound(X), X = ind(_) -> Rt = RH, Ind = true ; ev(RE, Leaves, Asg, R1, Rt), Ind = false ),
        (   Ind == false, member(d(F1, _, _), Ds), memberchk(F1-o(C, D, Rt1, false), Done0), Rt1 =:= Rt -> T = T0
        ;   T is T0 + Rt ),
        R = R1, Done = [Flag-o(C, D, Rt, Ind)|Done0]
    ;   R = R0, Done = Done0, T = T0 ).
run_steps([], _, _, R, R).
run_steps([let(Rg, E)|Ss], L, A, R0, R) :- ev(E, L, A, R0, V), run_steps(Ss, L, A, [Rg-V|R0], R).
run_steps([guard(C)|Ss], L, A, R0, R) :- ev(C, L, A, R0, V), V =\= 0, run_steps(Ss, L, A, R0, R).

% the value of an expression of the pair program for inputs whose fields
% are Asg (f(Src, Off, Value)); i32 values wrap to 32 bits, as WebAssembly's
ev(c(_, V), _, _, _, V) :- !.
ev(rr(T, K), _, _, R, V) :- !, ( memberchk(rr(T, K)-V, R) -> true ; throw(ev(register)) ).
ev(ranged(_, E), L, A, R, V) :- !, ev(E, L, A, R, V).
ev(fr(_, _, E), L, A, R, V) :- !, ev(E, L, A, R, V).
ev(ind(I), _, A, _, V) :- !, memberchk(inds(Ps), A), memberchk(I-V0, Ps), V is float(V0).
ev(field(S, O, _, _), _, A, _, V) :- !, ( memberchk(f(S, O, V0), A) -> V = V0 ; throw(ev(field)) ).
ev(tload(ltab(Id, Ty), Ix0), L, A, R, V) :- !,
    ev(Ix0, L, A, R, Ix), memberchk(leaf(Id, Ty, Vs), L), length(Vs, N), pow2_at_least(N, P),
    I is Ix /\ (P - 1), ( I < N -> nth0(I, Vs, V) ; Ty == f64 -> V = 0.0 ; V = 0 ).
ev(op(Op, Args), L, A, R, V) :- !, ev_args(Args, L, A, R, Vs), ( ev_op(Op, Vs, V) -> true ; throw(ev(Op)) ).
ev(E, _, _, _, _) :- throw(ev(E)).
% (a plain loop: a lambda would copy the leaf tables L at every call)
ev_args([], _, _, _, []).
ev_args([X|Xs], L, A, R, [Y|Ys]) :- ev(X, L, A, R, Y), ev_args(Xs, L, A, R, Ys).
pow2_at_least(N, P) :- ( N =< 1 -> P = 1 ; P is 1 << (msb(N - 1) + 1) ).
w32(X, Y) :- Y is ((X + (1 << 31)) mod (1 << 32)) - (1 << 31).
w64(X, Y) :- Y is ((X + (1 << 63)) mod (1 << 64)) - (1 << 63).
b(G, V) :- ( G -> V = 1 ; V = 0 ).
ev_op(i32_add, [X, Y], V) :- w32(X + Y, V).
ev_op(i32_sub, [X, Y], V) :- w32(X - Y, V).
ev_op(i32_mul, [X, Y], V) :- w32(X * Y, V).
ev_op(i32_div_s, [X, Y], V) :- Y =\= 0, V is X // Y.
ev_op(i32_rem_s, [X, Y], V) :- Y =\= 0, V is X rem Y.
ev_op(i32_eq, [X, Y], V) :- b(X =:= Y, V).
ev_op(i32_ne, [X, Y], V) :- b(X =\= Y, V).
ev_op(i32_lt_s, [X, Y], V) :- b(X < Y, V).
ev_op(i32_gt_s, [X, Y], V) :- b(X > Y, V).
ev_op(i32_le_s, [X, Y], V) :- b(X =< Y, V).
ev_op(i32_ge_s, [X, Y], V) :- b(X >= Y, V).
ev_op(i64_eq, [X, Y], V) :- b(X =:= Y, V).
ev_op(i64_ne, [X, Y], V) :- b(X =\= Y, V).
ev_op(i64_add, [X, Y], V) :- w64(X + Y, V).
ev_op(i64_shl, [X, Y], V) :- w64(X << Y, V).
ev_op(i64_extend_i32_u, [X], V) :- V is X /\ 0xFFFFFFFF.
ev_op(f64_add, [X, Y], V) :- V is float(X) + float(Y).
ev_op(f64_sub, [X, Y], V) :- V is float(X) - float(Y).
ev_op(f64_mul, [X, Y], V) :- V is float(X) * float(Y).
ev_op(f64_div, [X, Y], V) :- Y =\= 0, V is float(X) / float(Y).
ev_op(f64_abs, [X], V) :- V is abs(float(X)).
ev_op(f64_convert_i32_s, [X], V) :- V is float(X).
ev_op(f64_eq, [X, Y], V) :- b(X =:= Y, V).
ev_op(f64_ne, [X, Y], V) :- b(X =\= Y, V).
ev_op(f64_lt, [X, Y], V) :- b(X < Y, V).
ev_op(f64_gt, [X, Y], V) :- b(X > Y, V).
ev_op(f64_le, [X, Y], V) :- b(X =< Y, V).
ev_op(f64_ge, [X, Y], V) :- b(X >= Y, V).
ev_op(select, [X, Y, C], V) :- ( C =\= 0 -> V = X ; V = Y ).

% An arm's bound: the largest sum of its rates' upper ends over the paths
% that can hold together. A path's facts are its guards X == c and X =\= c
% on expressions of the inputs alone (no register); every input gives each
% such X a value, one of the constants named or another, and the paths
% whose facts that assignment satisfies include every path whose guards
% hold. So the bound is the largest sum over the assignments (up to 4,096
% of them; past that, the sum of every path's upper end).
arm_bound(_-arm(Ps, _), B) :-
    maplist([p(Steps, _, _, RE, RH0, _, _, _), Fs-RH]>>( findall(F, ( member(guard(G), Steps), fact(G, F) ), Fs), rate_hi_at(RE, RH0, RH) ), Ps, FRs),
    findall(X, ( member(Fs-_, FRs), member(f(X, _, _), Fs) ), Xs0), dedup_eq(Xs0, Xs),
    maplist({FRs}/[X, X-Vs]>>( findall(V, ( member(Fs-_, FRs), member(f(X1, _, V), Fs), X1 == X ), Vs0), sort([other|Vs0], Vs) ), Xs, XVs),
    foldl([_-Vs, N0, N1]>>( length(Vs, L), N1 is N0 * L ), XVs, 1, NC),
    (   NC =< 4096
    ->  % (each assignment's sum is kept in an argument of Acc, and each
        % path in turn adds its upper end to the assignments its facts
        % allow, a product of the values each expression may take: each
        % sum is the same floats added in the same order as path by path
        % for each assignment, but a path visits only its own assignments;
        % Pipeline's projectiles have arms of 3,123 paths over 3,416
        % assignments, each path allowing a few)
        maplist(indexed_facts(Xs), FRs, IFRs),
        pairs_values(XVs, Vss),
        functor(Acc, acc, NC), acc_zero(NC, Acc),
        length(Vss, K), assignment_strides(Vss, 1, Strides),
        acc_paths(IFRs, K, Vss, Strides, Acc),
        Acc =.. [_, A1|As], foldl(float_max, As, A1, B0),
        B = B0
    ;   foldl([_-RH, B0, B1]>>(B1 is B0 + RH), FRs, 0.0, B) ).

% A path's upper end: its rate's, or with the key value being bounded
% (rd_lower_inds: each indicator's value) the interval of its rate there,
% where every part has one (constants, indicators, fr/3)
rate_hi_at(RE, RH, H) :-
    (   nb_current(rd_lower_inds, Ps), Ps \== none, sub_term(X, RE), compound(X), X = ind(_), ivr(RE, Ps, _, H0)
    ->  H is float(max(0.0, min(H0, RH)))
    ;   H = RH ).
ivr(c(_, X), _, X, X) :- !.
ivr(ind(I), Ps, G, G) :- !, memberchk(I-G, Ps).
ivr(fr(Lo, Hi, _), _, Lo, Hi) :- !.
ivr(op(f64_add, [A, B]), Ps, Lo, Hi) :- !, ivr(A, Ps, L1, H1), ivr(B, Ps, L2, H2), Lo is L1 + L2, Hi is H1 + H2.
ivr(op(f64_sub, [A, B]), Ps, Lo, Hi) :- !, ivr(A, Ps, L1, H1), ivr(B, Ps, L2, H2), Lo is L1 - H2, Hi is H1 - L2.
ivr(op(f64_mul, [A, B]), Ps, Lo, Hi) :- !, ivr(A, Ps, L1, H1), ivr(B, Ps, L2, H2),
    Vs = [L1*L2, L1*H2, H1*L2, H1*H2], maplist([P, X]>>(X is P), Vs, Xs), min_list(Xs, Lo), max_list(Xs, Hi).

%!  code_key_bounds(+Leaves, +Arms, +NV, -Bounds) is det.
%   A unit of code's bound for each value of a cursor's key state
%   (rd_texpr, key_value_inds/2): as its bound, with each rate that reads
%   indicators taken at that value's indicators instead of its upper end.
%   An arm is run once on each combination of its input codes (as
%   arm_bound_exact/3), each path that fires giving its rate for every key
%   value; past 4,096 combinations, arm_bound/2 with each path's interval at
%   the value.
code_key_bounds(Leaves, Arms, NV, Bs) :-
    NV1 is NV - 1,
    findall(Ps, ( between(0, NV1, V), rd_texpr:key_value_inds(V, Ps) ), Inds),
    maplist(arm_key_bounds(Leaves, Inds), Arms, ABss),
    findall(B, ( nth0(V, Inds, _), findall(X, ( member(ABs, ABss), nth0(V, ABs, X) ), Xs), max_list([0.0|Xs], B) ), Bs).

arm_key_bounds(Leaves, Inds, Key-arm(Ps, NR), Bs) :-
    findall(F, ( member(P, Ps), sub_term(F, P), compound(F), F = field(_, _, _, _) ), Fs0), sort(Fs0, Fs1),
    findall(f(S, O, W), member(field(S, O, W, _), Fs1), FK0), sort(FK0, FKs),
    foldl([f(_, _, W), N0, N1]>>(N1 is N0 * (1 << W)), FKs, 1, NC),
    length(Inds, NV), length(Z, NV), maplist(=(0.0), Z),
    (   NC =< 4096,
        catch(findall(Ts, ( field_assignment(FKs, Asg),
                            foldl(path_fire_kv(Leaves, Asg, Inds), Ps, s([], [], Z), s(_, _, Ts)) ), Tss), ev(_), fail)
    ->  foldl(max_lists, Tss, Z, Bs)
    ;   findall(B, ( member(PsV, Inds),
                     setup_call_cleanup(nb_setval(rd_lower_inds, PsV), arm_bound(Key-arm(Ps, NR), B), nb_setval(rd_lower_inds, none)) ), Bs) ).

% path_fire/4 with a total for each key value: a path's steps run once, and
% a rate with indicators is evaluated with each value's (never taken for an
% earlier path's)
path_fire_kv(Leaves, Asg, Inds, p(Steps, CE, DE, RE, _, _, Ds, Flag), s(R0, Done0, T0), s(R, Done, T)) :-
    (   run_steps(Steps, Leaves, Asg, R0, R1)
    ->  ev(CE, Leaves, Asg, R1, C), ev(DE, Leaves, Asg, R1, D),
        (   sub_term(X, RE), compound(X), X = ind(_)
        ->  ev_inds(Inds, RE, Leaves, Asg, R1, Rts), Ind = true, Rt = 0
        ;   ev(RE, Leaves, Asg, R1, Rt), Ind = false, maplist(=(Rt), T0, Rts) ),
        (   Ind == false, member(d(F1, _, _), Ds), memberchk(F1-o(C, D, Rt1, false), Done0), Rt1 =:= Rt -> T = T0
        ;   add_lists(T0, Rts, T) ),
        R = R1, Done = [Flag-o(C, D, Rt, Ind)|Done0]
    ;   R = R0, Done = Done0, T = T0 ).
% (plain loops: a lambda is copied at each call, with the leaf tables it
% names)
field_assignment([], []).
field_assignment([f(S, O, W)|FKs], [f(S, O, X)|Asg]) :- M is (1 << W) - 1, between(0, M, X), field_assignment(FKs, Asg).
max_lists(Ts, M0, M1) :- max_list2(Ts, M0, M1).
max_list2([], [], []).
max_list2([X|Xs], [Y|Ys], [W|Ws]) :- W is max(X, Y), max_list2(Xs, Ys, Ws).
add_lists([], [], []).
add_lists([X|Xs], [Y|Ys], [W|Ws]) :- W is X + Y, add_lists(Xs, Ys, Ws).
ev_inds([], _, _, _, _, []).
ev_inds([PsV|Inds], RE, Leaves, Asg, R1, [Rv|Rts]) :- ev(RE, Leaves, [inds(PsV)|Asg], R1, Rv), ev_inds(Inds, RE, Leaves, Asg, R1, Rts).

fact(op(i32_eq, [X, c(_, V)]), f(X, eq, V)) :- X \= c(_, _), \+ sub_term(rr(_, _), X), !.
fact(op(i32_eq, [c(_, V), X]), f(X, eq, V)) :- X \= c(_, _), \+ sub_term(rr(_, _), X), !.
fact(op(i32_ne, [X, c(_, V)]), f(X, ne, V)) :- X \= c(_, _), \+ sub_term(rr(_, _), X), !.
fact(op(i32_ne, [c(_, V), X]), f(X, ne, V)) :- X \= c(_, _), \+ sub_term(rr(_, _), X), !.
indexed_facts(Xs, Fs-RH, IFs-RH) :- maplist(indexed_fact(Xs), Fs, IFs).
indexed_fact(Xs, f(X, Op, V), f(I, Op, V)) :- nth1(I, Xs, X1), X1 == X, !.
acc_zero(N, Acc) :- ( N =:= 0 -> true ; nb_setarg(N, Acc, 0.0), N1 is N - 1, acc_zero(N1, Acc) ).
assignment_strides([], _, []).
assignment_strides([Vs|Vss], St, [St|Sts]) :- length(Vs, L), St1 is St * L, assignment_strides(Vss, St1, Sts).
acc_paths([], _, _, _, _).
acc_paths([IFs-RH|FRs], K, Vss, Strides, Acc) :-
    allowed_places(Vss, 1, IFs, Jss),
    forall(path_assignment(Jss, Strides, 1, Ix), ( arg(Ix, Acc, S0), S1 is S0 + RH, nb_setarg(Ix, Acc, S1) )),
    acc_paths(FRs, K, Vss, Strides, Acc).
% the places among each expression's values that a path's facts allow
allowed_places([], _, _, []).
allowed_places([Vs|Vss], I, IFs, [Js|Jss]) :-
    findall(J, ( nth0(J, Vs, A), \+ ( member(f(I1, Op, V), IFs), I1 =:= I, \+ ( Op == eq -> A == V ; A \== V ) ) ), Js),
    I1 is I + 1, allowed_places(Vss, I1, IFs, Jss).
path_assignment([], [], Ix, Ix).
path_assignment([Js|Jss], [St|Sts], Ix0, Ix) :- member(J, Js), Ix1 is Ix0 + J * St, path_assignment(Jss, Sts, Ix1, Ix).
float_max(X, M0, M) :- M is max(M0, X).
dedup_eq([], []).
dedup_eq([X|Xs], [X|Ys]) :- exclude(==(X), Xs, Xs1), dedup_eq(Xs1, Ys).
