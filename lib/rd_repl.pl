:- module(rd_repl, [ repl_query/3,       % +Model, +Text, -Result
                     repl_text/3         % +Model, +Text, -String
                   ]).

/** <module> Queries against a loaded model, for debugging (the viewer's REPL).

A query runs in the model's sandboxed module: it may call the model's own
predicates, the builtins a model may use, and these helpers:

    channels(A, B, Ch)   the outcome channels of the ordered pair (A, B), as
                         the reference generator computes them from the
                         source: a list of (C-D)-Rate (rd_ref)
    cells(L)             every legal state
    bound(M)             the largest total rate of any pair (uniformization)
    r(A, B, C, D, R)     the reactions as relations: (A, B) becomes (C, D) at
                         total rate R, summed over the clauses (identities
                         left out); enumerates states that are unbound
    length/2, sort/2, msort/2   for looking at lists

Result is solutions(Answers, More): up to 20 answers, each a list of
"Var = Value" strings (empty for a goal without variables), and More = true
if there were more; or error(Message). Each query is limited to 10 million
inferences.
*/

:- use_module(rd_load).
:- use_module(rd_ref).
:- use_module(library(lists)).
:- use_module(library(apply)).

helper(channels(_, _, _)). helper(cells(_)). helper(bound(_)). helper(r(_, _, _, _, _)).
helper(length(_, _)). helper(sort(_, _)). helper(msort(_, _)).

repl_query(Model, Text, Result) :-
    catch(query(Model, Text, Result), E, error_result(E, Result)).

error_result(rd(K, D), error(S)) :- !, format(string(S), "~w: ~W", [K, D, [quoted(true), max_depth(10)]]).
error_result(E, error(S)) :- message_to_codes(E, S).

message_to_codes(E, S) :-
    catch(( '$messages':translate_message(E, L, []),
            with_output_to(string(S), print_message_lines(current_output, '', L)) ),
          _, format(string(S), "~q", [E])).

query(Model, Text0, Result) :-
    split_string(Text0, "", " \t\n", [Text1]),
    ( string_concat("?-", Rest, Text1) -> Text = Rest ; Text = Text1 ),
    term_string(G, Text, [variable_names(Vs)]),
    model_module(Model, M),
    allowed(Model, M, G),
    findnsols(21, Vs, ( call_with_inference_limit(solve(Model, M, G), 10_000_000, R),
                        ( R == inference_limit_exceeded -> throw(rd(query_inference_limit, 10_000_000)) ; true ) ),
              Sols0), !,
    length(Sols0, N),
    ( N > 20 -> length(Sols, 20), append(Sols, _, Sols0), More = true ; Sols = Sols0, More = false ),
    maplist(show_answer, Sols, Answers),
    Result = solutions(Answers, More).
query(_, _, solutions([], false)).

% The goal may call the model's predicates, allowed builtins and the helpers,
% joined by the control constructs.
allowed(_, _, V) :- var(V), !, throw(rd(variable_goal, V)).
allowed(Model, M, G) :- ( G = (A,B) ; G = (A;B) ; G = (A->B) ), !, allowed(Model, M, A), allowed(Model, M, B).
allowed(Model, M, \+ A) :- !, allowed(Model, M, A).
allowed(_, _, G) :- helper(G), !.
allowed(_, M, G) :-
    callable(G), functor(G, F, A),
    (   functor(T, F, A), predicate_property(M:T, defined), \+ predicate_property(M:T, imported_from(_)) -> true
    ;   rd_load:allowed_builtin(G), \+ memberchk(F/A, [time/1, input/2]) -> true
    ;   throw(rd(not_allowed_in_query, F/A)) ).

solve(Model, M, (A,B)) :- !, solve(Model, M, A), solve(Model, M, B).
solve(Model, M, (A;B)) :- !, ( solve(Model, M, A) ; solve(Model, M, B) ).
solve(Model, M, (A->B)) :- !, ( solve(Model, M, A) -> solve(Model, M, B) ).
solve(Model, M, \+ A) :- !, \+ solve(Model, M, A).
solve(Model, _, channels(A, B, Ch)) :- !, ref_channels(Model, A, B, Ch).
solve(Model, _, cells(L)) :- !, ref_cells(Model, L).
solve(Model, _, bound(B)) :- !, exact_bound(Model, B).
solve(Model, _, r(A, B, C, D, R)) :- !,
    ( ground(A) -> As = [A] ; ref_cells(Model, As) ), member(A, As),
    ( ground(B) -> Bs = [B] ; ref_cells(Model, Bs) ), member(B, Bs),
    ref_channels(Model, A, B, Ch), member((C-D)-R, Ch), C-D \== A-B.
solve(_, _, length(L, N)) :- !, length(L, N).
solve(_, _, sort(L, S)) :- !, sort(L, S).
solve(_, _, msort(L, S)) :- !, msort(L, S).
solve(_, M, G) :- M:G.

show_answer(Vs, Strs) :-
    include([N=V]>>( \+ sub_atom(N, 0, 1, _, '_') , V = V ), Vs, Vis),
    maplist([N=V, S]>>format(string(S), "~w = ~W", [N, V, [quoted(true), portray(true), max_depth(20)]]), Vis, Strs).

%!  repl_text(+Model, +Text, -String)
%   The result as text, one answer per line, as the Prolog top level prints
%   it: "X = a, Y = b", "true." for an answer without bindings, "false." for
%   none, and "..." when answers were cut off.
repl_text(Model, Text, S) :-
    repl_query(Model, Text, R),
    (   R = error(E) -> format(string(S), "error: ~s", [E])
    ;   R = solutions([], _) -> S = "false."
    ;   R = solutions(As, More),
        maplist([A, L]>>( A == [] -> L = "true." ; atomic_list_concat(A, ', ', L0), atom_string(L0, L) ), As, Ls0),
        ( More == true -> append(Ls0, ["... (first 20 answers)"], Ls) ; Ls = Ls0 ),
        atomic_list_concat(Ls, '\n', S0), atom_string(S0, S) ).
