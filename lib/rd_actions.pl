:- module(rd_actions, [ action_table/4,     % +Module, +Clauses, +Degree, -Table
                        game_pred/1         % ?Name/Arity
                      ]).

/** <module> Actions: what a player's keys can do (game layer, front end).

action(Name, Dir, A, B, C, D) names a two-cell rewrite that a player can
apply with a key (lib/rd_game.pl). A body that calls move(Cursor) takes the
cursor along: on one of the two cells, it moves to the other, as in a reaction. An NPC is a state whose own rules make
the same rewrites, written in ordinary Prolog by calling the action relation
from a reaction:

    r(A, B, C, D, 0.5) :- A = walker(npc), action(step, _, A, B, C, D).

Within the clause the proofs for different directions count once (set
semantics), so each bond proposes the step at 0.5: an NPC pressing each
direction key at random. An action whose direction the state carries (a
heading) needs dir/3 weights facing it, written the same way. The player is
a state with no such rules: a key, not chance, chooses its action.
*/

:- use_module(library(lists)).
:- use_module(library(apply)).

% Predicates read only by the game layer, outside the simulation.
game_pred(action/6). game_pred(key/4). game_pred(key/5). game_pred(key_code/2).
game_pred(cursor/2). game_pred(meter/2).
game_pred(show/4). game_pred(over/2).
game_pred(level/1). game_pred(legend/2).
game_pred(respawn/5).
game_pred(view/2). game_pred(icon/2). game_pred(icon/3).
game_pred(level_size/2). game_pred(level_cell/3).
game_pred(input_key/2). game_pred(refill/2).
game_pred(transparent/1). game_pred(sight/2). game_pred(remember/1).
game_pred(turns/1). game_pred(rotate/2). game_pred(rotate/3).
game_pred(scroll/2). game_pred(strip_size/1). game_pred(strip_cell/3).

%% ---------------------------------------------------------------------------
%% Action table
%
% Clauses: [H-Body, ...] for action/6, in source order, bodies ready to call
% in Module. The table holds a(Name, Dir, A, B, C, D, Effects), ground, one
% entry per (Name, Dir, A, B): the first clause that answers for it.
% (Effects: the proof's gain/2 and move/1 calls; rd_load:with_effects/2)

action_table(M, Clauses, K, Table) :-
    K1 is K - 1,
    foldl([H-Body, R0, R1]>>(
              copy_term(H-Body, action(N, Dir, A, B, C, D)-B1),
              call_with_inference_limit(findall(a(N, Dir, A, B, C, D, Es), rd_load:with_effects(M:B1, Es), As0),
                                        50_000_000, Res),
              sort(As0, As),                % tabled answers come in no fixed order
              ( Res == inference_limit_exceeded -> throw(rd(compile_budget_exceeded, action/6)) ; true ),
              append(R0, As, R1)),
          Clauses, [], Raw),
    forall(member(a(N, Dir, A, B, C, D, _), Raw),
           (   ground(a(N, Dir, A, B, C, D)), integer(Dir), between(0, K1, Dir)
           ->  true
           ;   throw(rd(bad_action, action(N, Dir, A, B, C, D))) )),
    length(Raw, Len),
    ( Len =< 200_000 -> true ; throw(rd(action_table_over_budget, Len)) ),
    first_per_key(Raw, Table).

first_per_key(Raw, Table) :-
    foldl([a(N,Dir,A,B,C,D,Es), S0-T0, S1-T1]>>(
              K = k(N, Dir, A, B),
              (   memberchk_variant(K, S0) -> S1 = S0, T1 = T0
              ;   S1 = [K|S0], T1 = [a(N,Dir,A,B,C,D,Es)|T0] )),
          Raw, []-[], _-Rev),
    reverse(Rev, Table).

memberchk_variant(X, L) :- member(Y, L), Y =@= X, !.
