:- module(rd_pattern, [ compile_script/5,      % +Model, +CT, +HeadArgs, +Body, -Prog (fails: run in Prolog)
                        vm_type/2 ]).          % +CT, -Json (the cell type, for reading and writing terms)

/** <module> The script compiler: scripts as programs for the game's interpreter.

A script (begin/0, happen/3, paint/3, a spawn/3 query) is Prolog run while
the game plays. compile_script/5 turns one, with every helper predicate it
reaches, into a program for runtime/rd_vm.mjs, a small backtracking
interpreter of the same Prolog: unification, conjunction, disjunction,
if-then-else, negation, forall/2, once/1, findall/3, aggregate_all/3 (count,
sum, bag, set, max, min), arithmetic with SWI-Prolog's integers and floats,
the standard order of terms, the list predicates the dialect allows, and the
game's reads and effects. The game runs the program instead of Prolog, so a
game whose scripts all compile needs no Prolog to play (agent training's
rollout workers have none). A script that uses anything else fails here and
runs in Prolog; a run that meets something the interpreter cannot do (an
integer beyond 2^53, say) falls back to Prolog for that run. The tests run
both on every script and compare the effects (tests/test_game.mjs).

A helper predicate is taken as its clauses, in clause order. While the game
plays, Prolog runs its scripts in a module where nothing is tabled
(load_model's untabled(true)), so it gives a helper's answers in clause
order too; tabling serves only to compile the rules. A clause the compiler
cannot write (a string, an integer beyond 2^53, a float that is not finite)
declines the whole script.

Programs are JSON. Terms: {v: I} (a variable of the clause), {n: Int},
{f: Float}, {a: Atom} ([] is {a: "[]"}), {c: Name, x: [Args]}. A program is
{nv, head: [Terms], body: Term, preds: {"name/arity": [Clause]}}, a clause
{nv, head: [Terms], body: Term}. The cell type, with its skeletons and field values as
terms (vm_type/2), lets the interpreter read a cell as a term and write a
term as a cell, decoding each code when it meets it, so a model with many
states needs no table of them.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).

%!  compile_script(+Model, +CT, +HeadArgs, +Body, -Prog) is semidet.
%   HeadArgs: the script's arguments the game binds (paint/3's X and Y, a
%   spawn query's outputs), as Prolog terms sharing variables with Body.
compile_script(Model, _CT, HeadArgs0, Body0, Prog) :-
    copy_term(HeadArgs0-Body0, HeadArgs-Body),
    model_hclauses(Model, hclauses(HCs, _)),
    catch(( goals_ok(Body, HCs, [], Seen), clause_json(HeadArgs, Body, Nv, HJ, BJ),
            preds_json(Seen, HCs, PredsJ) ),
          _, fail),
    Prog = _{ nv: Nv, head: HJ, body: BJ, preds: PredsJ }.

%% Which goals the interpreter runs ----------------------------------------

% control constructs: their goal arguments are checked
control_goal((A, B), [A, B]).
control_goal((A ; B), [A, B]).
control_goal((A -> B), [A, B]).
control_goal(\+ A, [A]).
control_goal(once(A), [A]).
control_goal(forall(A, B), [A, B]).
control_goal(findall(_, A, _), [A]).
control_goal(aggregate_all(S, A, _), [A]) :- nonvar(S), aggregate_spec(S).
aggregate_spec(count). aggregate_spec(sum(_)). aggregate_spec(bag(_)). aggregate_spec(set(_)).
aggregate_spec(max(_)). aggregate_spec(min(_)).

% built-in predicates the interpreter has
vm_builtin(true/0). vm_builtin(fail/0). vm_builtin(false/0).
vm_builtin((=)/2). vm_builtin((\=)/2). vm_builtin((==)/2). vm_builtin((\==)/2).
vm_builtin((@<)/2). vm_builtin((@>)/2). vm_builtin((@=<)/2). vm_builtin((@>=)/2). vm_builtin(compare/3).
vm_builtin((is)/2). vm_builtin((=:=)/2). vm_builtin((=\=)/2).
vm_builtin((<)/2). vm_builtin((>)/2). vm_builtin((=<)/2). vm_builtin((>=)/2).
vm_builtin(between/3). vm_builtin(succ/2). vm_builtin(plus/3).
vm_builtin(length/2). vm_builtin(msort/2). vm_builtin(sort/2). vm_builtin(sort/4). vm_builtin(keysort/2).
vm_builtin(list_to_set/2).
vm_builtin(atom/1). vm_builtin(number/1). vm_builtin(integer/1). vm_builtin(atomic/1). vm_builtin(compound/1).
vm_builtin(nonvar/1). vm_builtin('$proper'/1). vm_builtin('$integer'/1).
vm_builtin(sub_atom/5). vm_builtin(atom_length/2). vm_builtin(atom_chars/2).
vm_builtin(atomic_list_concat/2). vm_builtin(atomic_list_concat/3).
vm_builtin(functor/3). vm_builtin(arg/3). vm_builtin((=..)/2).
% (the loader's guard on negation: ground/1, and throw/1 for the error, which
% the interpreter leaves to Prolog)
vm_builtin(ground/1). vm_builtin(throw/1).
% the game: reads, effects, random numbers (the game's script generator)
vm_builtin(read/3). vm_builtin(write/3). vm_builtin(place/3). vm_builtin(respawn/4).
vm_builtin(remove_cursor/1). vm_builtin(press/2). vm_builtin(release/2). vm_builtin(store/2).
vm_builtin(restart/0). vm_builtin(gain/3). vm_builtin(all_gain/2). vm_builtin(spray/6).
vm_builtin(say/1). vm_builtin(pause/1). vm_builtin(finish/1).
vm_builtin(self/1). vm_builtin(terminal/1). vm_builtin(locate/3). vm_builtin(removed/1).
vm_builtin(cursor_at/3). vm_builtin(measure/3). vm_builtin(count_type/2). vm_builtin(recall/2).
vm_builtin(route/6). vm_builtin(route/7). vm_builtin(random_between/3). vm_builtin(random_member/2).

% goals_ok(+Goal, +M, +Seen0, -Seen): the goal and everything it reaches is
% something the interpreter runs; Seen: the helper predicates reached
% (HCs: the model's clauses as installed, hc(Head, Body, Line))
goals_ok(G, _, _, _) :- var(G), !, fail.
goals_ok(G, HCs, S0, S) :- control_goal(G, Gs), !, foldl([X, A0, A]>>goals_ok(X, HCs, A0, A), Gs, S0, S).
goals_ok(G, _, S, S) :- functor(G, F, A), vm_builtin(F/A), !.
% a list predicate the model does not define itself: the prelude's clauses
goals_ok(G, HCs, S0, S) :-
    functor(G, F, A), prelude_pred(F/A), \+ model_defines(HCs, F/A), !,
    (   memberchk(prelude(F/A), S0) -> S = S0
    ;   findall(B, ( prelude_clause(H, B), functor(H, F, A) ), Bs),
        foldl([B1, A0, A1]>>goals_ok(B1, HCs, A0, A1), Bs, [prelude(F/A)|S0], S) ).
goals_ok(G, HCs, S0, S) :-
    functor(G, F, A),
    (   memberchk(F/A, S0) -> S = S0
    ;   model_defines(HCs, F/A), \+ rd_load:builtin_goal(F/A),
        findall(B, ( member(hc(H, B, _), HCs), functor(H, F, A) ), Bs),
        foldl([B1, A0, A1]>>goals_ok(B1, HCs, A0, A1), Bs, [F/A|S0], S) ).
model_defines(HCs, F/A) :- member(hc(H, _, _), HCs), functor(H, F, A), !.

%% JSON --------------------------------------------------------------------

% a clause or a script: its variables numbered from 0
clause_json(HeadArgs, Body, Nv, HJ, BJ) :-
    term_variables(HeadArgs-Body, Vs), length(Vs, Nv),
    maplist(term_vm(Vs), HeadArgs, HJ), term_vm(Vs, Body, BJ).

term_vm(Vs, T, _{ v: I }) :- var(T), !, nth0(I, Vs, V), V == T, !.
term_vm(_, T, _{ n: T }) :- integer(T), !, abs(T) =< 9007199254740991.
term_vm(_, T, _{ f: T }) :- float(T), !, float_class(T, C), memberchk(C, [normal, subnormal, zero]).
term_vm(_, [], _{ a: "[]" }) :- !.
term_vm(_, T, _{ a: S }) :- atom(T), !, T \== '[]', atom_string(T, S).
term_vm(Vs, T, _{ c: S, x: Js }) :- compound(T), !,
    compound_name_arguments(T, F, As), atom_string(F, S), maplist(term_vm(Vs), As, Js).
% (strings and other terms: not compiled)

% the helper predicates as their clauses, in clause order (every clause
% written, or the script declines)
preds_json(Seen, HCs, Dict) :-
    findall(K-Cs, ( member(P, Seen), ( P = prelude(F/A) -> true ; P = F/A ), format(atom(K), '~w/~w', [F, A]),
                    ( P = prelude(_) -> prelude_clauses(F, A, Cs) ; pred_clauses(HCs, F, A, Cs) ) ), Ps),
    dict_pairs(Dict, _, Ps).
pred_clauses(HCs, F, A, Cs) :-
    findall(H-B, ( member(hc(H, B, _), HCs), functor(H, F, A) ), HBs),
    maplist([H-B, J]>>clause_dict(H, B, J), HBs, Cs).
clause_dict(H, B, _{ nv: Nv, head: HJ, body: BJ }) :- H =.. [_|As], clause_json(As, B, Nv, HJ, BJ).

%% The prelude: the list predicates as SWI-Prolog defines them (lib/rd_vm_prelude.pl)

:- dynamic prelude_clause/2.
prelude_file(F) :- source_file(rd_pattern:compile_script(_, _, _, _, _), Here),
    file_directory_name(Here, D), directory_file_path(D, 'rd_vm_prelude.pl', F).
load_prelude :-
    (   prelude_clause(_, _) -> true
    ;   prelude_file(F),
        setup_call_cleanup(open(F, read, S),
            ( repeat, read_term(S, T, []), ( T == end_of_file -> ! ; ( T = (H :- B) -> true ; H = T, B = true ),
                                                                     assertz(prelude_clause(H, B)), fail ) ),
            close(S)) ).
:- initialization(load_prelude).
prelude_pred(F/A) :- load_prelude, prelude_clause(H, _), functor(H, F, A), !.
prelude_clauses(F, A, Cs) :-
    functor(H, F, A),
    findall(H-B, prelude_clause(H, B), HBs),
    maplist([H1-B1, J]>>clause_dict(H1, B1, J), HBs, Cs).

%% The states of the cells -------------------------------------------------

%!  vm_type(+CT, -Json) is det.
%   The cell type for the interpreter: _{tag_width, alts}, each alternative
%   _{skel, fields} with the skeleton as a term whose variables ({v: I})
%   are the holes of its fields in order, and each field _{offset, holes, sub}
%   (its own type) or _{offset, holes, width, tuples} (each tuple a list of
%   terms, its index the field's code). A term that is not a legal value of
%   the type (a float, a string) is left as null.
vm_type(ct(_, TagW, Alts), _{ tag_width: TagW, alts: AJ }) :-
    maplist(vm_alt, Alts, AJ).
vm_alt(Alt, _{ skel: SJ, fields: FJ }) :-
    copy_term(Alt, alt(S, Fs, _)),
    foldl([fld(Hs, _, _), V0, V1]>>append(V0, Hs, V1), Fs, [], Vs),    % (no findall: it would copy the holes)
    ( term_vm(Vs, S, SJ) -> true ; SJ = null ),
    foldl(vm_field, Fs, FJ, 0, _).
vm_field(fld(Hs, Off, FT), J, N0, N) :-
    length(Hs, L), N is N0 + L, numlist(N0, N, Is0), append(Is, [_], Is0),
    (   FT = sub(CT) -> vm_type(CT, Sub), J = _{ offset: Off, holes: Is, sub: Sub }
    ;   FT = joint(W, Ts),
        findall(TJ, ( member(T, Ts), ( maplist(term_vm([]), T, TJ) -> true ; TJ = null ) ), TsJ),
        J = _{ offset: Off, holes: Is, width: W, tuples: TsJ } ).
