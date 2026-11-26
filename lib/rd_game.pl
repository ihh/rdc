:- module(rd_game, [ compile_game/3,       % +Model, +CT, -Json (null if none)
                     key_goals/3 ]).       % +Model, +HCs, -[key(Key, Guard, Goal)]

/** <module> The game layer: triggers, keys, meters and display.

Like the painting tools (rd_tools), the game layer edits the board between
simulation slices and compiles to metadata in model.json. model.wasm and the
law of the simulation are unchanged. A command is an ordinary relation the
model defines: an NPC's reaction calls it, and a key's goal applies it at a
cursor (keypress/3 in models/lib/game.pl); the player is a state without such
reactions. runtime/rd_game.mjs runs the tick loop, and rd_play runs the
triggers' Prolog while the game is played.

Triggers (ordinary Prolog, run when the game starts, when a clock rings or
when a key's guard holds; effects apply if the goal succeeds, all or none;
a straight-line body runs as a compiled program, rd_pattern):
begin :- Body.                        when the game starts, each clause in order
happen(Shape, Owner, Rate) :- Body.   a clock for Owner with gamma waits of shape
                                      Shape (inf: regular; 1: exponential) and mean
                                      1/Rate; clauses ringing together run in order
paint(Tool, X, Y) :- Body.            a painting tool written in Prolog, beside the
                                      built-in ones: each name is a palette entry, and
                                      the body runs at each site its brush or spray covers
key(Key, Guard, Goal).                Goal runs when Guard holds; the answers of key/3
                                      are found at compile time. Guard: pressed,
                                      released, held, repeat(DelayMs, IntervalMs),
                                      latest(Keys), cooldown(Ms), all(Gs), any(Gs), not(G)
Effects, callable in a trigger:
write(X, Y, State)                    write a cell
place(Cursor, X, Y)                   put a cursor on a site (making it, the first time)
gain(Meter, N)                        add N to a meter (also in reactions: when that
                                      outcome fires; outcomes with different effects
                                      are different events)
move(Cursor)                          in a reaction: when that outcome fires on the
                                      cursor's site, the cursor moves to the other (in
                                      a trigger, under keypress/3: likewise, for its two cells)
say(Text)                             a message the player must acknowledge; the world runs
pause(Text)                           likewise, and the world waits until it is acknowledged
finish(Text)                          the game ends, showing Text
Reads, in a trigger:
read(X, Y, State)                     the board (X, Y unbound: every matching site)
locate(Cursor, X, Y)                  where a cursor is
measure(Meter, Value)                 a meter's value
playing(Cursor)                       in a key goal: the cursor its channel plays (a
                                      channel is who is acting; by default one per
                                      cursor, of its name; the viewer's is player)
stage(S)                              the trainer's curriculum stage (1 in play)
count_type(Pattern, N)                the number of sites in states matching Pattern

drive(Policy, State, Features).       which agent policy plays a state, and what it
                                      knows of itself (agent_training_plan.md)
reward(Channel, Meter).               the meter an agent on that channel maximizes
key_code(Key, Code).                  browser key name (default: see default_code/2)
meter(Name, Spec).                    stock(Initial, Min, Max), count(Pattern),
                                      supply(Particle)
show(Meter, Style, Label, Corner).    number(Digits), bar(Max, Color), pips(Max, Color)
world_size(W, H).                     the board (sites nothing writes hold the first state)
input_key(Input, Key).                input(Input, V) in a rate is 1 while Key is held
transparent(Pattern).                 cells that sight passes (default: all)
sight(Id, Radius).  remember(Id).     draw only what the cursor can see; remember: and,
                                      dimmed, what it has seen
turns(Id).                            the world waits for a key at each update of the
                                      cursor's cell: the events of its state's clock
                                      (clock/2,3; shape 1 for exponential waits); a
                                      state without one is not waited for
rotate(Pattern, Dir).                 turn a state's icon toward Dir (icons face up);
rotate(Pattern, Dir, Degrees).        Degrees turns art that faces elsewhere
view(Id, Radius).                     show only the (2R+1)^2 window around the cursor
icon(Pattern, Icon).  icon(Pattern, Icon, Color).   draw cells as an SVG icon:
                                      'lorc/ghost' (game-icons.net, CC BY 3.0) or
                                      url(Address); first matching clause wins

Time: a rate of 1 is once a second of real time; the game ticks 60 times a
second. Rescaling a game's speed is ordinary Prolog: multiply its rates.

Clause order matters as in Prolog: key/3 bindings run in clause order within
a tick.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_actions).
:- use_module(rd_pattern).
:- use_module(rd_tools).
:- use_module(library(lists)).
:- use_module(library(apply)).

compile_game(Model, CT, Json) :-
    model_hclauses(Model, hclauses(HCs, _)),
    % a game: a game predicate, or a reaction whose rest runs when it fires
    (   \+ ( member(hc(H,_,_), HCs), functor(H, F, A), game_pred(F/A) ),
        \+ ( model_rclauses(Model, RCs), member(RC, RCs), sub_term(X, RC), compound(X), X = '$defer'(_) )
    ->  Json = null
    ;   game_json(Model, CT, HCs, Json) ).

game_json(Model, CT, HCs, J) :-
    model_module(Model, M),
    Ctx = ctx(Model, CT, 60),                  % ticks per second (runtime/rd_game.mjs TICKS)
    % keys: key(Key, Guard, Goal), whose answers are found now; each Goal runs
    % as a trigger when its guard holds (rd_play, in the same order)
    answers(Model, HCs, key_code(_, _), KCs),
    key_goals(Model, HCs, KeysT),
    maplist(key_json(Ctx, KCs, M), KeysT, Keys),
    % triggers: begin/0, and happen(Shape, Owner, Rate), whose heads give each
    % clock's law (they run in rd_play while the game is played)
    ( memberchk(hc(begin, _, _), HCs) -> Begin = true ; Begin = false ),
    % paint(Tool, X, Y): tools written in Prolog, one palette entry per name
    findall(TS, ( member(hc(H3, _, L3), HCs), functor(H3, paint, 3), arg(1, H3, T3),
                  ( ground(T3) -> format(string(TS), '~q', [T3]) ; rd_error(paint_tool_not_named, line(L3, H3)) ) ), TS0),
    list_to_set(TS0, PaintTools),
    % a tool with one clause whose body the pattern compiler takes runs in JavaScript
    findall(PF, ( member(TS1, PaintTools),
                  findall(H4-B4, ( member(hc(H4, B4, _), HCs), functor(H4, paint, 3), arg(1, H4, T4), format(string(TS1), '~q', [T4]) ), HBs),
                  (   HBs = [paint(_, PX, PY)-PB], compile_paint(Model, CT, PX, PY, PB, PF0) -> PF = PF0 ; PF = null ) ), PaintFast),
    findall(T, ( member(hc(H, B, L), HCs), functor(H, happen, 3), trigger_json(H, L, T0),
                 fast_json(compile_trigger(Model, CT, B), T0, T) ), Triggers),
    % meters and display
    answers_open(Model, HCs, meter(_, _), Ms),
    maplist(meter_json(Ctx), Ms, Meters),
    answers(Model, HCs, show(_, _, _, _), Ss),
    maplist(show_json, Ss, Shows),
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
    ;   atom(Turns) -> str(Turns, TurnsJ)
    ;   rd_error(turns_needs_a_cursor, turns(Turns)-'turns(Id) names a cursor; the length of a turn is the clock of its cell (clock/2,3)') ),
    answers_open(Model, HCs, rotate(_, _), Rots2),
    answers_open(Model, HCs, rotate(_, _, _), Rots3),
    findall(rotate(P, D, 0), member(rotate(P, D), Rots2), Rots2a), append(Rots2a, Rots3, Rots),
    rotate_json(Ctx, M, Rots, Rotations),
    answers(Model, HCs, view(_, _), Vws),
    findall(_{ cursor: IS, radius: Rd }, ( member(view(I, Rd), Vws), integer(Rd), Rd >= 1, str(I, IS) ), Views),
    % with turns/1: the states with a declared clock (clock/2,3), whose clock it is
    CellG = cell(S0), Pat = S0,
    findall(H-B, ( member(hc(H, B, _), HCs), ( functor(H, clock, 2) ; functor(H, clock, 3) ) ), ClkCs),
    run_bounded(Model, findall(S0, ( M:CellG, once(( member(H-B, ClkCs), copy_term(H-B, H1-B1),
                                                     arg(1, H1, Pat1), Pat1 = Pat, M:B1 )) ), CS0), clocked_states),
    sort(CS0, CSs), findall(C, ( member(S1, CSs), code(CT, S1, C) ), Clocked),
    % world_size(W, H): the board; blank: the state of a site nothing writes
    answers(Model, HCs, world_size(_, _), WSz),
    (   WSz = [world_size(Wd, Ht)|_]
    ->  ( integer(Wd), integer(Ht), Wd >= 1, Ht >= 1, Wd * Ht =< 1 << 20 -> Size = [Wd, Ht] ; rd_error(bad_world_size, Wd-Ht) )
    ;   Size = null ),
    % (the first answer of the first cell/1 clause: tabled answers come in no fixed order)
    once(( member(hc(cell(S2), B2, _), HCs), run_bounded(Model, findall(S2, M:B2, [Blank0|_]), blank) )),
    code(CT, Blank0, Blank),
    % agents: drive(Policy, State, Features), the first clause that answers
    % for each state (clause order, as color/2); reward(Channel, Meter)
    drive_json(Model, M, CT, HCs, Drive),
    answers(Model, HCs, reward(_, _), Rws),
    findall(MN, member(meter(MN, _), Ms), MNs),
    findall(_{ channel: ChS, meter: MS }, ( member(reward(Ch, Me), Rws),
                                           ( memberchk(Me, MNs) -> true ; rd_error(reward_meter_undeclared, reward(Ch, Me)) ),
                                           str(Ch, ChS), str(Me, MS) ), Rewards),
    J = _{ begin: Begin, paint_tools: PaintTools, paint_fast: PaintFast, triggers: Triggers, drive: Drive, rewards: Rewards,
           keys: Keys, views: Views,
           input_keys: InputKeys,
           transparent: TranspJ, sights: Sights, turns: TurnsJ, clocked: Clocked, rotations: Rotations,
           meters: Meters, show: Shows, size: Size, blank: Blank }.

% Per policy: the states it plays, each with its features (a list of numbers,
% one length per policy).
drive_json(Model, M, CT, HCs, Policies) :-
    findall(H-B, ( member(hc(H, B, _), HCs), functor(H, drive, 3) ), DCs),
    (   DCs == [] -> Policies = []
    ;   run_bounded(Model, findall(S, M:cell(S), Ss0), drive), sort(Ss0, Ss),
        findall(P-[CS, F], ( member(S, Ss), drive_of(Model, M, DCs, S, P, F), code(CT, S, CS) ), PSF),
        findall(P, member(P-_, PSF), Ps0), sort(Ps0, Ps),
        findall(_{ policy: PS, features: L, states: Rows },
                ( member(P, Ps), str(P, PS), findall(R, member(P-R, PSF), Rows),
                  findall(L1, ( member([_, F1], Rows), length(F1, L1) ), Ls0), sort(Ls0, Ls),
                  ( Ls = [L] -> true ; rd_error(drive_features_of_different_lengths, P-Ls) ) ),
                Policies) ).
drive_of(Model, M, DCs, S, P, F) :-
    member(H-B, DCs), copy_term(H-B, drive(P, S1, F)-B1), S1 = S,
    run_bounded(Model, findall(P-F, M:B1, [P-F|_]), drive), !,
    ( atom(P), is_list(F), forall(member(X, F), number(X)) -> true
    ; rd_error(bad_drive, drive(P, S, F)-'drive(Policy, State, Features): Policy an atom, Features a list of numbers') ).

% the trigger's straight-line program (rd_pattern), if its body is one
fast_json(Goal, J0, J) :- ( call(Goal, P) -> J = J0.put(fast, P) ; J = J0.put(fast, null) ).

% happen(Shape, Owner, Rate): gamma waits of shape Shape (inf: regular, 1:
% exponential) and mean 1/Rate, for the owner's one clock
trigger_json(happen(Sh, Ow, R), L, _{ shape: ShJ, owner: OS, rate: R }) :-
    (   ground(Ow), ( Sh == inf ; number(Sh), Sh > 0 ), number(R), R > 0
    ->  true
    ;   rd_error(happen_head_not_a_clock, line(L, happen(Sh, Ow, R))-'happen(Shape, Owner, Rate): Shape a number or inf, Owner ground, Rate a positive number') ),
    ( Sh == inf -> ShJ = "inf" ; ShJ = Sh ),
    format(string(OS), '~q', [Ow]).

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

code(CT, S, Str) :-
    ( catch(encode(CT, S, C), _, fail) -> true ; rd_error(game_state_not_a_cell, S) ),
    format(string(Str), '~w', [C]).

cases(ctx(Model, CT, _), P, Cases) :-
    pattern_cases(Model, CT, P, true, Cases),
    ( Cases == [] -> rd_error(game_pattern_matches_no_state, P) ; true ).

ticks(TickRate, Ms, T) :-
    ( number(Ms), Ms >= 0 -> true ; rd_error(bad_game_time, Ms) ),
    T is max(1, round(Ms * TickRate / 1000)).

%% keys

default_code(up, "ArrowUp").       default_code(down, "ArrowDown").
default_code(left, "ArrowLeft").   default_code(right, "ArrowRight").
default_code(space, " ").          default_code(enter, "Enter").

key_code_of(KCs, K, Code) :-
    (   member(key_code(K, C), KCs) -> atom_string(C, Code)
    ;   default_code(K, Code) -> true
    ;   atom_string(K, Code) ).

% the key bindings, in clause order (within a clause, the standard order of
% terms), the key and guard of each ground
% (the goal may have variables of its own, bound when it runs: playing(C))
key_goals(Model, HCs, Keys) :-
    answers_open(Model, HCs, key(_, _, _), Keys),
    forall(member(key(K, G, Goal), Keys), ( ground(K-G) -> true ; rd_error(game_clause_not_ground, key(K, G, Goal)) )).

key_json(Ctx, KCs, M, key(K, G, Goal), J) :-
    key_json0(Ctx, KCs, M, key(K, G, Goal), J0),
    Ctx = ctx(Model, CT, _), fast_json(compile_trigger(Model, CT, Goal), J0, J).
key_json0(Ctx, KCs, M, key(K, G, Goal), _{ key: KS, code: Code, goal: GS, guard: GJ }) :-
    ( callable(Goal), functor(Goal, F, A), current_predicate(M:F/A) -> true
    ; rd_error(key_goal_undefined, key(K, G, Goal)) ),
    str(K, KS), copy_term(Goal, G1), numbervars(G1, 0, _),     % (its variables named A, B, ...)
    format(string(GS), '~W', [G1, [quoted(true), numbervars(true)]]),
    key_code_of(KCs, K, Code),
    guard_json(Ctx, KCs, G, GJ).

guard_json(_, _, pressed, _{ kind: "pressed" }) :- !.
guard_json(_, _, released, _{ kind: "released" }) :- !.
guard_json(_, _, held, _{ kind: "held" }) :- !.
guard_json(ctx(_,_,TR), _, repeat(D, I), _{ kind: "repeat", delay: DT, interval: IT }) :- !,
    ticks(TR, D, DT), ticks(TR, I, IT).
guard_json(_, KCs, latest(Ks), _{ kind: "latest", keys: Cs }) :- !,
    maplist(key_code_of(KCs), Ks, Cs).
guard_json(ctx(_,_,TR), _, cooldown(Ms), _{ kind: "cooldown", ticks: T }) :- !, ticks(TR, Ms, T).
guard_json(Ctx, KCs, all(Gs), _{ kind: "all", of: Js }) :- !, maplist(guard_json(Ctx, KCs), Gs, Js).
guard_json(Ctx, KCs, any(Gs), _{ kind: "any", of: Js }) :- !, maplist(guard_json(Ctx, KCs), Gs, Js).
guard_json(Ctx, KCs, not(G), _{ kind: "not", of: J }) :- !, guard_json(Ctx, KCs, G, J).
guard_json(_, _, G, _) :- rd_error(bad_key_guard, G).

%% meters

meter_json(Ctx, meter(N, Spec), J) :-
    ( atomic(N) -> str(N, NS) ; rd_error(bad_meter_name, N) ),
    (   Spec = stock(I, Lo, Hi), maplist(number, [I, Lo, Hi]), Lo =< I, I =< Hi
    ->  J = _{ name: NS, kind: "stock", initial: I, min: Lo, max: Hi }
    ;   Spec = count(P)
    ->  cases(Ctx, P, Cs), J = _{ name: NS, kind: "count", cases: Cs }
    ;   Spec = supply(P), Ctx = ctx(_, CT, _)
    ->  code(CT, P, C), J = _{ name: NS, kind: "supply", particle: C }
    ;   rd_error(bad_meter, meter(N, Spec)) ).

show_json(show(Me, Style, Label, Corner), _{ meter: MS, style: SJ, label: LS, corner: CS }) :-
    str(Me, MS), str(Label, LS),
    ( memberchk(Corner, [top_left, top_right, bottom_left, bottom_right]) -> str(Corner, CS)
    ; rd_error(bad_show_corner, Corner) ),
    (   Style = number(D), integer(D) -> SJ = _{ kind: "number", digits: D }
    ;   Style = bar(Mx, Col), number(Mx) -> str(Col, CoS), SJ = _{ kind: "bar", max: Mx, color: CoS }
    ;   Style = pips(Mx, Col), integer(Mx) -> str(Col, CoS), SJ = _{ kind: "pips", max: Mx, color: CoS }
    ;   rd_error(bad_show_style, Style) ).

%% rotation of icons

rotate_json(_, _, [], null) :- !.
rotate_json(ctx(Model, CT, _), M, Rots, Pairs) :-
    CellG = cell(S),
    run_bounded(Model, findall(S, M:CellG, Ss0), rotate), sort(Ss0, Ss),
    length(Ss, NS), ( NS =< 65536 -> true ; rd_error(rotate_table_over_budget, NS) ),
    findall([C, D, Deg], ( member(S, Ss), once(( member(rotate(P, D, Deg), Rots), \+ S \= P, S = P, integer(D), number(Deg) )),
                           code(CT, S, C) ), Pairs).
