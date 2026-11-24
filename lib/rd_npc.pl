:- module(rd_npc, [ control_wrap/3,     % +Terms, -Terms1, -Wrapped
                    action_table/4,     % +Module, +Clauses, +Degree, -Table
                    npc_rclauses/5,     % +Module, +Terms, +Table, +Degree, -RTerms
                    game_pred/1         % ?Name/Arity
                  ]).

/** <module> Actions, NPC rates and the control bit (game layer, front end).

action(Name, Dir, A, B, C, D, Move) names a two-cell rewrite that a player can
apply with a key (lib/rd_game.pl). npc_rate(Name, A, Rate) and
npc_rate(Name, A, B, Rate) make cells in state A apply the same action at
random, as if a player pressed each direction key at Rate. They are sugar: this
module turns them into ordinary ground r/5 clauses, so the simulator and its
law are unchanged.

A model that uses npc_rate gets one control bit per site. Every state S
becomes k(Bit, S); every rule copies each site's bit unchanged; only the rules
made from npc_rate require bit 0 on the initiating site. The game layer sets
bit 1 at a site while a cursor is bound to it, so a controlled cell takes no
random actions and every other rule still fires there. Models without
npc_rate are not wrapped.
*/

:- use_module(library(lists)).
:- use_module(library(apply)).

% Predicates read only by the game layer, outside the simulation.
game_pred(action/7). game_pred(key/4). game_pred(key/5). game_pred(key_code/2).
game_pred(timer/4). game_pred(cursor/2). game_pred(follows/2). game_pred(meter/2).
game_pred(gain/3). game_pred(receipt/4). game_pred(show/4). game_pred(over/3).
game_pred(level/1). game_pred(legend/2). game_pred(tick_rate/1). game_pred(sim_rate/1).

%% ---------------------------------------------------------------------------
%% The control bit
%
% Terms are t(Head, Body, Line, VarNames) as read by rd_load. Clause order is
% kept, so "first matching clause wins" predicates keep their meaning.

control_wrap(Terms, Terms, false) :-
    \+ ( member(t(H,_,_,_), Terms), ( functor(H, npc_rate, 3) ; functor(H, npc_rate, 4) ) ), !.
control_wrap(Terms0, Terms, true) :-
    foldl(wrap_term, Terms0, [], Rev), reverse(Rev, Terms1),
    % a cell clause per original cell clause, with the bit as a new field
    findall(t(cell(k(K, S)), (between(0, 1, K), B1), L, N),
            ( member(t(cell(S), B, L, N), Terms0), rename_cell(B, B1) ), Cells),
    append(Terms1, Cells, Terms).

wrap_term(t(H0, B0, L, N), Acc, [t(H, B, L, N)|Acc]) :-
    rename_cell(B0, B),
    wrap_head(H0, H).

% heads: the state arguments gain the bit
wrap_head(cell(S), base_cell(S)) :- !.
wrap_head(r(A, B, C, D, R), r(k(X, A), k(Y, B), k(X, C), k(Y, D), R)) :- !.
wrap_head(color(P, C), color(k(_, P), C)) :- !.
wrap_head(dir(P, D, W), dir(k(_, P), D, W)) :- !.
wrap_head(clock(P, S), clock(k(_, P), S)) :- !.
wrap_head(clock(P, S, M), clock(k(_, P), S, M)) :- !.
wrap_head(init(P, W), init(k(0, P), W)) :- !.
wrap_head(palette(P), palette(k(0, P))) :- !.
wrap_head(tool(P, K), tool(k(_, P), K)) :- !.
wrap_head(tool_radius(P, A, B, C), tool_radius(k(_, P), A, B, C)) :- !.
wrap_head(tool_rate(P, A, B, C), tool_rate(k(_, P), A, B, C)) :- !.
wrap_head(supply(P, C, G), supply(k(_, P), C, G)) :- !.
wrap_head(overwrites(N, O), overwrites(k(_, N), k(_, O))) :- !.
wrap_head(H, H).

% Bodies that ask whether a term is a cell mean the unwrapped state.
rename_cell(V, V) :- var(V), !.
rename_cell(cell(X), base_cell(X)) :- !.
rename_cell(G, G1) :-
    ( G = (_,_) ; G = (_;_) ; G = (_->_) ; G = (\+ _) ), !,
    G =.. [F|As], maplist(rename_cell, As, Bs), G1 =.. [F|Bs].
rename_cell(G, G).

%% ---------------------------------------------------------------------------
%% Action table
%
% Clauses: [H-Body, ...] for action/7, in source order, bodies ready to call
% in Module. The table holds a(Name, Dir, A, B, C, D, Move), ground, one entry
% per (Name, Dir, A, B): the first clause that answers for it.

action_table(M, Clauses, K, Table) :-
    K1 is K - 1,
    foldl([H-Body, R0, R1]>>(
              copy_term(H-Body, action(N, Dir, A, B, C, D, Mv)-B1),
              call_with_inference_limit(findall(a(N, Dir, A, B, C, D, Mv), M:B1, As0), 50_000_000, Res),
              sort(As0, As),                % tabled answers come in no fixed order
              ( Res == inference_limit_exceeded -> throw(rd(compile_budget_exceeded, action/7)) ; true ),
              append(R0, As, R1)),
          Clauses, [], Raw),
    forall(member(a(N, Dir, A, B, C, D, Mv), Raw),
           (   ground(a(N, Dir, A, B, C, D, Mv)), integer(Dir), between(0, K1, Dir),
               memberchk(Mv, [stay, follow])
           ->  true
           ;   throw(rd(bad_action, action(N, Dir, A, B, C, D, Mv))) )),
    length(Raw, Len),
    ( Len =< 200_000 -> true ; throw(rd(action_table_over_budget, Len)) ),
    first_per_key(Raw, Table).

first_per_key(Raw, Table) :-
    foldl([a(N,Dir,A,B,C,D,Mv), S0-T0, S1-T1]>>(
              K = k(N, Dir, A, B),
              (   memberchk_variant(K, S0) -> S1 = S0, T1 = T0
              ;   S1 = [K|S0], T1 = [a(N,Dir,A,B,C,D,Mv)|T0] )),
          Raw, []-[], _-Rev),
    reverse(Rev, Table).

memberchk_variant(X, L) :- member(Y, L), Y =@= X, !.

%% ---------------------------------------------------------------------------
%% NPC rates to r/5
%
% For each (Name, A, B) in the table whose npc rate is positive: the action
% must be defined in every direction with one outcome (C, D). Then the clause
%   r(k(0, A), k(Y, B), k(0, C), k(Y, D), Rate)
% makes every bond of an A cell propose the action at Rate: a random player
% pressing each direction key at Rate. An outcome that depends on the
% direction cannot be written as r/5, which does not see the direction, and is
% rejected.

npc_rclauses(M, Terms, Table, K, RTerms) :-
    findall(L-(H-B), ( member(t(H, B, L, _), Terms),
                       ( functor(H, npc_rate, 3) ; functor(H, npc_rate, 4) ) ), Npcs),
    findall(N-A-B, member(a(N, _, A, B, _, _, _), Table), Keys0),
    sort(Keys0, Keys),
    findall(t(r(k(0, A), k(Y, B), k(0, C), k(Y, D), Rate), true, L, []),
            ( member(N-A-B, Keys),
              npc_rate_of(M, Npcs, N, A, B, Rate, L),
              outcome_all_dirs(Table, K, N, A, B, C, D) ),
            RTerms).

% the first npc_rate clause (in source order) that gives a rate for (N, A, B)
npc_rate_of(M, Npcs, N, A, B, Rate, L) :-
    member(L-(H-Body), Npcs),
    copy_term(H-Body, H1-B1),
    (   H1 = npc_rate(N, A, R) -> true
    ;   H1 = npc_rate(N, A, B, R) ),
    once(M:B1), !,
    ( number(R), R >= 0 -> true ; throw(rd(bad_npc_rate, line(L, H1))) ),
    R > 0, Rate = R.

outcome_all_dirs(Table, K, N, A, B, C, D) :-
    findall(Dir-(C0-D0), member(a(N, Dir, A, B, C0, D0, _), Table), DOs),
    findall(O, member(_-O, DOs), Os0), sort(Os0, Os),
    length(DOs, ND),
    (   Os = [C-D], ND =:= K -> true
    ;   throw(rd(npc_action_depends_on_direction,
                 action(N, A, B)-'npc_rate needs one outcome for every direction; give the state a heading field and make turning its own action')) ).
