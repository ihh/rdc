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
level(Rows).  legend(Char, State).    the initial board, one atom per row; or
level_size(W, H).  level_cell(X, Y, State).   a generated one (first clause wins)
tick_rate(PerSecond).  sim_rate(PerSecond).   defaults 60 and 1.0
npc_under_cursor(Name).               the npc_rate presses of Name go on under a cursor
input_key(Input, Key).                input(Input, V) in a rate is 1 while Key is held
stamp(Name, Dir, Cells, Move).        all or nothing: each c(DX, DY, From, To) in Cells,
                                      relative to the cursor, matches From and becomes
                                      To (which may use From's variables); Move: stay
                                      or to(DX, DY)
sweep(Name, Dir).                     apply action Name to every site at once, against
                                      the board as it was; writes to the neighbour win
shift(Name, Row, Dir).                rotate row Row one cell east or west, cursors too
ray(Range, Pattern)                   a key guard: Pattern lies within Range in the
                                      binding's direction, with only transparent cells
                                      before it
transparent(Pattern).                 cells that sight and rays pass (default: all)
sight(Id, Radius).  remember(Id).     draw only what the cursor can see; remember: and,
                                      dimmed, what it has seen
turns(Id).                            the world waits for a key at each update of the
                                      cursor's cell: its clock (clock/2,3), or else an
                                      exponential wait at its state's action-attempt
                                      rate (from npc_rate), as an NPC of that state
                                      would update; with neither, the world does not wait
rotate(Pattern, Dir).                 turn a state's icon toward Dir (icons face up);
rotate(Pattern, Dir, Degrees).        Degrees turns art that faces elsewhere
place(Name, Dir, Particle).           a placement into the cursor's neighbour, as the
                                      painting tools place: overwrites/2 and supply/3
heading(State, Dir).                  the direction a key with Dir = own uses
                                      (default: the one direction an action has for
                                      the state under the cursor)
respawn(Id, Pattern, Residue, Spawn, Site).  when the state under the cursor matches
                                      Pattern: write Residue there (it may share
                                      Pattern's variables), Spawn at Site (at(X, Y)
                                      or start), and move the cursor there
lives(Id, Meter).                     each respawn takes one from Meter; none at 0
view(Id, Radius).                     show only the (2R+1)^2 window around the cursor
icon(Pattern, Icon).  icon(Pattern, Icon, Color).   draw cells as an SVG icon:
                                      'lorc/ghost' (game-icons.net, CC BY 3.0) or
                                      url(Address); first matching clause wins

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
    answers(Model, HCs, place(_, _, _), Pls),
    findall(_{ name: NS, dir: Dr, particle: PC },
            ( member(place(N, Dr, P), Pls), str(N, NS), code(CT, Wrapped, P, PC),
              ( integer(Dr) -> true ; rd_error(place_direction_not_an_index, place(N, Dr, P)) ) ), Places),
    answers_open(Model, HCs, stamp(_, _, _, _), Sts),
    maplist(stamp_json(Ctx, M), Sts, Stamps),
    answers(Model, HCs, sweep(_, _), Sws),
    findall(_{ name: NS, dir: D }, ( member(sweep(N, D), Sws), str(N, NS),
                                    ( memberchk(a(N,_,_,_,_,_,_), Table) -> true ; rd_error(sweep_action_undefined, N) ) ), Sweeps),
    answers(Model, HCs, shift(_, _, _), Shs),
    findall(_{ name: NS, row: Y, dir: D }, ( member(shift(N, Y, D), Shs), str(N, NS), integer(Y),
                                            ( model_world(Model, world(_, _, Offs, _)), nth0(D, Offs, d(DX, 0)), abs(DX) =:= 1 -> true
                                            ; rd_error(shift_direction_not_horizontal, shift(N, Y, D)) ) ), Shifts),
    findall(N, ( member(a(N,_,_,_,_,_,_), Table) ; member(place(N,_,_), Pls) ; member(stamp(N,_,_,_), Sts)
               ; member(sweep(N,_), Sws) ; member(shift(N,_,_), Shs) ), Ns0), sort(Ns0, Names),
    answers(Model, HCs, heading(_, _), Hds),
    findall([C, D], ( member(heading(S, D), Hds), code(CT, Wrapped, S, C) ), Headings),
    % gains, per action name
    answers_open(Model, HCs, gain(_, _, _), Gs),     % the action may be a pattern
    findall(_{ action: NS, meter: MS, n: G },
            ( member(N, Names), member(gain(P, Me, G), Gs), \+ P \= N,
              number(G), str(N, NS), str(Me, MS) ), Gains),
    % keys and timers
    answers(Model, HCs, key_code(_, _), KCs),
    % (a guard's ray pattern may hold variables; everything else is ground)
    answers_open(Model, HCs, key(_, _, _, _), K4),
    answers_open(Model, HCs, key(_, _, _, _, _), K5),
    forall(( member(KT, K4) ; member(KT, K5) ),
           ( KT =.. [key|KAs], append(KFix, [KG], KAs), ground(KFix), ground_but_rays(KG) -> true
           ; rd_error(game_clause_not_ground, KT) )),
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
    answers_open(Model, HCs, respawn(_, _, _, _, _), Rsp),
    maplist(respawn_json(Ctx, M), Rsp, Respawns),
    answers(Model, HCs, lives(_, _), Lvs),
    findall(_{ cursor: IS, meter: MS }, ( member(lives(I, Me), Lvs), str(I, IS), str(Me, MS) ), Lives),
    answers(Model, HCs, input_key(_, _), IKs),
    findall(_{ input: IS, code: Code }, ( member(input_key(I, K), IKs), str(I, IS), key_code_of(KCs, K, Code) ), InputKeys),
    answers_open(Model, HCs, transparent(_), Trs),
    findall(TC, ( member(transparent(TP), Trs), cases(Ctx, TP, TCs), member(TC, TCs) ), Transp),
    ( Trs == [] -> TranspJ = null ; TranspJ = Transp ),
    answers(Model, HCs, sight(_, _), Sgs),
    answers(Model, HCs, remember(_), Rms),
    findall(_{ cursor: IS, radius: Rd, remember: Mem },
            ( member(sight(I, Rd), Sgs), integer(Rd), Rd >= 1, str(I, IS),
              ( memberchk(remember(I), Rms) -> Mem = true ; Mem = false ) ), Sights),
    % turns(Id): the world waits for the player at each update of Id's cell
    one(Model, HCs, turns, null, Turns),
    (   Turns == null -> TurnsJ = null
    ;   atomic(Turns), \+ number(Turns), memberchk(cursor(Turns, _), Cs) -> str(Turns, TurnsJ)
    ;   rd_error(turns_needs_a_cursor, turns(Turns)-'turns(Id) names a cursor; the length of a turn is the clock of its cell (clock/2,3)') ),
    answers_open(Model, HCs, rotate(_, _), Rots2),
    answers_open(Model, HCs, rotate(_, _, _), Rots3),
    findall(rotate(P, D, 0), member(rotate(P, D), Rots2), Rots2a), append(Rots2a, Rots3, Rots),
    rotate_json(Ctx, M, Rots, Rotations),
    answers(Model, HCs, view(_, _), Vws),
    scroll_json(Model, HCs, Wrapped, CT, Vws, Scroll, Strip),
    findall(_{ cursor: IS, radius: Rd }, ( member(view(I, Rd), Vws), integer(Rd), Rd >= 1, str(I, IS) ), Views),
    % with turns/1: the update rate of a player without a clock, by state
    findall(L-(H-B), ( member(hc(H, B, L), HCs), ( functor(H, npc_rate, 3) ; functor(H, npc_rate, 4) ) ), Npcs),
    npc_attempt_rates(M, Npcs, Table, Deg, ARs),
    findall([C, R], ( member(A-R, ARs), code(CT, Wrapped, A, C) ), UpdateRates),
    % ... and the states with a declared clock (clock/2,3), whose clock it is
    ( Wrapped == true -> CellG = base_cell(S0), Pat = k(_, S0) ; CellG = cell(S0), Pat = S0 ),
    findall(H-B, ( member(hc(H, B, _), HCs), ( functor(H, clock, 2) ; functor(H, clock, 3) ) ), ClkCs),
    run_bounded(Model, findall(S0, ( M:CellG, once(( member(H-B, ClkCs), copy_term(H-B, H1-B1),
                                                     arg(1, H1, Pat1), Pat1 = Pat, M:B1 )) ), CS0), clocked_states),
    sort(CS0, CSs), findall(C, ( member(S1, CSs), code(CT, Wrapped, S1, C) ), Clocked),
    level_json(Model, CT, HCs, Wrapped, Level),
    control_mask(CT, Wrapped, Table, Mask),
    J = _{ tick_rate: TickRate, sim_rate: SimRate, control_mask: Mask,
           actions: Actions, places: Places, headings: Headings, gains: Gains,
           keys: Keys, timers: Timers, respawns: Respawns, lives: Lives, views: Views,
           stamps: Stamps, sweeps: Sweeps, shifts: Shifts, input_keys: InputKeys,
           transparent: TranspJ, sights: Sights, turns: TurnsJ, update_rates: UpdateRates, clocked: Clocked, rotations: Rotations,
           scroll: Scroll, strip: Strip,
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

ground_but_rays(ray(_, _)) :- !.
ground_but_rays(G) :- compound(G), G =.. [F|As], memberchk(F, [all, any, not]), !,
    ( F == not -> As = [A], ground_but_rays(A) ; As = [L], is_list(L), maplist(ground_but_rays, L) ).
ground_but_rays(G) :- ground(G).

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
         _{ cursor: CS, key: KS, code: Code, action: NS, dir: DJ, guard: GJ }) :-
    check_action(Names, N, key(K)),
    ( integer(D) -> DJ = D ; D == own -> DJ = "own" ; rd_error(key_direction_not_an_index, key(K, N, D)) ),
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
guard_json(Ctx, _, ray(Range, P), _{ kind: "ray", range: Range, cases: Cs }) :- !,
    ( integer(Range), Range >= 1 -> true ; rd_error(bad_ray_range, Range) ),
    cases(Ctx, P, Cs).
guard_json(Ctx, KCs, all(Gs), _{ kind: "all", of: Js }) :- !, maplist(guard_json(Ctx, KCs), Gs, Js).
guard_json(Ctx, KCs, any(Gs), _{ kind: "any", of: Js }) :- !, maplist(guard_json(Ctx, KCs), Gs, Js).
guard_json(Ctx, KCs, not(G), _{ kind: "not", of: J }) :- !, guard_json(Ctx, KCs, G, J).
guard_json(_, _, G, _) :- rd_error(bad_key_guard, G).

timer_json(ctx(_,_,_,TR), Names, timer(C, Ms, N, D), _{ cursor: CS, ticks: T, action: NS, dir: DJ }) :-
    check_action(Names, N, timer(C)),
    ( integer(D) -> DJ = D ; D == own -> DJ = "own" ; rd_error(timer_direction_not_an_index, timer(C, N, D)) ),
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

% After may use S's variables: tabulated over the states S matches.
receipt_json(ctx(Model, CT, W, _), receipt(S, Me, N, After), _{ map: Pairs, meter: MS, n: N }) :-
    ( number(N), atomic(Me) -> true ; rd_error(bad_receipt, receipt(S, Me, N, After)) ),
    model_module(Model, M),
    ( W == true -> CellG = base_cell(S) ; CellG = cell(S) ),
    run_bounded(Model, findall(S-After, ( M:CellG, ground(After) ), SA0), receipt), sort(SA0, SA),
    ( SA == [] -> rd_error(receipt_matches_no_state, S) ; true ),
    length(SA, NS), ( NS =< 65536 -> true ; rd_error(receipt_table_over_budget, S) ),
    findall([SC, AC], ( member(S1-A1, SA), code(CT, W, S1, SC), code(CT, W, A1, AC) ), Pairs),
    str(Me, MS).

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
cond_json(_, offscreen(C), _{ kind: "offscreen", cursor: CS }) :- !, str(C, CS).
cond_json(_, meter(M, Op, N), _{ kind: "meter", meter: MS, op: OS, n: N }) :- !,
    ( memberchk(Op, [le, ge, eq]), number(N) -> true ; rd_error(bad_meter_condition, meter(M, Op, N)) ),
    str(M, MS), str(Op, OS).
cond_json(ctx(_,_,_,TR), after(Ms), _{ kind: "after", ticks: T }) :- !, ticks(TR, Ms, T).
cond_json(Ctx, all(Cs), _{ kind: "all", of: Js }) :- !, maplist(cond_json(Ctx), Cs, Js).
cond_json(Ctx, any(Cs), _{ kind: "any", of: Js }) :- !, maplist(cond_json(Ctx), Cs, Js).
cond_json(Ctx, not(C), _{ kind: "not", of: J }) :- !, cond_json(Ctx, C, J).
cond_json(_, C, _) :- rd_error(bad_over_condition, C).

%% stamps

% Each template cell maps the base states its From pattern admits to To,
% tabulated over the states (To may use From's variables).
stamp_json(ctx(Model, CT, W, _), M, stamp(N, D, Cells, Move), _{ name: NS, dir: D, cells: CJ, move: MJ }) :-
    str(N, NS),
    ( integer(D) -> true ; rd_error(stamp_direction_not_an_index, stamp(N, D)) ),
    ( is_list(Cells), Cells \== [] -> true ; rd_error(bad_stamp_cells, stamp(N, Cells)) ),
    maplist(stamp_cell(Model, M, CT, W, N), Cells, CJ),
    (   Move == stay -> MJ = "stay"
    ;   Move = to(DX, DY), integer(DX), integer(DY) -> MJ = [DX, DY]
    ;   rd_error(bad_stamp_move, stamp(N, Move)) ).

stamp_cell(Model, M, CT, W, N, c(DX, DY, From, To), _{ dx: DX, dy: DY, map: Pairs }) :- !,
    ( integer(DX), integer(DY) -> true ; rd_error(bad_stamp_offset, stamp(N, DX-DY)) ),
    ( W == true -> CellG = base_cell(From) ; CellG = cell(From) ),
    run_bounded(Model, findall(From-To, ( M:CellG, ground(To) ), FT0), stamp),
    sort(FT0, FT), length(FT, NF),
    ( NF =< 65536 -> true ; rd_error(stamp_table_over_budget, stamp(N)) ),
    ( FT == [] -> rd_error(stamp_cell_matches_no_state, stamp(N, c(DX, DY, From, To))) ; true ),
    findall([FC, TC], ( member(F1-T1, FT), code(CT, W, F1, FC), code(CT, W, T1, TC) ), Pairs).
stamp_cell(_, _, _, _, N, C, _) :- rd_error(bad_stamp_cell, stamp(N, C)).

%% scrolling

scroll_json(Model, HCs, W, CT, Vws, Scroll, Strip) :-
    answers(Model, HCs, scroll(_, _), Scs),
    (   Scs == [] -> Scroll = null, Strip = null
    ;   Scs = [scroll(D, Sp)|_],
        ( Vws \== [] -> true ; rd_error(scroll_needs_a_view, scroll(D, Sp)) ),
        model_world(Model, world(_, _, Offs, _)),
        ( integer(D), nth0(D, Offs, d(DX, DY)), ( DY =:= 0, abs(DX) =:= 1 ; DX =:= 0, abs(DY) =:= 1 ) -> true
        ; rd_error(scroll_direction_not_along_an_axis, D) ),
        ( number(Sp), Sp > 0 -> true ; rd_error(bad_scroll_speed, Sp) ),
        Scroll = _{ dir: D, speed: Sp },
        answers(Model, HCs, strip_size(_), SSz),
        (   SSz == [] -> Strip = null
        ;   SSz = [strip_size(L)|_],
            ( model_world(Model, world(_, _, _, facts(_, _, sheared(_)))) -> rd_error(strip_on_a_sheared_world, L) ; true ),
            ( integer(L), L >= 1 -> true ; rd_error(bad_strip_size, L) ),
            answers(Model, HCs, level_size(_, _), LS), answers(Model, HCs, level(_), Lv),
            board_side(LS, Lv, N),
            Vws = [view(_, R)|_],
            ( N >= 2 * R + 5 -> true ; rd_error(board_too_small_for_strip, board(N)-view(R)) ),
            model_module(Model, M),
            findall(B-Bd, ( member(hc(Hd, Bd, _), HCs), functor(Hd, strip_cell, 3), B = Hd ), SCs),
            findall(C, ( between(1, L, U1), U is U1 - 1, between(1, N, V1), V is V1 - 1,
                         ( first_strip_cell(Model, M, SCs, U, V, S) -> true ; rd_error(strip_cell_missing, U-V) ),
                         code(CT, W, S, C) ), Cells),
            Strip = _{ length: L, across: N, cells: Cells } ) ).

% the board's side (levels are padded to a square)
board_side([level_size(Wd, H)|_], _, N) :- !, N is max(3, max(Wd, H)).
board_side(_, [level(Rows)|_], N) :- !, length(Rows, H),
    foldl([R, M0, M1]>>( atom_length(R, Len), M1 is max(M0, Len) ), Rows, 0, Wd), N is max(3, max(Wd, H)).
board_side(_, _, _) :- rd_error(strip_needs_a_level, none).

first_strip_cell(Model, M, SCs, U, V, S) :-
    member(strip_cell(U1, V1, S1)-B, SCs), copy_term(strip_cell(U1, V1, S1)-B, strip_cell(U, V, S)-B1),
    run_bounded(Model, findall(S, once(M:B1), [S]), strip_cell), !,
    ( ground(S) -> true ; rd_error(strip_cell_not_ground, U-V) ).

%% rotation of icons

rotate_json(_, _, [], null) :- !.
rotate_json(ctx(Model, CT, W, _), M, Rots, Pairs) :-
    ( W == true -> CellG = base_cell(S) ; CellG = cell(S) ),
    run_bounded(Model, findall(S, M:CellG, Ss0), rotate), sort(Ss0, Ss),
    length(Ss, NS), ( NS =< 65536 -> true ; rd_error(rotate_table_over_budget, NS) ),
    findall([C, D, Deg], ( member(S, Ss), once(( member(rotate(P, D, Deg), Rots), \+ S \= P, S = P, integer(D), number(Deg) )),
                           code(CT, W, S, C) ), Pairs).

%% respawn

% The residue is a function of the state under the cursor: tabulated over the
% states that match the pattern.
respawn_json(ctx(Model, CT, W, _), M, respawn(Id, P, Res, Spawn, Site),
             _{ cursor: IS, residue: Pairs, spawn: SC, site: SJ }) :-
    str(Id, IS),
    ( W == true -> CellG = base_cell(P) ; CellG = cell(P) ),
    run_bounded(Model, findall(P-Res, ( M:CellG, ground(Res) ), PRs0), respawn),
    sort(PRs0, PRs),
    ( PRs == [] -> rd_error(respawn_pattern_matches_no_state, P) ; true ),
    length(PRs, NP), ( NP =< 65536 -> true ; rd_error(respawn_table_over_budget, NP) ),
    findall([PC, RC], ( member(P1-R1, PRs), code(CT, W, P1, PC), code(CT, W, R1, RC) ), Pairs),
    ( ground(Spawn) -> code(CT, W, Spawn, SC) ; rd_error(respawn_spawn_not_ground, Spawn) ),
    (   Site == start -> SJ = "start"
    ;   Site = at(X, Y), integer(X), integer(Y) -> SJ = [X, Y]
    ;   rd_error(bad_respawn_site, Site) ).

%% the level

% Either rows of characters with a legend, or a size and a state per site
% (computed, for generated levels). Both become the codes of all W x H sites,
% row by row.
level_json(Model, CT, HCs, W, J) :-
    answers(Model, HCs, level(_), Ls),
    answers(Model, HCs, level_size(_, _), LSz),
    (   Ls = [level(Rows)|_]
    ->  ( is_list(Rows), Rows \== [] -> true ; rd_error(bad_level, Rows) ),
        maplist([R, Cs]>>( atom_chars(R, Cs) ), Rows, CharRows),
        answers(Model, HCs, legend(_, _), Leg),
        ( Leg = [legend(Fill, _)|_] -> true ; rd_error(level_without_legend, Rows) ),
        findall(Ch-S, member(legend(Ch, S), Leg), Pairs),
        length(Rows, H), foldl([Cs, M0, M1]>>( length(Cs, L), M1 is max(M0, L) ), CharRows, 0, Wd),
        findall(S, ( between(1, H, Y), nth1(Y, CharRows, Cs), between(1, Wd, X),
                     ( nth1(X, Cs, Ch) -> true ; Ch = Fill ),
                     ( memberchk(Ch-S, Pairs) -> true ; rd_error(level_char_without_legend, Ch) ) ), States)
    ;   LSz = [level_size(Wd, H)|_]
    ->  ( integer(Wd), integer(H), Wd >= 1, H >= 1, Wd * H =< 1 << 20 -> true ; rd_error(bad_level_size, Wd-H) ),
        model_module(Model, M),
        findall(B-Bd, ( member(hc(Hd, Bd, _), HCs), functor(Hd, level_cell, 3), B = Hd ), LCs),
        findall(S, ( between(0, H, Y0), Y0 < H, between(0, Wd, X0), X0 < Wd,
                     ( first_level_cell(Model, M, LCs, X0, Y0, S) -> true ; rd_error(level_cell_missing, X0-Y0) ) ),
                States)
    ;   States = [] ),
    (   States == [] -> J = null
    ;   maplist(code(CT, W), States, Codes),
        J = _{ width: Wd, height: H, cells: Codes } ).

first_level_cell(Model, M, LCs, X, Y, S) :-
    member(level_cell(X1, Y1, S1)-B, LCs), copy_term(level_cell(X1, Y1, S1)-B, level_cell(X, Y, S)-B1),
    run_bounded(Model, findall(S, once(M:B1), [S]), level_cell), !,
    ( ground(S) -> true ; rd_error(level_cell_not_ground, X-Y) ).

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
