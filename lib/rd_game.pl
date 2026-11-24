:- module(rd_game, [ compile_game/3 ]).    % +Model, +CT, -Json (null if none)

/** <module> The game layer: cursors, keys, actions, meters and endings.

Like the painting tools (rd_tools), the game layer edits the board between
simulation slices and compiles to metadata in model.json. model.wasm and the
law of the simulation are unchanged; npc_rate, the one part that adds
reactions, is expanded before compilation (rd_npc). runtime/rd_game.mjs runs
the tick loop.

action(Name, Dir, A, B, C, D, Move).  the cursor's cell A and its neighbour B in
                                      direction Dir become C and D; Move: stay or
                                      follow (the cursor moves to B's site)
key(Key, Name, Dir, Guard).           the player's cursor applies Name when Guard
key(Cursor, Key, Name, Dir, Guard).   holds; Guard: pressed, released, held,
                                      repeat(DelayMs, IntervalMs), latest(Keys),
                                      cooldown(Ms), all(Gs), any(Gs), not(G)
key_code(Key, Code).                  browser key name (default: see default_code/2)
timer(Cursor, Ms, Name, Dir).         apply Name every Ms of game time
cursor(Id, Start).                    Start: at(X, Y) or first(Pattern)
follows(Id, Pattern).                 after each slice, if the state under the
                                      cursor does not match, move to the one
                                      matching site within one step, if unique
meter(Name, Spec).                    stock(Initial, Min, Max), count(Pattern),
                                      supply(Particle)
gain(Action, Meter, N).               add N when a player's Action changes the board
receipt(State, Meter, N, After).      each State cell adds N to Meter and becomes After
show(Meter, Style, Label, Corner).    number(Digits), bar(Max, Color), pips(Max, Color)
over(Result, Condition, Message).     win or lose; Condition: under(Cursor, Pattern),
                                      lost(Cursor), meter(M, Op, N) (Op: le, ge, eq),
                                      after(Ms), all(Cs), any(Cs), not(C)
level(Rows).  legend(Char, State).    the initial board, one atom per row
tick_rate(PerSecond).  sim_rate(PerSecond).   defaults 60 and 1.0

Clause order matters as in Prolog: actions and over/3 take the first clause
that answers; key/4,5 bindings fire in clause order within a tick.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_npc).
:- use_module(rd_tools).
:- use_module(library(lists)).
:- use_module(library(apply)).

compile_game(Model, CT, Json) :-
    model_hclauses(Model, hclauses(HCs, _)),
    (   \+ ( member(hc(H,_,_), HCs), functor(H, F, A), game_pred(F/A) )
    ->  Json = null
    ;   game_json(Model, CT, HCs, Json) ).

game_json(Model, CT, HCs, J) :-
    model_module(Model, M),
    model_option(Model, control(Wrapped), false),
    model_degree(Model, Deg),
    one(Model, HCs, tick_rate, 60, TickRate),
    one(Model, HCs, sim_rate, 1.0, SimRate),
    ( number(TickRate), TickRate > 0, number(SimRate), SimRate > 0 -> true
    ; rd_error(bad_game_rates, tick(TickRate)-sim(SimRate)) ),
    Ctx = ctx(Model, CT, Wrapped, TickRate),
    % actions
    findall(H-B, member(hc(H,B,_), HCs), All),
    include([H-_]>>functor(H, action, 7), All, ActCs),
    action_table(M, ActCs, Deg, Table),
    maplist(action_json(Ctx), Table, Actions),
    findall(N, member(a(N,_,_,_,_,_,_), Table), Ns0), sort(Ns0, Names),
    % gains, per action name
    answers_open(Model, HCs, gain(_, _, _), Gs),     % the action may be a pattern
    findall(_{ action: NS, meter: MS, n: G },
            ( member(N, Names), member(gain(P, Me, G), Gs), \+ P \= N,
              number(G), str(N, NS), str(Me, MS) ), Gains),
    % keys and timers
    answers(Model, HCs, key_code(_, _), KCs),
    answers(Model, HCs, key(_, _, _, _), K4),
    answers(Model, HCs, key(_, _, _, _, _), K5),
    findall(key(player, K, N, D, G), member(key(K, N, D, G), K4), Keys4),
    findall(key(C, K, N, D, G), member(key(C, K, N, D, G), K5), Keys5),
    append(Keys4, Keys5, KeysT),
    maplist(key_json(Ctx, KCs, Names), KeysT, Keys),
    answers(Model, HCs, timer(_, _, _, _), Ts),
    maplist(timer_json(Ctx, Names), Ts, Timers),
    % cursors
    answers_open(Model, HCs, cursor(_, _), Cs),
    answers_open(Model, HCs, follows(_, _), Fs),
    maplist(cursor_json(Ctx, Fs), Cs, Cursors),
    % meters, receipts, display, endings
    answers_open(Model, HCs, meter(_, _), Ms),
    maplist(meter_json(Ctx), Ms, Meters),
    answers_open(Model, HCs, receipt(_, _, _, _), Rs),
    maplist(receipt_json(Ctx), Rs, Receipts),
    answers(Model, HCs, show(_, _, _, _), Ss),
    maplist(show_json, Ss, Shows),
    answers_open(Model, HCs, over(_, _, _), Os),
    maplist(over_json(Ctx), Os, Overs),
    level_json(Model, CT, HCs, Wrapped, Level),
    control_mask(CT, Wrapped, Table, Mask),
    J = _{ tick_rate: TickRate, sim_rate: SimRate, control_mask: Mask,
           actions: Actions, gains: Gains, keys: Keys, timers: Timers,
           cursors: Cursors, meters: Meters, receipts: Receipts,
           show: Shows, over: Overs, level: Level }.

%% helpers

str(T, S) :- format(string(S), '~w', [T]).

% all answers of the clauses with this head, in clause order, ground
answers(Model, HCs, Template, As) :-
    answers_open(Model, HCs, Template, As),
    forall(member(A, As), ( ground(A) -> true ; rd_error(game_clause_not_ground, A) )).

% the same, allowing variables (patterns) in the answers
answers_open(Model, HCs, Template, As) :-
    model_module(Model, M), functor(Template, F, Ar),
    findall(H-B, ( member(hc(H,B,_), HCs), functor(H, F, Ar) ), Cs),
    % clause order between clauses; within one, the standard order of terms
    % (tabled answers come in no fixed order)
    run_bounded(Model,
        findall(As1, ( member(H-B, Cs), copy_term(H-B, T-B1), T = Template,
                       findall(T, M:B1, As0), sort(As0, As1) ), Ass),
        game(F/Ar)),
    append(Ass, As).

% the first answer of a one-argument fact, or Default
one(Model, HCs, F, Default, Value) :-
    T =.. [F, _], answers(Model, HCs, T, As),
    ( As = [A|_] -> arg(1, A, Value) ; Value = Default ).

code(CT, Wrapped, S, Str) :-
    ( Wrapped == true -> W = k(0, S) ; W = S ),
    ( catch(encode(CT, W, C), _, fail) -> true ; rd_error(game_state_not_a_cell, S) ),
    format(string(Str), '~w', [C]).

cases(ctx(Model, CT, Wrapped, _), P, Cases) :-
    ( Wrapped == true -> P1 = k(_, P) ; P1 = P ),
    pattern_cases(Model, CT, P1, true, Cases),
    ( Cases == [] -> rd_error(game_pattern_matches_no_state, P) ; true ).

ticks(TickRate, Ms, T) :-
    ( number(Ms), Ms >= 0 -> true ; rd_error(bad_game_time, Ms) ),
    T is max(1, round(Ms * TickRate / 1000)).

%% actions

action_json(ctx(_, CT, W, _), a(N, Dir, A, B, C, D, Mv),
            _{ name: NS, dir: Dir, a: As, b: Bs, c: Cs, d: Ds, move: MvS }) :-
    str(N, NS), maplist(code(CT, W), [A, B, C, D], [As, Bs, Cs, Ds]), atom_string(Mv, MvS).

%% keys

default_code(up, "ArrowUp").       default_code(down, "ArrowDown").
default_code(left, "ArrowLeft").   default_code(right, "ArrowRight").
default_code(space, " ").          default_code(enter, "Enter").

key_code_of(KCs, K, Code) :-
    (   member(key_code(K, C), KCs) -> atom_string(C, Code)
    ;   default_code(K, Code) -> true
    ;   atom_string(K, Code) ).

key_json(Ctx, KCs, Names, key(C, K, N, D, G),
         _{ cursor: CS, key: KS, code: Code, action: NS, dir: D, guard: GJ }) :-
    check_action(Names, N, key(K)),
    ( integer(D) -> true ; rd_error(key_direction_not_an_index, key(K, N, D)) ),
    str(C, CS), str(K, KS), str(N, NS),
    key_code_of(KCs, K, Code),
    guard_json(Ctx, KCs, G, GJ).

check_action(Names, N, Where) :-
    ( memberchk(N, Names) -> true ; rd_error(game_action_undefined, Where-N) ).

guard_json(_, _, pressed, _{ kind: "pressed" }) :- !.
guard_json(_, _, released, _{ kind: "released" }) :- !.
guard_json(_, _, held, _{ kind: "held" }) :- !.
guard_json(ctx(_,_,_,TR), _, repeat(D, I), _{ kind: "repeat", delay: DT, interval: IT }) :- !,
    ticks(TR, D, DT), ticks(TR, I, IT).
guard_json(_, KCs, latest(Ks), _{ kind: "latest", keys: Cs }) :- !,
    maplist(key_code_of(KCs), Ks, Cs).
guard_json(ctx(_,_,_,TR), _, cooldown(Ms), _{ kind: "cooldown", ticks: T }) :- !, ticks(TR, Ms, T).
guard_json(Ctx, KCs, all(Gs), _{ kind: "all", of: Js }) :- !, maplist(guard_json(Ctx, KCs), Gs, Js).
guard_json(Ctx, KCs, any(Gs), _{ kind: "any", of: Js }) :- !, maplist(guard_json(Ctx, KCs), Gs, Js).
guard_json(Ctx, KCs, not(G), _{ kind: "not", of: J }) :- !, guard_json(Ctx, KCs, G, J).
guard_json(_, _, G, _) :- rd_error(bad_key_guard, G).

timer_json(ctx(_,_,_,TR), Names, timer(C, Ms, N, D), _{ cursor: CS, ticks: T, action: NS, dir: D }) :-
    check_action(Names, N, timer(C)),
    ( integer(D) -> true ; rd_error(timer_direction_not_an_index, timer(C, N, D)) ),
    ticks(TR, Ms, T), str(C, CS), str(N, NS).

%% cursors

cursor_json(Ctx, Fs, cursor(Id, Start), _{ id: IdS, start: SJ, follows: FJ }) :-
    ( atomic(Id) -> str(Id, IdS) ; rd_error(bad_cursor_id, Id) ),
    (   Start = at(X, Y), integer(X), integer(Y) -> SJ = _{ at: [X, Y] }
    ;   Start = first(P) -> cases(Ctx, P, Cs), SJ = _{ first: Cs }
    ;   rd_error(bad_cursor_start, cursor(Id, Start)) ),
    (   member(follows(Id1, P2), Fs), Id1 == Id -> cases(Ctx, P2, FJ) ; FJ = null ).

%% meters

meter_json(Ctx, meter(N, Spec), J) :-
    ( atomic(N) -> str(N, NS) ; rd_error(bad_meter_name, N) ),
    (   Spec = stock(I, Lo, Hi), maplist(number, [I, Lo, Hi]), Lo =< I, I =< Hi
    ->  J = _{ name: NS, kind: "stock", initial: I, min: Lo, max: Hi }
    ;   Spec = count(P)
    ->  cases(Ctx, P, Cs), J = _{ name: NS, kind: "count", cases: Cs }
    ;   Spec = supply(P), Ctx = ctx(_, CT, W, _)
    ->  code(CT, W, P, C), J = _{ name: NS, kind: "supply", particle: C }
    ;   rd_error(bad_meter, meter(N, Spec)) ).

receipt_json(Ctx, receipt(S, Me, N, After), _{ cases: Cs, meter: MS, n: N, after: A }) :-
    Ctx = ctx(_, CT, W, _),
    ( number(N), atomic(Me), ground(After) -> true ; rd_error(bad_receipt, receipt(S, Me, N, After)) ),
    cases(Ctx, S, Cs), str(Me, MS), code(CT, W, After, A).

show_json(show(Me, Style, Label, Corner), _{ meter: MS, style: SJ, label: LS, corner: CS }) :-
    str(Me, MS), str(Label, LS),
    ( memberchk(Corner, [top_left, top_right, bottom_left, bottom_right]) -> str(Corner, CS)
    ; rd_error(bad_show_corner, Corner) ),
    (   Style = number(D), integer(D) -> SJ = _{ kind: "number", digits: D }
    ;   Style = bar(Mx, Col), number(Mx) -> str(Col, CoS), SJ = _{ kind: "bar", max: Mx, color: CoS }
    ;   Style = pips(Mx, Col), integer(Mx) -> str(Col, CoS), SJ = _{ kind: "pips", max: Mx, color: CoS }
    ;   rd_error(bad_show_style, Style) ).

%% endings

over_json(Ctx, over(R, Cond, Msg), _{ result: RS, message: MS, condition: CJ }) :-
    ( memberchk(R, [win, lose]) -> str(R, RS) ; rd_error(bad_over_result, R) ),
    str(Msg, MS), cond_json(Ctx, Cond, CJ).

cond_json(Ctx, under(C, P), _{ kind: "under", cursor: CS, cases: Cs }) :- !, str(C, CS), cases(Ctx, P, Cs).
cond_json(_, lost(C), _{ kind: "lost", cursor: CS }) :- !, str(C, CS).
cond_json(_, meter(M, Op, N), _{ kind: "meter", meter: MS, op: OS, n: N }) :- !,
    ( memberchk(Op, [le, ge, eq]), number(N) -> true ; rd_error(bad_meter_condition, meter(M, Op, N)) ),
    str(M, MS), str(Op, OS).
cond_json(ctx(_,_,_,TR), after(Ms), _{ kind: "after", ticks: T }) :- !, ticks(TR, Ms, T).
cond_json(Ctx, all(Cs), _{ kind: "all", of: Js }) :- !, maplist(cond_json(Ctx), Cs, Js).
cond_json(Ctx, any(Cs), _{ kind: "any", of: Js }) :- !, maplist(cond_json(Ctx), Cs, Js).
cond_json(Ctx, not(C), _{ kind: "not", of: J }) :- !, cond_json(Ctx, C, J).
cond_json(_, C, _) :- rd_error(bad_over_condition, C).

%% the level

level_json(Model, CT, HCs, W, J) :-
    answers(Model, HCs, level(_), Ls),
    (   Ls = [] -> J = null
    ;   Ls = [level(Rows)|_],
        ( is_list(Rows), Rows \== [] -> true ; rd_error(bad_level, Rows) ),
        maplist([R, S]>>( atom_string(R, S) ), Rows, RowS),
        answers(Model, HCs, legend(_, _), Leg),
        ( Leg = [legend(F, _)|_] -> true ; rd_error(level_without_legend, Rows) ),
        findall(Ch-Code, ( member(legend(Ch0, S), Leg), atom_string(Ch0, Ch), code(CT, W, S, Code) ), Pairs),
        forall(( member(R, RowS), string_chars(R, Cs), member(C, Cs) ),
               ( atom_string(C, CS), memberchk(CS-_, Pairs) -> true ; rd_error(level_char_without_legend, C) )),
        findall([Ch, Co], member(Ch-Co, Pairs), LegD),
        atom_string(F, FS),
        J = _{ rows: RowS, legend: LegD, fill: FS } ).

% The control bit's mask: the codes of k(1, S) and k(0, S) differ by it for
% every state (checked on the states the actions name).
control_mask(_, false, _, "0") :- !.
control_mask(CT, true, Table, Mask) :-
    findall(S, ( member(a(_,_,A,B,C,D,_), Table), member(S, [A,B,C,D]) ), Ss0), sort(Ss0, Ss),
    ( Ss = [S0|_] -> true ; rd_error(npc_rate_without_actions, none) ),
    encode(CT, k(0, S0), C0), encode(CT, k(1, S0), C1), X is C0 xor C1,
    forall(member(S, Ss), ( encode(CT, k(0, S), A0), encode(CT, k(1, S), A1),
                            A1 =:= A0 \/ X, A0 /\ X =:= 0 -> true ; rd_error(control_bit_not_a_field, S) )),
    format(string(Mask), '~w', [X]).
