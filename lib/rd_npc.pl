:- module(rd_npc, [ control_wrap/3,     % +Terms, -Terms1, -Wrapped
                    action_table/4,     % +Module, +Clauses, +Degree, -Table
                    npc_rclauses/6,     % +Module, +Terms, +Table, +Degree, -RTerms, -DirClauses
                    game_pred/1,        % ?Name/Arity
                    npc_attempt_rates/5 % +Module, +NpcClauses, +Table, +Degree, -State-Rate pairs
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
game_pred(place/3). game_pred(heading/2). game_pred(respawn/5). game_pred(lives/2).
game_pred(view/2). game_pred(icon/2). game_pred(icon/3).
game_pred(level_size/2). game_pred(level_cell/3).
game_pred(npc_under_cursor/1). game_pred(input_key/2). game_pred(stamp/4). game_pred(sweep/2).
game_pred(shift/3). game_pred(transparent/1). game_pred(sight/2). game_pred(remember/1).
game_pred(turns/1). game_pred(rotate/2). game_pred(rotate/3).
game_pred(scroll/2). game_pred(strip_size/1). game_pred(strip_cell/3).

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
% For each (Name, A) with a positive npc rate, one of two cases:
%
% * Direction-free: for every B, the action is defined in every direction
%   with one outcome (C, D). Then r(k(0, A), k(Y, B), k(0, C), k(Y, D), Rate)
%   makes every bond of an A cell propose it at Rate: a random player pressing
%   each direction key at Rate.
% * Headed: the action is defined for A in one direction Dh only (the state
%   carries its heading). Then the clause has rate Rate / deg, and A gets the
%   direction weights dir(A, Dh, 1), dir(A, _, 0), placed before the model's
%   own dir/3 clauses: all of A's hazard goes to the bond toward Dh, Rate in
%   total, as if a player pressed the heading's key at Rate. The weights apply
%   to every rule A initiates.
%
% Anything else depends on a direction r/5 cannot see and is rejected.

npc_rclauses(M, Terms, Table, K, RTerms, DirHCs) :-
    nb_setval(rd_npc_terms, Terms),
    findall(L-(H-B), ( member(t(H, B, L, _), Terms),
                       ( functor(H, npc_rate, 3) ; functor(H, npc_rate, 4) ) ), Npcs),
    findall(N-A, member(a(N, _, A, _, _, _, _), Table), NAs0), sort(NAs0, NAs),
    foldl(npc_group(M, Npcs, Table, K), NAs, []-[], RRev-Heads),
    reverse(RRev, RTerms),
    sort(Heads, HeadSet),
    forall(( member(A-D1, HeadSet), member(A2-D2, HeadSet), A == A2, D1 \== D2 ),
           throw(rd(npc_headings_disagree, A-[D1, D2]))),
    findall(Hc, ( member(A-Dh, HeadSet),
                  ( Hc = hc(dir(k(_, A), Dh, 1), true, 0) ; Hc = hc(dir(k(_, A), _, 0), true, 0) ) ),
            DirHCs).

% npc_under_cursor(Name): the action's random presses go on under a cursor:
% the generated clause copies the initiating site's bit instead of requiring 0.
npc_bit(Terms, N, X) :-
    ( member(t(npc_under_cursor(N1), true, _, _), Terms), N1 == N -> true ; X = 0 ).

npc_group(M, Npcs, Table, K, N-A, R0-H0, R-H) :-
    findall(B, member(a(N, _, A, B, _, _, _), Table), Bs0), sort(Bs0, Bs),
    findall(B-Rate, ( member(B, Bs), npc_rate_of(M, Npcs, N, A, B, Rate, _) ), BRs),
    (   BRs == [] -> R = R0, H = H0
    ;   findall(Dir, member(a(N, Dir, A, _, _, _, _), Table), Ds0), sort(Ds0, Ds),
        (   forall(member(B-_, BRs), free_outcome(Table, K, N, A, B, _, _))
        ->  findall(t(r(k(X, A), k(Y, B), k(X, C), k(Y, D), Rate), true, 0, []),
                    ( member(B-Rate, BRs), free_outcome(Table, K, N, A, B, C, D), nb_getval(rd_npc_terms, Ts), npc_bit(Ts, N, X) ), New),
            H = H0
        ;   Ds = [Dh]
        ->  findall(t(r(k(X, A), k(Y, B), k(X, C), k(Y, D), R1), true, 0, []),
                    ( member(B-Rate, BRs), member(a(N, Dh, A, B, C, D, _), Table), R1 is Rate / K,
                      nb_getval(rd_npc_terms, Ts), npc_bit(Ts, N, X) ), New),
            H = [A-Dh|H0]
        ;   throw(rd(npc_action_depends_on_direction,
                     action(N, A)-'npc_rate needs one outcome in every direction, or one direction per state (a heading)')) ),
        append(New, R0, R) ).

% the first npc_rate clause (in source order) that gives a rate for (N, A, B)
npc_rate_of(M, Npcs, N, A, B, Rate, L) :-
    member(L-(H-Body), Npcs),
    copy_term(H-Body, H1-B1),
    (   H1 = npc_rate(N, A, R) -> true
    ;   H1 = npc_rate(N, A, B, R) ),
    once(M:B1), !,
    ( number(R), R >= 0 -> true ; throw(rd(bad_npc_rate, line(L, H1))) ),
    R > 0, Rate = R.

free_outcome(Table, K, N, A, B, C, D) :-
    findall(Dir-(O1-O2), member(a(N, Dir, A, B, O1, O2, _), Table), DOs),
    findall(O, member(_-O, DOs), Os0), sort(Os0, [C-D]),
    length(DOs, K).

%!  npc_attempt_rates(+M, +Npcs, +Table, +K, -Pairs)
%   For each state, the rate at which an NPC in it attempts its actions: for
%   each action with a positive npc rate, the rate times the number of
%   directions the action has for the state (all of them for a direction-free
%   action, one for a heading), summed over the actions. Where the rate
%   depends on the neighbour (npc_rate/4), its largest value. With turns/1, a
%   player in that state without a clock gets updates at this rate.
%   Npcs: [Line-(Head-Body), ...] of the npc_rate/3,4 clauses.
npc_attempt_rates(M, Npcs, Table, _K, Pairs) :-
    findall(N-A, member(a(N, _, A, _, _, _, _), Table), NAs0), sort(NAs0, NAs),
    findall(A-R, ( member(N-A, NAs),
                   findall(Rt, ( member(a(N, _, A, B, _, _, _), Table), npc_rate_of(M, Npcs, N, A, B, Rt, _) ), Rts),
                   Rts \== [], max_list(Rts, Rmax),
                   findall(D, member(a(N, D, A, _, _, _, _), Table), Ds0), sort(Ds0, Ds), length(Ds, ND),
                   R is Rmax * ND ), ARs),
    findall(A, member(A-_, ARs), As0), sort(As0, As),
    findall(A-Sum, ( member(A, As), aggregate_all(sum(R), member(A-R, ARs), Sum) ), Pairs).
