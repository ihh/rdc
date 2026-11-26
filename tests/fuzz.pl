% Random model generator for differential testing.
%   swipl tests/fuzz.pl -- NMODELS SEED OUTDIR
% Writes OUTDIR/k/model.pl for k = 1..NMODELS. Each model mixes an atomic
% alternative, a product alternative and a correlated (joint) alternative, and
% a random subset of rule templates that exercise copies, keys, demotion,
% repeated variables, computed rates, unfolding (accepted and refused),
% negation and recursion.
:- use_module('../lib/rd_seed').
:- initialization(main, main).

main([NS, SS, Dir]) :-
    atom_number(NS, N), atom_number(SS, Seed),
    seed_random(Seed),
    forall(between(1, N, K), gen(Dir, K)).

pick(L, X) :- random_member(X, L).

gen(Dir, K) :-
    format(atom(D), '~w/~w', [Dir, K]), make_directory_path(D),
    format(atom(F), '~w/model.pl', [D]),
    pick([1,2,3], KMax), pick([1,2], LMax), pick([1,2], JMax),
    findall(T, (template(T), random(X), X < 0.45), Ts1),
    % demotion templates, only where their outputs are legal
    ( LMax =< KMax, random(X1), X1 < 0.5 -> D1 = [demote_type] ; D1 = [] ),
    ( LMax =< JMax, random(X2), X2 < 0.5 -> D2 = [demote_joint] ; D2 = [] ),
    append([Ts1, D1, D2], Ts0),
    ( Ts0 == [] -> Ts = [move] ; Ts = Ts0 ),
    setup_call_cleanup(open(F, write, S), write_model(S, KMax, LMax, JMax, Ts), close(S)).

template(T) :- member(T, [swap, move, inc, flip, exch, eq, ratefn, unfold_ok, unfold_overlap,
                          neg, joint_inc, joint_move, anyswap, reach, wjump, timed_inc, timed_swap]).

rate(R) :- pick([0.1, 0.25, 0.5, 1.0, 0.05], R).

write_model(S, KMax, LMax, JMax, Ts) :-
    format(S, '% fuzz model: kmax ~w lmax ~w jmax ~w templates ~w~n', [KMax, LMax, JMax, Ts]),
    format(S, 'kmax(~w). lmax(~w). jmax(~w).~n', [KMax, LMax, JMax]),
    format(S, 'cell(e).~ncell(o(K, L)) :- kmax(KM), between(0, KM, K), lmax(LM), between(0, LM, L).~n', []),
    format(S, 'cell(w(X, Y)) :- jmax(J), between(0, J, X), between(0, J, Y), X =< Y.~n', []),
    format(S, 'blocked(1).~nedge(0,1). edge(1,2). edge(2,0). edge(2,3).~n', []),
    format(S, 'reach(X, Y) :- reach(X, Z), edge(Z, Y).~nreach(X, Y) :- edge(X, Y).~n', []),
    format(S, 'step(o(K,L), o(K,L1)) :- lmax(LM), L < LM, L1 is L + 1.~n', []),
    format(S, 'step(o(K,L), o(K1,L)) :- kmax(KM), K < KM, K1 is K + 1.~n', []),
    format(S, 'dup(o(K,L), o(K1,L)) :- kmax(KM), K < KM, K1 is K + 1.~n', []),
    format(S, 'dup(o(K,L), o(K1,L)) :- K >= 0, kmax(KM), K < KM, K1 is K + 1.~n', []),
    forall(member(T, Ts), (rate(R), rule(T, R, Txt), format(S, '~w~n', [Txt]))),
    % random r/6 clauses (rates on one direction's bonds)
    findall(D, (dir_template(D), random(X), X < 0.35), Ds),
    forall(member(D, Ds), (rate(R), dir_rule(D, R, Txt), format(S, '~w~n', [Txt]))),
    % random clocks (shapes; one explicit, valid mean)
    findall(C, (clock_template(C), random(X), X < 0.25), Cs),
    forall(member(C, Cs), (clock_rule(C, Txt), format(S, '~w~n', [Txt]))).

rule(swap, R, T) :- format(atom(T), 'r(o(K,L), e, e, o(K,L), ~w).', [R]).
rule(move, R, T) :- format(atom(T), 'r(A, e, e, A, ~w) :- A \\== e.', [R]).
rule(inc, R, T) :- format(atom(T), 'r(o(K,L), B, o(K1,L), B, ~w) :- kmax(KM), K < KM, K1 is K + 1.', [R]).
rule(flip, R, T) :- format(atom(T), 'r(o(K,L), o(K2,L2), o(K,L2), o(K2,L), ~w) :- L \\== L2.', [R]).
rule(exch, R, T) :- format(atom(T), 'r(o(K,L), o(K2,L2), o(K2,L), o(K,L2), ~w).', [R]).
rule(eq, R, T) :- format(atom(T), 'r(X, X, e, X, ~w).', [R]).
rule(ratefn, R, T) :- format(atom(T), 'r(o(K,L), w(X,Y), o(K,L), w(X,X), Rate) :- Rate is ~w * (K + 1) / (Y + 1).', [R]).
rule(unfold_ok, R, T) :- format(atom(T), 'r(X, B, Y, B, ~w) :- step(X, Y).', [R]).
rule(unfold_overlap, R, T) :- format(atom(T), 'r(X, B, Y, B, ~w) :- dup(X, Y).', [R]).
rule(neg, R, T) :- format(atom(T), 'r(o(K,L), e, o(K,L), o(0,L), ~w) :- \\+ blocked(K).', [R]).
rule(joint_inc, R, T) :- format(atom(T), 'r(w(X,Y), B, w(X,Y1), B, ~w) :- jmax(J), Y < J, Y1 is Y + 1.', [R]).
rule(joint_move, R, T) :- format(atom(T), 'r(w(X,Y), e, e, w(X,Y), ~w).', [R]).
rule(anyswap, R, T) :- format(atom(T), 'r(A, B, B, A, ~w) :- A @< B.', [R]).
rule(reach, R, T) :- format(atom(T), 'r(o(K,L), B, o(K2,L), B, ~w) :- reach(K, K2), kmax(KM), K2 =< KM, K2 \\== K.', [R]).
rule(demote_type, R, T) :- format(atom(T), 'r(o(K,L), e, o(L,L), e, ~w).', [R]).
rule(demote_joint, R, T) :- format(atom(T), 'r(o(K,L), e, e, w(0,L), ~w).', [R]).
rule(wjump, R, T) :- format(atom(T), 'r(w(X,Y), o(K,L), o(K,L), w(X,Y), ~w) :- X == Y.', [R]).

rule(timed_inc, R, T) :- format(atom(T), 'r(o(K,L), B, o(K1,L), B, ~w * exp(-Tm) * (K + 1)) :- time(Tm), kmax(KM), K < KM, K1 is K + 1.', [R]).
rule(timed_swap, R, T) :- format(atom(T), 'r(o(K,L), e, e, o(K,L), ~w * (1 + cos(Tm)) / 2) :- time(Tm).', [R]).

dir_template(D) :- member(D, [east, heading, opp_inc, computed, next_swap, independent]).
dir_rule(east, R, T) :- format(atom(T), 'r(o(K,L), e, e, o(K,L), ~w, 0).', [R]).
dir_rule(heading, R, T) :- format(atom(T), 'r(w(X,Y), e, e, w(X,Y), ~w, D) :- num_dirs(N), D is X mod N.', [R]).
dir_rule(opp_inc, R, T) :- format(atom(T), 'r(o(K,L), B, o(K,L1), B, ~w, D) :- is_opposite(D, 0), lmax(LM), L < LM, L1 is L + 1.', [R]).
dir_rule(computed, R, T) :- format(atom(T), 'r(o(K,L), e, e, o(K,L), Rate, D) :- direction(D), Rate is ~w * (D + 1) * (K + 1).', [R]).
dir_rule(next_swap, R, T) :- format(atom(T), 'r(o(K,L), X, X, o(K,L), ~w, D) :- L > 0, is_next_dir(0, D), X \\== e.', [R]).
dir_rule(independent, R, T) :- format(atom(T), 'r(o(K,L), e, e, o(K,L), ~w, _).', [R]).

clock_template(C) :- member(C, [by_k, half, three, mean_ok]).
clock_rule(by_k, 'clock(o(K,_), S) :- S is K + 1.').
clock_rule(half, 'clock(w(_,_), 0.5).').
clock_rule(three, 'clock(e, 3).').
clock_rule(mean_ok, 'clock(o(_,_), 2, M) :- M = 0.0001.').
