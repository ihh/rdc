:- module(rd_game, [ compile_game/3,       % +Model, +CT, -Json (null if none)
                     indicator_keys/3,     % +Model, +KeyNames, -[_{key, code, latch_ms}]
                     drive_states/4 ]).    % +Model, +CT, +Policy, -[State-Features] (one state per class)

/** <module> The game layer: worlds, terminals, characters, display.

The simulation (the server) runs the board; terminals connect to it, each
with a cursor, meters, a keyboard and timers, driven by a person or an
agent (rate_unification_plan.md). This module compiles what a game declares
to metadata in model.json; runtime/rd_game.mjs runs it and rd_play runs its
scripts' Prolog while the game is played. model.wasm and the law of the
simulation are unchanged by it.

The world:
begin :- Body.                        builds the board when the world starts, each
                                      clause in order (no cursors: a terminal places its own)
happen(Shape, world(Name), Rate) :- B. a world timer: gamma waits of shape Shape (inf:
                                      regular; 1: exponential), mean 1/Rate; clauses with
                                      the same owner share its clock (a bare atom owner is a
                                      world timer)
happen(Shape, terminal(Name), Rate) :- B.  a terminal timer: one clock per terminal; the
                                      body runs with self(T) its terminal
paint(Tool, X, Y) :- Body.            a painting tool written in Prolog
world_size(W, H).                     the board (sites nothing writes hold the first state)
spectators(whole_board | none).       what a terminal without a cursor sees (default whole_board)

Characters and agents:
character(Name, State).               a character a person may choose, or an agent be given
spawn(Name, X, Y).                    where it may start, in order of preference: a terminal
                                      spawns (when it joins, and at a restart) by respawn/4 at
                                      the first cell holding no cursor;
                                      a body may read the game (recall/2, read/3), and is then
                                      run at each spawning, as a world script
agents(Name, N).                      up to N agent terminals of this character
drive(Policy, State, Features).       which policy plays a state, and what it knows of itself
reward(Policy, Meter).                the meter whose gains reward the policy
remove_cursor_if_unresponsive.        remove a cursor standing on a state that responds to no
                                      key, unless may_be_unresponsive(State) (it will recover)
key_code(Key, Code).  key_latch(Key, Ms).   a key's browser name; how long a tap is latched
key_repeat(Key, Delay, Repeat).            a held key latches again after Delay ms, then every
                                           Repeat ms (inf: never); 0, 0 (the default): held is active

Effects, in a script (a terminal's own only):
write(X, Y, State)  place(T, X, Y)  remove_cursor(T)  gain(T, Meter, N)  all_gain(Meter, N)
spray(State, X1, Y1, X2, Y2, Seconds)  (the built-in tool for State along the line, over the time)
say(Text)  pause(Text)  finish(Text)  (finish in a terminal timer ends that terminal's
                                      session; in a world timer, the world)
respawn(T, X, Y, State)  press(T, Key)  release(T, Key)  store(Key, Value)
restart  (a world script: begin/0 rebuilds the board, every terminal respawns)
Reads, in a script:
self(T)  terminal(T)  locate(T, X, Y)  removed(T)  cursor_at(X, Y, T)
measure(T, Meter, Value)  read(X, Y, State)  count_type(Pattern, N)
recall(Key, Value)  (the script's memory: its terminal's, or the world's)

Display:
meter(Name, Spec).                    stock(Initial, Min, Max) (a terminal's), count(Pattern),
                                      supply(Particle), memory(Key) (a number in the world's
                                      memory, such as the level)
show(Meter, Style, Label, Corner).    number(Digits), bar(Max, Color), pips(Max, Color)
view(State, Radius).                  the (2R+1)^2 window around a cursor on State
tool_for(State, Tool).                the painting tools (paint/3) a terminal on State may use
sight(State, Radius).  remember(State).   only what such a cursor can see; and remember it
transparent(Pattern).                 cells that sight passes (default: all)
transmits(State, Fraction).           the share of light a cell passes, 0 blocking to 1 clear
                                      (default 1; without it lights use transparent/1)
light(State, Radius, Color).  light(State, Radius, Color, Mod).   a state gives light; Mod is
                                      flicker(Intensity, Seconds), a brightness following the game
                                      time (a time_basis/3 name, basis/2's value, sinusoidal(P, Phase),
                                      arithmetic over these), or a list of one of each
ambient_light(Level).                 how bright an unlit tile is: a number, or a brightness as above
describe(State, Text).  describe(State, Viewer, Text).   a state's description, as the
                                      character on Viewer sees it (the first clause that holds)
called(Value, Text).                  how a value reads in a description
icon(State, Icon, Options).           every matching clause is drawn, in order: 'lorc/ghost'
                                      (game-icons.net, CC BY 3.0) or url(Address); options
                                      color(C), scale(S), at(DX, DY), turn(Degrees), face(Dir)

Time: a rate of 1 is once a second of real time; the game ticks 60 times a
second.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_actions).
:- use_module(rd_pattern).
:- use_module(rd_tools).
:- use_module(rd_keyed).
:- use_module(rd_analyze, [match/6]).
:- use_module(rd_unfold, [model_context/4, reach_hash/3]).
:- use_module(rd_cache, [cached/3]).
:- use_module(rd_texpr, [texpr_check/2, texpr_desugar/2, texpr_bounds/3, texpr_eval/3, expand_basis/3]).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(assoc)).
:- use_module(library(ordsets)).

compile_game(Model, CT, Json) :-
    model_hclauses(Model, hclauses(HCs, _)),
    (   \+ ( member(hc(H,_,_), HCs), functor(H, F, A), game_pred(F/A) )
    ->  Json = null
    ;   game_json(Model, CT, HCs, Json) ).

game_json(Model, CT, HCs, J) :-
    model_module(Model, M), nb_setval(rd_key_summ, none),
    Ctx = ctx(Model, CT, 60),                  % ticks per second (runtime/rd_game.mjs TICKS)
    forall(( member(hc(H0, _, L0), HCs), ( functor(H0, key, 3) ; functor(H0, input_key, 2) ; functor(H0, rotate, 2) ; functor(H0, rotate, 3) ; functor(H0, turns, 1) ) ),
           rd_error(game_predicate_removed, line(L0, H0)-'see rate_unification_plan.md: keys are key/2 in rates, icons turn with face(Dir)')),
    ( memberchk(hc(begin, _, _), HCs) -> Begin = true ; Begin = false ),
    % begin/0: a program for the game's interpreter per clause (rd_pattern),
    % or null (that clause runs in Prolog)
    findall(BV, ( member(hc(begin, BB, _), HCs), ( compile_script(Model, CT, [], BB, BV0) -> BV = BV0 ; BV = null ) ), BeginVM),
    length(BeginVM, BeginCount),
    % paint(Tool, X, Y): tools written in Prolog, one palette entry per name
    findall(TS, ( member(hc(H3, _, L3), HCs), functor(H3, paint, 3), arg(1, H3, T3),
                  ( ground(T3) -> format(string(TS), '~q', [T3]) ; rd_error(paint_tool_not_named, line(L3, H3)) ) ), TS0),
    list_to_set(TS0, PaintTools),
    findall(PF, ( member(TS1, PaintTools),
                  findall(H4-B4, ( member(hc(H4, B4, _), HCs), functor(H4, paint, 3), arg(1, H4, T4), format(string(TS1), '~q', [T4]) ), HBs),
                  (   HBs = [paint(_, PX, PY)-PB], var(PX), var(PY), PX \== PY, compile_script(Model, CT, [PX, PY], PB, PF0) -> PF = PF0 ; PF = null ) ), PaintFast),
    % timers: happen(Shape, world(Name) | terminal(Name), Rate)
    findall(T, ( member(hc(H, B, L), HCs), functor(H, happen, 3), trigger_json(H, L, T0),
                 ( compile_script(Model, CT, [], B, P0) -> T = T0.put(fast, P0) ; T = T0.put(fast, null) ) ), Triggers),
    % the meters terminal scripts read (an agent is given these)
    findall(MS, ( member(hc(happen(_, terminal(_), _), B5, _), HCs), sub_term(G5, B5), compound(G5),
                  G5 = measure(_, Me5, _), atom(Me5), atom_string(Me5, MS) ), Obs0), sort(Obs0, Observed),
    % meters and display
    answers_open(Model, HCs, meter(_, _), Ms),
    maplist(meter_json(Ctx), Ms, Meters),
    answers(Model, HCs, show(_, _, _, _), Ss),
    maplist(show_json, Ss, Shows),
    answers_open(Model, HCs, transparent(_), Trs),
    findall(TC, ( member(transparent(TP), Trs), cases(Ctx, TP, TCs), member(TC, TCs) ), Transp),
    ( Trs == [] -> TranspJ = null ; TranspJ = Transp ),
    one(Model, HCs, spectators, whole_board, Spec),
    ( memberchk(Spec, [whole_board, none]) -> str(Spec, SpecJ) ; rd_error(bad_spectators, Spec) ),
    % (per-state tables are keyed by class: lib/rd_keyed.pl)
    per_state(Model, CT, M, HCs, view(_, _), Views),
    per_state(Model, CT, M, HCs, sight(_, _), Sights),
    per_state(Model, CT, M, HCs, remember(_), Remembers),
    % light(State, Radius, Color) or light(State, Radius, Color, Mod):
    % the states that give light (the viewer lights the tiles around
    % them). Mod is flicker(Intensity, Seconds) (its brightness wavering
    % by about Intensity on a time scale of Seconds), a brightness that
    % follows the game time (time_fn/4), or a list of one of each.
    % ambient_light(Level): how bright an unlit tile is, 0 dark to 1 full
    % (with lights, 0.3 unless given), a number or a brightness that
    % follows the time. (light/3 is light/4 with Mod none.)
    findall(hc(H4, B, L), ( member(hc(H, B, L), HCs), ( H = light(S3, R3, C3) -> H4 = light(S3, R3, C3, none) ; H = light(_, _, _, _), H4 = H ) ), LHCs),
    per_state(Model, CT, M, LHCs, light(_, _, _, _), Lights),
    % transmits(State, Fraction): the share of light passing through a
    % state's cell, 0 blocking to 1 clear (1 for a state no clause matches)
    (   memberchk(hc(transmits(_, _), _, _), HCs)
    ->  per_state(Model, CT, M, HCs, transmits(_, _), TrJ),
        forall(( member(TV, TrJ.values), TV \== null ), ( number(TV), TV >= 0, TV =< 1 -> true ; rd_error(bad_transmits, TV-'transmits(State, Fraction), 0 =< Fraction =< 1') ))
    ;   TrJ = none ),
    % describe/2, describe/3 and called/2: a state's description
    answers(Model, HCs, called(_, _), Calls),
    describe_json(Model, CT, M, HCs, Calls, DescJ),
    findall([VS, TS], ( member(called(V, T), Calls), format(string(VS), '~q', [V]), text_string(T, TS) ), CallJ),
    answers(Model, HCs, ambient_light(_), Ambs),
    (   Ambs = [ambient_light(Amb)|_], number(Amb) -> ( Amb >= 0, Amb =< 1 -> AmbJ = Amb, AmbFn = none ; rd_error(bad_ambient_light, Amb) )
    ;   Ambs = [ambient_light(Amb)|_]
    ->  % (a level that follows the time: its value at time 0, and the
        % function, ambient_fn)
        time_fn(Model, Amb, ambient_light, AmbE), texpr_bounds(AmbE, ALo, AHi),
        ( ALo >= -1e-9, AHi \== inf, AHi =< 1 + 1e-9 -> true ; rd_error(bad_ambient_light, Amb-'a level between 0 and 1 at all times') ),
        texpr_eval(AmbE, 0, AmbJ), time_fn_json(AmbE, AmbFn)
    ;   AmbJ = null, AmbFn = none ),
    % world_size(W, H): the board; blank: the state of a site nothing writes
    answers(Model, HCs, world_size(_, _), WSz),
    (   WSz = [world_size(Wd, Ht)|_]
    ->  ( integer(Wd), integer(Ht), Wd >= 1, Ht >= 1, Wd * Ht =< 1 << 20 -> Size = [Wd, Ht] ; rd_error(bad_world_size, Wd-Ht) )
    ;   Size = null ),
    % (the first answer of the first cell/1 clause; on a type of more than
    % 2^20 states found clause by clause without tables, rd_load
    % first_answer/3, since a tabled call lists every state first)
    (   ct_count(CT, NBl), NBl > 1 << 20
    ->  once(( member(hc(cell(S2), B2, _), HCs), run_bounded(Model, first_answer(Model, B2, true), blank) )), Blank0 = S2
    ;   once(( member(hc(cell(S2), B2, _), HCs), run_bounded(Model, findall(S2, M:B2, [Blank0|_]), blank) )) ),
    code(CT, Blank0, Blank),
    % characters
    answers(Model, HCs, character(_, _), Chs),
    answers(Model, HCs, agents(_, _), Ags),
    % spawn(Name, X, Y), in order of preference: its answers now when its
    % clauses are pure (spawns), or, when they read the game (the world's
    % memory, the board), found at each spawning (dynamic)
    findall(_{ name: NmS, state: SC, spawns: Pts, dynamic: Dyn, spawn_vm: SV, agents: NA, keys: CKs },
            ( member(character(Nm, St), Chs), str(Nm, NmS), code(CT, St, SC),
              character_keys(Model, CT, M, HCs, St, CKs),
              spawn_cells(Model, M, HCs, Nm, Pts, Dyn),
              ( Dyn == true, compile_script(Model, CT, [SX, SY], spawn(Nm, SX, SY), SV0) -> SV = SV0 ; SV = null ),
              ( Pts == [], Dyn == false -> rd_error(character_without_spawn, Nm) ; true ),
              ( member(agents(Nm, NA0), Ags) -> ( integer(NA0), NA0 >= 0 -> NA = NA0 ; rd_error(bad_agents, agents(Nm, NA0)) ) ; NA = 0 ) ),
            Characters),
    % unresponsive states
    ( memberchk(hc(remove_cursor_if_unresponsive, _, _), HCs) -> Unresp = true ; Unresp = false ),
    per_state(Model, CT, M, HCs, may_be_unresponsive(_), MayBe),
    % tool_for(State, Tool): the painting tools a terminal on State may use
    % (every answer); null when the game declares none (every tool for all)
    (   memberchk(hc(tool_for(_, _), _, _), HCs)
    ->  findall(kc(S0, T0-B0), member(hc(tool_for(S0, T0), B0, _), HCs), TCls),
        keyed_table(Model, CT, TCls, tools_for(Model, M, HCs), ToolsBy)
    ;   ToolsBy = null ),
    ( Unresp == true -> responsive_states(Model, CT, M, Responsive) ; Responsive = null ),
    % agents
    drive_json(Model, M, CT, HCs, Drive, DriveStates),
    answers(Model, HCs, reward(_, _), Rws),
    findall(MN, member(meter(MN, _), Ms), MNs),
    findall(_{ policy: PS, meter: MS }, ( member(reward(P, Me), Rws),
                                          ( memberchk(Me, MNs) -> true ; rd_error(reward_meter_undeclared, reward(P, Me)) ),
                                          str(P, PS), str(Me, MS) ), Rewards),
    vm_type(CT, VMType),
    % (keys only a game that declares them has: other games' metadata stays
    % as it was)
    findall(K-V, ( member(K-V, [transmits-TrJ, describe-DescJ, called-CallJ, ambient_fn-AmbFn]), V \== none, V \== [] ), Extra0),
    dict_pairs(Extra, _, Extra0),
    J = _{ begin: Begin, begin_count: BeginCount, begin_vm: BeginVM, vm_type: VMType, paint_tools: PaintTools, paint_fast: PaintFast, triggers: Triggers, drive: Drive, drive_states: DriveStates, rewards: Rewards,
           characters: Characters, observed_meters: Observed, spectators: SpecJ,
           views: Views, sights: Sights, remember: Remembers, lights: Lights, ambient_light: AmbJ, transparent: TranspJ,
           remove_unresponsive: Unresp, may_be_unresponsive: MayBe, responsive: Responsive, tools_by_state: ToolsBy,
           meters: Meters, show: Shows, size: Size, blank: Blank }.put(Extra).

% A per-state table of a display predicate whose first argument is the state
% (a keyed table, lib/rd_keyed.pl): for each class of states, the first
% clause's first answer: its second argument for two arguments, true for one
% (the states it holds for).
per_state(Model, CT, M, HCs, Template, Table) :-
    functor(Template, F, A),
    findall(H-B, ( member(hc(H, B, _), HCs), functor(H, F, A) ), Cls),
    findall(kc(P, Rest-B), ( member(H-B, Cls), H =.. [_, P|Rest] ), KCs),
    keyed_table(Model, CT, KCs, first_answer(Model, M, Cls), Table).
% the tools a terminal on S may use (every answer), sorted; none: no value
tools_for(Model, M, HCs, S, TNs) :-
    findall(TN, ( member(hc(tool_for(S0, T0), B0, _), HCs), copy_term(S0-T0-B0, S1-T1-B1),
                  \+ S1 \= S, S1 = S, run_bounded(Model, findall(T1, M:B1, Ts), tool_for), member(T1, Ts),
                  format(string(TN), '~q', [T1]) ), TNs0),
    sort(TNs0, TNs), TNs \== [].
first_answer(Model, M, Cls, S, Val) :-
    member(H-B, Cls), copy_term(H-B, H1-B1), arg(1, H1, P), \+ S \= P, P = S,
    run_bounded(Model, findall(H1, M:B1, [H2|_]), display), !,
    (   H2 = light(_, R, C, Mod) -> light_value(Model, R, C, Mod, Val)
    ;   functor(H2, _, A), A > 2 -> H2 =.. [_, _|Vs], maplist(display_value, Vs, Val)
    ;   arg(2, H2, Val) -> true
    ;   Val = true ).
display_value(V, J) :- number(V), !, J = V.
display_value(none, null) :- !.
display_value(flicker(A, T), [A, T]) :- !,
    ( number(A), A >= 0, number(T), T > 0 -> true ; rd_error(bad_flicker, flicker(A, T)-'flicker(Intensity, Seconds), Intensity >= 0, Seconds > 0') ).
display_value(V, J) :- format(string(J), '~w', [V]).

% A light's value: [Radius, Color, Flicker], Flicker [Intensity, Seconds]
% or null, and a fourth item when its brightness follows the time: the
% function's expression (time_fn_json/2). Mod is none, flicker(A, T), a
% brightness (time_fn/4), or a list of these.
light_value(Model, R, C, Mod, Val) :-
    ( is_list(Mod) -> Ms0 = Mod ; Ms0 = [Mod] ),
    exclude(==(none), Ms0, Ms),
    partition([X]>>( nonvar(X), X = flicker(_, _) ), Ms, Fls, Is),
    (   Fls == [] -> FlJ = null
    ;   Fls = [Fl] -> display_value(Fl, FlJ)
    ;   rd_error(bad_light, Mod-'at most one flicker(Intensity, Seconds)') ),
    display_value(R, RJ), display_value(C, CJ),
    (   Is == [] -> Val = [RJ, CJ, FlJ]
    ;   Is = [I] -> time_fn(Model, I, light, E), time_fn_json(E, EJ), Val = [RJ, CJ, FlJ, EJ]
    ;   rd_error(bad_light, Mod-'at most one brightness') ).

% A brightness that follows the game time (a light's, or the ambient
% level): a declared time basis by name (time_basis/3), the value basis/2
% gives, sinusoidal(Period, Phase) ((1 + cos(2 pi (t / Period - Phase))) / 2),
% numbers, and arithmetic over these, as in a rate (lib/rd_texpr.pl). E is
% the expression over '$t' (sinusoids expanded); it may not go below 0.
time_fn(Model, I, Where, E) :-
    model_time_bases(Model, Defs),
    tf_names(I, Defs, I1), expand_basis(I1, Defs, I2),
    texpr_check(I2, Where-I),
    (   sub_term(X, I2), nonvar(X), ( X = '$key'(_) ; X = '$in'(_) ; X == '$idle' )
    ->  rd_error(unsupported_time_expression, Where-I)
    ;   true ),
    texpr_desugar(I2, E),
    texpr_bounds(E, Lo, _),
    ( Lo >= -1e-9 -> true ; rd_error(negative_brightness, Where-I) ).
tf_names(X, _, _) :- var(X), !, rd_error(unsupported_time_expression, X).
tf_names(N, Defs, E) :- atom(N), memberchk(N-E, Defs), !.
tf_names(sinusoidal(P, Ph), _, sinusoidal('$t', P, Ph)) :- !.
tf_names(X, _, X) :- atomic(X), !.
tf_names('$basis'(N), _, '$basis'(N)) :- !.
tf_names(T, Defs, T1) :- T =.. [F|As], maplist({Defs}/[A, B]>>tf_names(A, Defs, B), As, Bs), T1 =.. [F|Bs].

% the expression as JSON for runtime/rd_game.mjs (timeFn): a number, "t"
% for the time, ["periodic", Period, [[X, V], ...]] (knots at fractions of
% the period), or [Op | Args] for an operator or function of the rate
% language ("neg" for negation, "**" for a power)
time_fn_json(X, X) :- number(X), !.
time_fn_json('$t', "t") :- !.
time_fn_json(pi, P) :- !, P is pi.
time_fn_json(periodic(_, P, Ks), ["periodic", P, KJ]) :- !, findall([X, V], member(X-V, Ks), KJ).
time_fn_json(-A, ["neg", AJ]) :- !, time_fn_json(A, AJ).
time_fn_json(A^N, J) :- !, time_fn_json(A**N, J).
time_fn_json(E, [FS|Js]) :- E =.. [F|As], atom_string(F, FS), maplist(time_fn_json, As, Js).

% Descriptions: describe(State, Text) and describe(State, Viewer, Text),
% Viewer the state under the cursor of the terminal that asks. The first
% clause, in source order, whose patterns match and whose body succeeds
% gives the text (a clause of describe/3 needs a viewer; describe/2 takes
% any, or none). Text is an atom, a string, a number or a list of parts:
% each an atom, string or number, a list of parts, and(Items) (the items
% that are not empty, joined "a, b and c"), and(Lead, Items, Else) (Lead
% and the items, or Else if every item is empty), or a variable of the state's
% pattern that the description shows as it is (a hole). A hole is not
% computed here: the table leaves its field open (no class of the table
% unless a body reads it too), and the runtime writes the field's value
% from the state, as called(Value, Text) names it, or else as the term
% with underscores as spaces. Every other part is computed for each class
% of the fields the clauses read (lib/rd_keyed.pl), an atom or term among
% them read as called/2 names it. null: no clause.
%
% Json: _{ templates: [Template], table, viewers }. A template is a list
% of parts: a string, _{h: Path} (Path the argument positions from the
% state down to the hole's subterm) or _{and: [Template], lead, else}
% (lead and else templates, left out when empty). table is a
% keyed table of the template's index per state, or, for a state some
% describe/3 clause can match, a list of them: item 0 for no viewer (or a
% viewer no describe/3 clause matches) and item k + 1 for viewer class k,
% which viewers, a keyed table over the viewer patterns' classes, gives
% (null when no clause is describe/3).
describe_json(Model, CT, M, HCs, Calls, J) :-
    findall(dc(P, V, TS, B), ( member(hc(H, B, L), HCs),
                               ( H = describe(P, T), V = any ; H = describe(P, VP, T), V = viewer(VP) ),
                               text_skeleton(P, T, TS, L) ), Cls),
    (   Cls == [] -> J = none
    ;   findall(kc(VP, P-TS-B), member(dc(P, viewer(VP), TS, B), Cls), VKCs),
        (   VKCs == [] -> VReps = [], VJ = null
        ;   keyed_table(Model, CT, VKCs, viewer_rep, VT),
            include(\==(null), VT.values, VReps),
            foldl([X, Y, I0, I1]>>( X == null -> Y = null, I1 = I0 ; Y = I0, I1 is I0 + 1 ), VT.values, VIs, 0, _),
            VJ = VT.put(values, VIs) ),
        findall(kc(P, V-TS-B), member(dc(P, V, TS, B), Cls), TKCs),
        model_hclauses(Model, hclauses(HCs1, _)), rd_unfold:hc_index(HCs1, Ix),
        keyed_table(Model, CT, TKCs, describe_value(Model, M-Ix, Calls, Cls, VReps), TT),
        findall(Tp, ( member(X, TT.values), ( X = t(Tp) ; X = v(Xs), member(Tp, Xs), Tp \== null ) ), Tps0),
        list_to_set(Tps0, Tps),
        findall(Tp-I, nth0(I, Tps, Tp), TIs), list_to_assoc(TIs, TA),
        maplist([X, Y]>>( X == null -> Y = null ; X = t(Z) -> get_assoc(Z, TA, Y) ; X = v(Zs), maplist([Z1, W]>>( Z1 == null -> W = null ; get_assoc(Z1, TA, W) ), Zs, Y) ), TT.values, TVs),
        maplist(template_json, Tps, TpJ),
        J = _{ templates: TpJ, table: TT.put(values, TVs), viewers: VJ } ).
% (a class's state, its open fields, which no clause reads, made ground)
viewer_rep(S, V) :- copy_term(S, V), numbervars(V, 0, _).

% the text with each hole replaced by '$hole'(Path): a variable part that
% the state's pattern holds (Path from the state to it)
text_skeleton(P, T, TS, L) :-
    pattern_paths(P, [], [], VPs),
    ( compound(T), T = '$hole'(_) -> rd_error(bad_description, line(L, T)) ; text_part(VPs, T, TS) ).
text_part(VPs, X, Y) :-
    (   var(X) -> hole_part(VPs, X, Y)
    ;   is_list(X) -> maplist(text_part(VPs), X, Y)
    ;   X = and(Is), is_list(Is) -> maplist(text_part(VPs), Is, Is1), Y = and(Is1)
    ;   X = and(Ld, Is, El), is_list(Is) -> text_part(VPs, Ld, Ld1), maplist(text_part(VPs), Is, Is1), text_part(VPs, El, El1), Y = and(Ld1, Is1, El1)
    ;   Y = X ).
hole_part(VPs, X, Y) :- ( member(V-Path, VPs), V == X -> Y = '$hole'(Path) ; Y = X ).
% each variable of the pattern with the path to its first occurrence
pattern_paths(T, Path, A0, A) :-
    (   var(T) -> ( member(V-_, A0), V == T -> A = A0 ; reverse(Path, RP), append(A0, [T-RP], A) )
    ;   compound(T) -> T =.. [_|As], foldl([X, I0-B0, I1-B1]>>( I1 is I0 + 1, pattern_paths(X, [I1|Path], B0, B1) ), As, 0-A0, _-A)
    ;   A = A0 ).

% A class's description: its template, or, when a describe/3 clause can
% match it, the list of them (no viewer first, then each viewer class);
% fails for none. (Only the clauses whose pattern matches the state are
% copied and run.)
describe_value(Model, M, Calls, Cls0, VReps, S, Val) :-
    include([dc(P, _, _, _)]>>( \+ P \= S ), Cls0, Cls),
    (   ( VReps == [] ; \+ memberchk(dc(_, viewer(_), _, _), Cls) )
    ->  describe_one(Model, M, Calls, Cls, S, '$no_viewer', T), T \== null, Val = t(T)
    ;   maplist(describe_one(Model, M, Calls, Cls, S), ['$no_viewer'|VReps], Ts), \+ maplist(==(null), Ts), Val = v(Ts) ).
describe_one(Model, M, Calls, Cls, S, VR, Tpl) :-
    (   member(DC, Cls), DC = dc(_, V0, _, _), ( V0 == any -> true ; VR \== '$no_viewer', V0 = viewer(VP0), \+ VP0 \= VR ),
        copy_term(DC, dc(P, V, TS, B)), P = S,
        ( V == any -> true ; VR \== '$no_viewer', copy_term(VR, VR1), V = viewer(VR1) ),
        run_bounded(Model, describe_first(M, TS, B, TX), describe)
    ->  ( ground(TX) -> template(Calls, TX, Tpl) ; rd_error(description_not_ground, S-TX) )
    ;   Tpl = null ).

% The body's first answer in clause order, as Prolog without tables gives it
% (rd_unfold bt_solve/4: each helper's answers found depth first, in
% clause order, under a budget of steps). A tabled call's answers come in
% an order that depends on the calls made before it and on the order the
% atoms were made in (a dagger belongs to a thief and to a magic user, and
% the table gave either first), which a change elsewhere in the compiler
% could reorder. Past the budget, the first answer of the tabled body.
describe_first(M-Ix, TS, B, TX) :-
    catch(( once(rd_unfold:bt_solve(M-Ix, B, c(0), 10_000_000)) -> R = found ; R = none ), rd_search_budget, R = budget),
    (   R == found -> TX = TS
    ;   R == budget -> findall(TS, M:B, [TX|_]) ).

% a description as a list of parts: lit(String), h(Path), and(Lead, [Template], Else),
% adjacent strings joined; a computed part that is not a string reads as
% called/2 names it, as a hole does
template(Calls, T, Ps) :- ( is_list(T) -> foldl(tpl_parts(Calls), T, Ps0, []) ; tpl_parts(Calls, T, Ps0, []) ), join_lits(Ps0, Ps).
tpl_parts(_, '$hole'(P), [h(P)|R], R) :- !.
tpl_parts(Calls, and(Is), [and([], Ts, [])|R], R) :- is_list(Is), !, maplist(template(Calls), Is, Ts).
tpl_parts(Calls, and(Ld, Is, El), [and(Ld1, Ts, El1)|R], R) :- is_list(Is), !,
    template(Calls, Ld, Ld1), maplist(template(Calls), Is, Ts), template(Calls, El, El1).
tpl_parts(Calls, L, Ps, R) :- is_list(L), !, foldl(tpl_parts(Calls), L, Ps, R).
tpl_parts(Calls, X, [lit(S)|R], R) :- ( \+ string(X), memberchk(called(X, T), Calls) -> text_string(T, S) ; text_string(X, S) ).
join_lits([lit(A), lit(B)|T], Ps) :- !, string_concat(A, B, C), join_lits([lit(C)|T], Ps).
join_lits([X|T], [X|Ps]) :- !, join_lits(T, Ps).
join_lits([], []).
text_string(X, S) :- ( string(X) -> S = X ; format(string(S), '~w', [X]) ).
template_json(Ps, J) :- maplist(part_json, Ps, J).
part_json(lit(S), S).
part_json(h(P), _{ h: P }).
part_json(and(Ld, Ts, El), J) :-
    maplist(template_json, Ts, Js), template_json(Ld, LJ), template_json(El, EJ),
    J0 = _{ and: Js }, ( LJ == [] -> J1 = J0 ; J1 = J0.put(lead, LJ) ), ( EJ == [] -> J = J1 ; J = J1.put(else, EJ) ).

% The keys a character plays with (the viewer's buttons): those a rate
% reads in a reaction clause whose source can be a state of the character's
% kind, one with the functor of its starting state (player(none) and
% player(key(red)) are one kind), run on each legal state of that kind,
% sorted by name. Each is _{name, step, relative, moves, rules}.
%
% step: the offset [DX, DY] of the key's direction, or null. A key's
% direction is the one in which it moves the character (an r/6 clause for
% that direction reads it in a rate and swaps the cursor to the neighbour),
% or, if it moves it in none, the one direction in which any reaction reads
% it (gems' w, a, s and d drop a stone to one side). A key read by an r/5 or
% site reaction, or in several directions, has none.
%
% relative: for a key with no direction, what it does relative to where the
% character faces: forward or backward (every move it makes swaps the cursor
% toward the way the state faces, or away), left, right or reverse (it moves
% nothing, and every change it makes to the character's state turns it to
% face 90 degrees anticlockwise, clockwise, or about), else null. Where a
% state faces is its icon's face(Dir) (icon/3); a kind with no such icons
% faces the way its one key that moves it in a direction depending on the
% state takes it, if it has exactly one.
%
% moves: whether it moves the character; rules: the reaction clauses that
% read it (r/6 clauses by their number among the r/6 clauses, others
% negated), those that move the character if any. The viewer lays out four
% keys whose steps are the four directions of a square grid, read by the
% same clauses, as a compass (the arrows, say, all read by one clause that
% walks), and left and right, with forward and backward if there are such
% keys, as a keypad.
character_keys(Model, CT, M, HCs, St, Keys) :-
    functor(St, F, Ar),
    model_rclauses(Model, R0), length(R0, N5),
    ( model_dir_rclauses(Model, Rs) -> true ; Rs = [] ),
    model_site_clauses(Model, Sites),
    % the kind's states: one of each class of the fields the reactions and
    % icons read (lib/rd_keyed.pl), rather than every state; with more than
    % 4,096 classes, the fields the reactions' patterns test (the keys are
    % a description for the viewer's buttons)
    findall(kc(A, Rd)-kc(A, Rp), ( ( member(rc(_, H, B, _, _), R0) ; member(RD, Rs), member(rc(_, H, B, _, _), RD)
                                   ; member(sc(H, B, _), Sites) ), reaction_reads(H, B, A, Rd), Rp = []
                                 ; member(hc(icon(A, I, O), B, _), HCs), Rd = I-O-B, Rp = Rd ), KCPs),
    pairs_keys_values(KCPs, KCs0, KCs1),
    rd_keyed:keyed_classes(CT, KCs0, CAs, _),
    aggregate_all(sum(Sz), ( member(ca(AI, _, _, Sz), CAs), CT = ct(_, _, Alts), nth0(AI, Alts, alt(Sk, _, _)), functor(Sk, F, Ar) ), NK),
    ( NK =< 4096 -> KCs = KCs0 ; KCs = KCs1 ),
    % (the kind's states depend on the cell type, cell/1 and the helpers it
    % reaches, and the clauses' patterns: looked up in the compile cache)
    cell_reach(Model, HCs, CellH),
    cached(keyed_states(CT, CellH, KCs, F/Ar), keyed_states(Model, CT, KCs, F/Ar, Reps), Reps),
    findall(S, ( member(S, Reps), functor(S, F, Ar) ), Kind0), sort(Kind0, Kind),
    model_world(Model, world(_, _, Offs, _)),
    % each clause with its direction (any: an r/5 or site reaction; an r/6
    % clause appears in its direction's list after the r/5 ones)
    findall(Dir-Id-(H-B), ( member(rc(I, H, B, _, _), R0), Dir = any, Id is -I
                          ; nth0(D, Rs, RD), member(rc(I, H, B, _, _), RD), I > N5, Dir = D, Id is I - N5
                          ; nth1(J, Sites, sc(H, B, _)), Dir = any, Id is -1000 - J ), Cls0),
    % (only a clause that can call key/2 can have a rate that reads a key)
    key_readers(HCs, KPs), include({KPs}/[_-_-(H-B)]>>may_read_key(KPs, H-B), Cls0, Cls),
    % (a clause's runs on the kind's states read the states, not their
    % codes: the context leaves the cell type out)
    rd_unfold:raw_context(Model, [], Ctx), variant_sha1(Kind, KH),
    KindT =.. [kind|Kind], findall(T-I, nth1(I, Kind, T), TIs), list_to_assoc(TIs, KA),
    findall(I-T, nth1(I, Kind, T), KindI), KSt = ks(Kind, KindI, KindT, KA),
    % each clause's key effects, read once (KN-StateIndex-Moves-New, New
    % n(Index) or other)
    findall(Dir-Id-KEs, ( member(Dir-Id-(H-B), Cls), cached_key_effects(Model, CT, Ctx, KH, KSt, M, H-B, KEs) ), DKEs),
    % what each key does, first without the states: g(Dir, Swaps, Clause)
    % for each key (a kind of thousands of states makes millions of
    % outcomes, which only the roles below read)
    findall(KN-g(Dir, Moves, Id), ( member(Dir-Id-ke(KMs, _), DKEs), member(KN-Moves, KMs) ), KGs0),
    sort(KGs0, KGs), pairs_keys(KGs, KNs0), sort(KNs0, KNs),
    findall(KN-Step, ( member(KN, KNs),
                       findall(Dir, member(KN-g(Dir, true, _), KGs), MDs0), sort(MDs0, MDs),
                       findall(Dir, member(KN-g(Dir, _, _), KGs), ADs0), sort(ADs0, ADs),
                       (   ( MDs = [D] ; MDs == [], ADs = [D] ), integer(D), nth0(D, Offs, d(DX, DY)) -> Step = [DX, DY]
                       ;   Step = null ) ), Steps),
    % then, for the keys the roles read (those with no direction, or every
    % key when the kind faces by its keys), f(State, Dir, Swaps, NewState,
    % Clause): the states by their place in Kind, and NewState only for an
    % outcome that does not swap, same when it is State
    facing_icons(Model, M, HCs, KH, Kind, Icons),
    findall(KN, ( member(KN-Step, Steps), ( Icons == [] ; Step == null ) ), Need),
    (   Need == [] -> KFs = []
    ;   findall(KN-f(TI, Dir, Moves, NI, Id),
                ( member(Dir-Id-ke(_, KEs), DKEs),
                  member(KN-TI-Moves-New, KEs), memberchk(KN, Need),
                  ( Moves == true -> NI = moved ; New == n(TI) -> NI = same ; New = n(NI0) -> NI = NI0 ; NI = other ) ), KFs0),
        sort(KFs0, KFs) ),
    facing(Icons, KindT, KNs, KFs, Facing),
    findall(_{ name: KS, step: Step, relative: Rel, moves: Mv, rules: Ids },
            ( member(KN-Step, Steps), atom_string(KN, KS),
              ( Step == null, relative_role(KN, KFs, KindT, Facing, Offs, Role) -> atom_string(Role, Rel) ; Rel = null ),
              ( \+ memberchk(KN-g(_, true, _), KGs) -> Mv = false, findall(Id, member(KN-g(_, _, Id), KGs), Ids0)
              ; Mv = true, findall(Id, member(KN-g(_, true, Id), KGs), Ids0) ),
              sort(Ids0, Ids) ),
            Keys).

% a hash of cell/1's clauses and the helper clauses they reach
cell_reach(Model, HCs, H) :-
    findall(c(S, B), member(hc(cell(S), B, _), HCs), Cs),
    findall(B, member(c(_, B), Cs), Bs), list_conj(Bs, Conj),
    rd_unfold:reach_hash(Model, Conj, RH),
    variant_sha1(Cs-RH, H).
list_conj([], true).
list_conj([B|Bs], (B, C)) :- list_conj(Bs, C).

% (a clause's key effects on a kind's states depend on them, the cell type
% (cell/1 and the helpers it reaches: the fields a pattern matches), the
% helper clauses its body reaches, whether derived keys are on and the
% model's context: they are looked up in the compile cache, lib/rd_cache.pl)
% (kept by the states' places in the kind, KA, which is known by KH: a
% state is a large term, and these are read back on every compile)
cached_key_effects(Model, CT, Ctx, KH, KS, M, H-B, KEs) :-
    reach_hash(Model, B, RH),
    ( nb_current(rd_derived, false) -> D0 = raw ; D0 = derived ),
    ( nb_current(rd_keys_mode, KMode) -> true ; KMode = latest ), D = D0-KMode,
    statistics(cputime, T0),
    cached(game_keys(Ctx, D, RH, H-B, KH), key_effects(Model, CT, M, H-B, KS, KEs), KEs),
    (   getenv('RDC_CLAUSES', S0), atom_number(S0, S), statistics(cputime, T1), T1 - T0 >= S
    ->  Dt is T1 - T0, format(user_error, "%%rdc-keys ~3f s ~W~n", [Dt, H, [max_depth(6)]])
    ;   true ).

% (a state's new state by its place, n(I), or other)
new_index(New, T, TI, KA, NI) :-
    ( New == T -> NI = n(TI) ; get_assoc(New, KA, NI0) -> NI = n(NI0) ; NI = other ).

% the keys a clause's rates read and can raise, on each state of the kind it
% runs on: Key-State-Moves-NewState (Moves: the outcome swaps the cursor)
% ke(KMs, KEs): KMs the distinct Key-Moves pairs, and KEs, by each
% state's place in the kind (KA), KN-Index-Moves-New (New n(I) or other)
% for the outcomes the roles read: those that move the character or
% change its state (an outcome that leaves it as it was, the fight
% clause's on every runner, is a Key-Moves pair only)
key_effects(Model, CT, M, H-B, KS, ke(KMs, KEs)) :-
    KS = ks(Kind, _, _, KA),
    (   functor(H, r, 5)
    ->  pair_key_effects(Model, CT, M, H-B, KS, Items)
    ;   clause_runs(Model, M, H-B, Kind, Runs), runs_key_effects(Runs, KEs1),
        findall(X, ( member(KN-T-Mv-New, KEs1), get_assoc(T, KA, TI), effect_items(KN, TI, Mv, New, T, KA, X) ), Items) ),
    findall(KN-Mv, member(k(KN, Mv), Items), KMs0), sort(KMs0, KMs),
    findall(E, member(e(E), Items), KEs0), sort(KEs0, KEs).
effect_items(KN, TI, Mv, New, T, KA, X) :-
    (   X = k(KN, Mv)
    ;   \+ ( Mv == false, New == T ), new_index(New, T, TI, KA, NI), X = e(KN-TI-Mv-NI) ).

runs_key_effects(Runs, KEs) :-
    findall(KN-T-Moves-New, ( member(T-HA-REs, Runs), member(Rt-Es-New, REs), rate_key(HA, Rt, Es, KN, Moves) ), KEs).

% a key the rate reads and pressing which can raise it, and whether the
% outcome swaps the cursor
rate_key(HA, Rt, Es, KN, Moves) :-
    sub_term(K, Rt), compound(K), K = '$key'(KN), key_raises(Rt, KN),
    ( HA =:= 5, memberchk(swap, Es) -> Moves = true ; Moves = false ).

% A pair clause's key effects, by the classes it distinguishes rather than
% by running it on each state with the partner unbound (which enumerates
% every partner the body can make: for an attack on a runner whose defense
% sums lookups on its fields, every combination of them). For each case
% (the source matched to an alternative of the kind, the partner to any)
% the source's fields split into those the body or the rate reads (or that
% occur twice: its raw keys) and the rest, which only outputs use. A body
% that sums one-field lookups is rewritten as for derived keys
% (lib/rd_derived.pl): each sum K = c + sum of T_i[f_i] is one variable,
% and the groups that read the summed fields are gone from it. The source
% states are grouped by their raw keys' values and their share of each sum
% (the sum over the summed fields that are not raw keys). For each group
% the body runs once: the raw keys bound, the partner's fields that it
% reads bound to each value (but a whole state of over 4,096), each K to
% the group's share plus each reachable sum of the partner's other summed
% fields, and the partner's remaining fields unbound. A clause with no
% sums leaves every field of the partner unbound, as before. A state's new state is then the
% outcome's, its open fields (outputs only) bound by matching the state.
% A group whose run fails (out of budget, an error) runs its states one at
% a time as before.
pair_key_effects(_, _, _, _, ks([], _, _, _), []) :- !.
pair_key_effects(Model, CT, M, H-B, KS, KEs) :-
    KS = ks([T0|_], _, _, _), functor(T0, F, Ar),
    findall(KEs1, ( pair_case(CT, Model, H-B, F/Ar, Case),
                    case_key_effects(Model, M, H-B, Case, KS, KEs1) ), KEss),
    append(KEss, KEs).

% gc(PA, PC, Body, Rate, ARawVals, AOuterVars, AOuterAssocs, BInner, Preps, JointSB)
pair_case(CT, Model, H-B, F/Ar, gc(PA, PC, B2, PR2, ARawVals, AOVs, AOAs, BInner, Preps, JointSB)) :-
    copy_term(H-B, r(PA, PB, PC, PD, PR)-B1),
    ( var(PA) -> functor(PA, F, Ar) ; functor(PA, F, Ar) ),
    match(PA, CT, 0, a, _, RA), match(PB, CT, 0, b, _, RB),
    append(RA, RB, Recs),
    game_rewrite(Model, Recs, B1, PR, PC, PD, B2, PR2, DRecs),
    term_variables(B2-PR2, BVs),
    foldl([R, V0, V1]>>( rd_analyze:rec_vars(R, Vs), append(Vs, V0, V1) ), Recs, [], InVs),
    include(key_rec(BVs, InVs), RA, ARaw),
    maplist(rec_value, ARaw, ARawVals),
    include(key_rec(BVs, InVs), RB, BRaw),
    % (no findall or lambda over terms holding the clause's variables: both
    % copy them)
    length(DRecs, NR),
    prep_sums(DRecs, 0, ARaw, BRaw, Preps, AOVs, AOAs, IBOs, BIn0),
    % (the rewrite drops a lookup that holds for every value of its field,
    % hp(H) say, which with the field unbound generated its values: with
    % sums, the partner's fields the body reads are bound to each value,
    % but for a whole state of over 4,096 values, left to the body)
    % (and while the combinations of the fields bound stay at most 4,096:
    % past that the rest are left to the body, so that the runs do not
    % multiply with a product of fields, a bag's slots, say)
    ( DRecs == [] -> BIn1 = BIn0 ; include(small_rec, BRaw, BSm0), capped_recs(BSm0, 4096, BSm), append(BIn0, BSm, BIn1) ),
    dedup_recs(BIn1, BInner),
    joint_sums(IBOs, NR, JointSB).
small_rec(whole(_, _, _, FCT)) :- ct_count(FCT, N), N =< 4096.
small_rec(joint(_, _, _, _, Ts)) :- length(Ts, N), N =< 4096.
capped_recs([], _, []).
capped_recs([R|Rs], Room, Out) :-
    ( R = whole(_, _, _, FCT) -> ct_count(FCT, N) ; R = joint(_, _, _, _, Ts), length(Ts, N) ),
    (   N =< Room -> Room1 is Room // max(1, N), Out = [R|Out1], capped_recs(Rs, Room1, Out1)
    ;   capped_recs(Rs, Room, Out) ).

% Preps p(K, Const, Ins) per sum; the source's other summed fields (AOVs,
% a list of variables per sum) with their assocs (AOAs); I-BOs, the
% partner's other summed fields per sum; and the partner's summed fields
% it reads
prep_sums([], _, _, _, [], [], [], [], []).
prep_sums([derived(K, Ts, C, _)|Ds], I, ARaw, BRaw, [p(K, C, Ins)|Ps], [AVs|AOVs], [AAs|AOAs], [I-BOs|IBOs], BIn) :-
    split_terms(Ts, ARaw, BRaw, Ins, AOs, BOs),
    pairs_keys_values(AOs, AVs, AAs),
    b_inner(Ins, BRaw, BIn1),
    I1 is I + 1,
    prep_sums(Ds, I1, ARaw, BRaw, Ps, AOVs, AOAs, IBOs, BIn2),
    append(BIn1, BIn2, BIn).
b_inner([], _, []).
b_inner([i(R, _)|Is], BRaw, Out) :-
    ( member(R1, BRaw), R1 == R -> Out = [R|Out1] ; Out = Out1 ),
    b_inner(Is, BRaw, Out1).

% derived keys as the analysis would find them (lib/rd_derived.pl), unless
% they are off or the clause carries or releases bonds
game_rewrite(Model, Recs, B1, PR, PC, PD, B2, PR2, DRecs) :-
    (   \+ nb_current(rd_derived, false),
        \+ ( sub_term(X, B1), compound(X), functor(X, Fn, _), memberchk(Fn, ['$rd_carry', '$rd_release', '$rd_site_carry']) ),
        rd_derived:derived_rewrite(Model, Recs, [], B1, PR, PC, PD, [], B2a, PR2a, DRecs0)
    ->  B2 = B2a, PR2 = PR2a, DRecs = DRecs0
    ;   B2 = B1, PR2 = PR, DRecs = [] ).

% a field the body or rate reads, that occurs twice, or a joint field its
% pattern gives in part
key_rec(BVs, InVs, R) :-
    rd_analyze:rec_vars(R, Vs),
    (   R = joint(Hs, _, _, _, _), \+ rd_analyze:is_set_of_vars(Hs) -> true
    ;   member(V, Vs), ( rd_analyze:member_eq(V, BVs) -> true ; rd_analyze:occurrences(V, InVs, N), N > 1 ) ), !.

rec_value(whole(V, _, _, _), V).
rec_value(joint(Hs, _, _, _, _), Hs).

dedup_recs([], []).
dedup_recs([R|Rs], [R|Out]) :- exclude(==(R), Rs, Rs1), dedup_recs(Rs1, Out).


% a sum's terms: Ins i(Rec, Assoc Value->X) for raw keys (the source's,
% bound with the group, or the partner's, bound to each value), AOs
% Var-Assoc for the source's other fields (the group's share), BOs
% Var-[X per code] for the partner's other fields
split_terms([], _, _, [], [], []).
split_terms([term(R, CXs)|Ts], ARaw, BRaw, Ins, AOs, BOs) :-
    rec_value(R, V),
    (   ( member(R1, ARaw) ; member(R1, BRaw) ), rec_value(R1, V1), V1 == V
    ->  term_assoc(R, CXs, A), Ins = [i(R, A)|Ins1], AOs = AOs1, BOs = BOs1
    ;   arg(2, R, a)
    ->  term_assoc(R, CXs, A), AOs = [V-A|AOs1], Ins = Ins1, BOs = BOs1
    ;   BOs = [V-CXs|BOs1], Ins = Ins1, AOs = AOs1 ),
    split_terms(Ts, ARaw, BRaw, Ins1, AOs1, BOs1).

term_assoc(whole(_, _, _, FCT), CXs, A) :-
    findall(Val-X, ( member(Code-X, CXs), decode(FCT, Code, Val) ), Ps), list_to_assoc(Ps, A).
term_assoc(joint(_, _, _, _, Tuples), CXs, A) :-
    findall(Tu-X, ( member(Code-X, CXs), nth0(Code, Tuples, Tu) ), Ps), list_to_assoc(Ps, A).

% the reachable vectors of the partner's other summed fields' shares, one
% entry per sum (a field in several sums moves them together)
joint_sums(IBOs, NR, Set) :-
    foldl([_-BOs, A0, A1]>>( pairs_keys(BOs, Vs1), append(A0, Vs1, A1) ), IBOs, [], Vs0), dedup_recs(Vs0, Vs),
    length(Z, NR), maplist(=(0), Z),
    foldl(field_vectors(IBOs, NR), Vs, [Z], Set).
field_vectors(IBOs, NR, V, S0, S) :-
    findall(I-CXs, ( member(I-BOs, IBOs), member(V1-CXs, BOs), V1 == V ), ICs),
    ICs = [_-CXs0|_],
    numlist_from0(NR, Is),
    findall(Vec, ( member(Code-_, CXs0), maplist(share_at(ICs, Code), Is, Vec) ), Vecs0),
    sort(Vecs0, Vecs),
    findall(S1, ( member(A, S0), member(Vc, Vecs), maplist([P, Q, R]>>(R is P + Q), A, Vc, S1) ), S2),
    sort(S2, S).
share_at(ICs, Code, I, X) :- ( member(I-CXs, ICs) -> memberchk(Code-X, CXs) ; X = 0 ).
numlist_from0(N, Is) :- N1 is N - 1, ( N1 < 0 -> Is = [] ; numlist(0, N1, Is) ).

% the case's key effects on the kind's states it matches
% (the states by their places in the kind: a findall copies what it
% collects, and a state is a large term)
case_key_effects(Model, M, HB, Case, KS, KEs) :-
    KS = ks(_, KindI, _, _),
    Case = gc(PA, _, _, _, ARawVals, AOVs, AOAs, _, _, _),
    findall((Vals-SAs)-I, ( member(I-T, KindI), copy_term(t(PA, ARawVals, AOVs), t(T1, Vals, AOVs1)), T1 = T,
                            maplist(shares, AOVs1, AOAs, SAs) ), GTs0),
    keysort(GTs0, GTs), group_pairs_by_key(GTs, Groups),
    case_answers(Model, Case, NAll),
    findall(KEs1, ( member(G-Ts, Groups), group_key_effects(Model, M, HB, Case, NAll, G, Ts, KS, KEs1) ), KEss),
    append(KEss, KEs).
shares(Vs, As, S) :- shares(Vs, As, 0, S).
shares([], [], S, S).
shares([V|Vs], [A|As], S0, S) :- get_assoc(V, A, X), S1 is S0 + X, shares(Vs, As, S1, S).

% (each distinct answer is kept once, and the runs stop after 100,000
% partners with the answers found so far: a body that leaves many of the
% partner's fields to generate, a put into a bag of five slots, makes a
% million partners alike in what matters here, which keys the rate reads
% and what the source becomes; so past the cap the keys are a sample of
% the partners, a heuristic for the viewer's buttons. The cap counts
% partners, the same in every Prolog build, where an inference limit is
% not: rd_unfold, bounded_true/2.)
%
% (a group stops as soon as it has every answer it could give, NAll of
% them, case_answers/3: the fight clause, one key and no swap, has one
% answer per group, found by the first partner the blow can hit, where the
% runs over every partner took 10 s a direction)
group_key_effects(_, _, _, _, 0, _, _, _, []) :- !.
group_key_effects(Model, M, HB, gc(PA, PC, B2, PR2, ARawVals, _, _, BInner, Preps, JointSB), NAll0, Vals-SAs, Ts, ks(_, _, KindT, KA), KEs) :-
    nb_setval(rd_key_runs, []),
    ( ground(Vals) -> NAll = NAll0 ; NAll = any ),
    C = c(0),
    (   catch(forall(distinct(R, ( R = r(PA, KN, Moves, PC), ARawVals = Vals, maplist(bind_rec, BInner),
                                   member(SB, JointSB), bind_sums(Preps, SAs, SB), key_run_step(C),
                                   with_effects(M:B2, Es), rate_key(5, PR2, Es, KN, Moves) )),
                     ( nb_getval(rd_key_runs, A0), A1 = [R|A0], nb_setval(rd_key_runs, A1),
                       ( integer(NAll), length(A1, NAll) -> throw(rd_key_answers_all) ; true ) )),
                 E, ( E == rd_key_answers_all -> true ; E == rd_key_runs_cap -> true ; fail ))
    ->  nb_getval(rd_key_runs, Rs0), sort(Rs0, Rs),
        findall(X, ( member(R, Rs), R = r(_, KN, Mv, _), X = k(KN, Mv)
                   ; member(R, Rs), \+ ( R = r(RA, _, false, RC), RA == RC ),
                     member(TI, Ts), arg(TI, KindT, T), copy_term(R, r(T1, KN, Mv, New)), T1 = T,
                     \+ ( Mv == false, New == T ), new_index(New, T, TI, KA, NI), X = e(KN-TI-Mv-NI) ), KEs)
    ;   findall(T-HA-REs, ( member(TI, Ts), arg(TI, KindT, T),
                            catch(run_bounded(Model, clause_run(M, HB, T, HA, REs), character_keys), _, fail) ), Runs),
        runs_key_effects(Runs, KEs1),
        findall(X, ( member(KN-T-Mv-New, KEs1), get_assoc(T, KA, TI), effect_items(KN, TI, Mv, New, T, KA, X) ), KEs) ).
key_run_step(C) :- arg(1, C, N0), N is N0 + 1, ( N > 100_000 -> throw(rd_key_runs_cap) ; nb_setarg(1, C, N) ).

% case_answers(+Model, +Case, -N): how many distinct answers r(PA, Key,
% Moves, PC) a group of the case can give at most, or any. With the
% source's raw keys bound, PA and PC are fixed when every variable of PC
% is one of PA's that no part of the run touches (a field only the
% outputs copy); the answers then differ only in the key and whether the
% outcome swaps, and the keys a run can read are found from the clauses,
% clause_keys/4.
case_answers(Model, gc(PA, PC, B2, PR2, ARawVals, _, _, BInner, Preps, JointSB), N) :-
    term_variables(ARawVals, RawVs), term_variables(PA, AVs), term_variables(PC, CVs),
    term_variables(t(B2, PR2, BInner, Preps, JointSB), RunVs),
    (   forall(member(V, CVs), ( rd_analyze:member_eq(V, AVs), ( rd_analyze:member_eq(V, RawVs) ; \+ rd_analyze:member_eq(V, RunVs) ) )),
        clause_keys(Model, B2-PR2, Ks, Swap)
    ->  length(Ks, NK), ( Swap == true -> N is 2 * NK ; N = NK )
    ;   N = any ).

% clause_keys(+Model, +Goal, -Keys, -Swap): the key names '$key'(K) can
% take in a run of Goal (sorted), and whether the run can swap; fails when
% a key is not known from the clauses (a key computed or read from a
% table). Each helper predicate's summary is a set of k(Key), a(I) (the
% value of its I-th argument at the call), swap and top, the least fixpoint
% over its clauses, every compound subterm of a body that names a helper
% taken as a call to it.
clause_keys(Model, G, Ks, Swap) :-
    key_summaries(Model, Summ),
    term_items(G, none, Summ, Is0), sort(Is0, Is),
    \+ memberchk(top, Is),
    findall(K, member(k(K), Is), Ks0), sort(Ks0, Ks),
    ( memberchk(swap, Is) -> Swap = true ; Swap = false ).

key_summaries(Model, Summ) :-
    model_module(Model, Mod),
    (   nb_current(rd_key_summ, Mod-Summ0) -> Summ = Summ0
    ;   model_hclauses(Model, hclauses(HCs, _)),
        findall(F/A, ( member(hc(H, _, _), HCs), functor(H, F, A) ), Ps0), sort(Ps0, Ps),
        (   member(hc(_, B, _), HCs), sub_term(X, B), compound(X), compound_name_arity(X, call, _)
        ->  findall(P-[top], member(P, Ps), PIs), list_to_assoc(PIs, Summ)
        ;   % (key/2 reads its first argument, whether or not its
            % clause is among the model's)
            findall(P-[], member(P, Ps), PIs), list_to_assoc(PIs, S00), put_assoc(key/2, S00, [a(1)], S0),
            summ_fix(HCs, S0, Summ) ),
        nb_setval(rd_key_summ, Mod-Summ) ).
summ_fix(HCs, S0, S) :-
    foldl(summ_clause, HCs, S0-false, S1-Changed),
    ( Changed == true -> summ_fix(HCs, S1, S) ; S = S1 ).
summ_clause(hc(H, B, _), S0-C0, S1-C1) :-
    functor(H, F, A), H =.. [_|HArgs],
    foldl(head_items(H), HArgs, [], HIs),
    term_items(B, H, S0, BIs),
    append(HIs, BIs, Is0), sort(Is0, Is),
    get_assoc(F/A, S0, Old),
    ord_union(Old, Is, New),
    ( New == Old -> S1 = S0, C1 = C0 ; put_assoc(F/A, S0, New, S1), C1 = true ).
head_items(H, Arg, Is0, Is) :-
    findall(I, ( sub_term(X, Arg), compound(X), X = '$key'(K), key_item(K, H, I) ), Is1),
    append(Is0, Is1, Is).

% the items of a body (or of a goal and its rate, H none): its '$key'
% terms, swaps and calls
term_items(T, H, Summ, Is) :-
    findall(I, ( sub_term(X, T), term_item(X, H, Summ, I) ), Is).
term_item(X, _, _, swap) :- ( X == '$rd_swap' ; X == swap ), !.
term_item(X, H, _, I) :- compound(X), X = '$key'(K), !, key_item(K, H, I).
term_item(X, H, Summ, I) :-
    callable(X), functor(X, F, A), get_assoc(F/A, Summ, CIs), member(CI, CIs),
    (   CI = a(J) -> arg(J, X, Y), key_item(Y, H, I)
    ;   I = CI ).
% a key K at a call or in a clause with head H: a constant, an argument of
% H, or unknown
key_item(K, H, I) :-
    (   atomic(K) -> I = k(K)
    ;   var(K), H \== none, H =.. [_|HArgs], nth1(J, HArgs, V), V == K -> I = a(J)
    ;   I = top ).

bind_rec(whole(V, _, _, FCT)) :- type_member(FCT, V, _).
bind_rec(joint(Hs, _, _, _, Ts)) :- member(Hs, Ts).

% (plain loops: these run for every partner a group's run binds)
ins_sum([], S, S).
ins_sum([i(R, A)|Is], S0, S) :- rec_value(R, V), get_assoc(V, A, X), S1 is S0 + X, ins_sum(Is, S1, S).
bind_sums([], [], _).
bind_sums([p(K, C, Ins)|Ps], [SA|SAs], [SB|SBs]) :-
    ins_sum(Ins, 0, In),
    K is C + In + SA + SB,
    bind_sums(Ps, SAs, SBs).

% clause_runs(+Model, +M, +H-B, +Kind, -Runs): T-HA-REs for each state T
% of Kind that the clause's source matches, HA the head's arity and REs
% its proofs' Rate-Effects-NewState. The states run under one bound; if
% that fails (out of budget, or an error for some state) each runs under
% its own, as one at a time, and a state whose run fails is left out.
clause_runs(Model, M, HB, Kind, Runs) :-
    (   catch(run_bounded(Model, findall(T-HA-REs, ( member(T, Kind), clause_run(M, HB, T, HA, REs) ), Runs0),
                          character_keys), _, fail)
    ->  Runs = Runs0
    ;   findall(T-HA-REs, ( member(T, Kind),
                            catch(run_bounded(Model, clause_run(M, HB, T, HA, REs), character_keys), _, fail) ), Runs) ).
clause_run(M, H-B, T, HA, REs) :-
    copy_term(H-B, H1-B1), arg(1, H1, A), \+ A \= T, A = T,
    functor(H1, _, HA), ( HA =:= 3 -> RI = 3, NI = 2 ; RI = 5, NI = 3 ),
    findall(Rt-Es-N1, ( with_effects(M:B1, Es), arg(RI, H1, Rt), arg(NI, H1, N1) ), REs).

% key_raises(+Rate, +Key): pressing Key can raise Rate. With latest-held
% keys (the default) pressing Key makes it the cursor's one key: its rate
% then (Key 1, every other indicator 0) against the rate with no key or
% with another key the rate reads latest. With independent keys, for some
% setting of the rate's other indicators (each 0 or 1). A key read only as
% (1 - G), "while it is not pressed", does not act in that reaction (snake's
% forward step slows while a side arrow is held). A rate that does not
% evaluate this way (time, a basis) counts as raised.
key_raises(Rt, KN) :- ( nb_current(rd_keys_mode, Mode) -> true ; Mode = latest ), key_raises(Mode, Rt, KN).
:- table key_raises/3.
key_raises(latest, Rt, KN) :- !,
    findall(I, ( sub_term(X, Rt), compound(X), X = '$key'(I), I \== KN ), Is0), sort(Is0, Is),
    ind_value(Rt, KN-1, [], R1),
    once(( ( Ps = [] ; member(I, Is), Ps = [I-1] ), ind_value(Rt, KN-0, Ps, R0),
           ( number(R1), number(R0) -> R1 > R0 ; true ) )).
key_raises(independent, Rt, KN) :-
    findall(I, ( sub_term(X, Rt), ( X == '$idle' -> I = '$idle' ; compound(X), X = '$key'(I), I \== KN ) ), Is0),
    sort(Is0, Is), length(Is, NI),
    (   NI > 6 -> true
    ;   length(Vs, NI), once(( bits01(Vs), pairs_keys_values(Ps, Is, Vs),
                               ind_value(Rt, KN-1, Ps, R1), ind_value(Rt, KN-0, Ps, R0),
                               (   number(R1), number(R0) -> R1 > R0 ; true ) )) ).
ind_value(Rt, KN-G, Ps, V) :-
    ind_sub(Rt, KN-G, Ps, E), catch(V is E, _, V = unknown).
ind_sub(X, _, Ps, V) :- X == '$idle', !, ( memberchk('$idle'-V, Ps) -> true ; V = 0 ).
ind_sub(X, KN-G, Ps, V) :- compound(X), X = '$key'(I), !, ( I == KN -> V = G ; memberchk(I-V, Ps) -> true ; V = 0 ).
ind_sub(X, _, _, X) :- \+ compound(X), !.
ind_sub(X, KG, Ps, Y) :- X =.. [F|As], ind_subs(As, KG, Ps, Bs), Y =.. [F|Bs].
ind_subs([], _, _, []).
ind_subs([A|As], KG, Ps, [B|Bs]) :- ind_sub(A, KG, Ps, B), ind_subs(As, KG, Ps, Bs).
bits01([]).
bits01([V|Vs]) :- member(V, [0, 1]), bits01(Vs).

% Facing: State-Dir for the states of the kind that face a direction: by
% their icons (face(Dir)), else by the one key that moves them in a
% direction depending on the state (one direction for each state, more
% than one in all)
facing(Icons, KindT, KNs, KFs, Facing) :-
    (   Icons \== [] -> Facing = Icons
    ;   findall(Fs, ( member(KN, KNs),
                      findall(T-D, ( member(KN-f(TI, D, true, _, _), KFs), arg(TI, KindT, T) ), Fs0), sort(Fs0, Fs),
                      Fs = [_, _|_], pairs_keys(Fs, Ts), sort(Ts, STs), length(STs, N), length(Fs, N),
                      pairs_values(Fs, Ds), sort(Ds, [_, _|_]) ), Movers),
        ( Movers = [Facing] -> true ; Facing = [] ) ).
% (looked up in the compile cache by the kind and the icon clauses with
% the helpers they reach, and kept by the states' places in the kind)
facing_icons(Model, M, HCs, KH, Kind, Icons) :-
    findall(c(P, Os, B), member(hc(icon(P, _, Os), B, _), HCs), ICs),
    findall(B, member(c(_, _, B), ICs), Bs), list_conj(Bs, Conj), reach_hash(Model, Conj, RH),
    cached(facing(KH, ICs, RH), state_faces(Model, M, HCs, Kind, 1, IIcons), IIcons),
    KindT =.. [kind|Kind],
    findall(T-D, ( member(I-D, IIcons), arg(I, KindT, T) ), Icons).
state_faces(_, _, _, [], _, []).
state_faces(Model, M, HCs, [T|Kind], I, Icons) :-
    (   once(( member(hc(icon(P, _, Os), B, _), HCs), copy_term(P-Os-B, P1-Os1-B1),
               \+ P1 \= T, P1 = T,
               catch(run_bounded(Model, once(M:B1), facing), _, fail),
               memberchk(face(D), Os1), integer(D) ))
    ->  Icons = [I-D|Icons1]
    ;   Icons = Icons1 ),
    I1 is I + 1,
    state_faces(Model, M, HCs, Kind, I1, Icons1).

faces(fa(A, L), T, D) :- !, ( ground(T) -> get_assoc(T, A, D) ; memberchk(T-D, L) ).
faces(Facing, T, D) :- memberchk(T-D, Facing).

% relative_role(+Key, +KFs, +KindT, +Facing, +Offs, -Role)
relative_role(KN, KFs, KindT, Facing0, Offs, Role) :-
    Facing0 \== [],
    % (looked up by state: a kind can have tens of thousands of states)
    ( forall(member(T0-_, Facing0), ground(T0)), catch(list_to_assoc(Facing0, FA), _, fail) -> Facing = fa(FA, Facing0) ; Facing = Facing0 ),
    findall(T-D, ( member(KN-f(TI, D, true, _, _), KFs), arg(TI, KindT, T) ), Moves),
    findall(T-N, ( member(KN-f(TI, _, false, NI, _), KFs), NI \== same, arg(TI, KindT, T),
                   ( integer(NI) -> arg(NI, KindT, N) ; N = '$rd_other' ) ), Turns),
    (   Moves \== []
    ->  findall(R, ( member(T-D, Moves), move_role(T, D, Facing, Offs, R) ), Rs), length(Moves, NM), length(Rs, NM)
    ;   Turns \== [],
        findall(R, ( member(T-N, Turns), turn_role(T, N, Facing, Offs, R) ), Rs), length(Turns, NT), length(Rs, NT) ),
    sort(Rs, [Role]).
move_role(T, D, Facing, Offs, R) :-
    faces(Facing, T, FD), nth0(FD, Offs, d(FX, FY)), nth0(D, Offs, d(X, Y)),
    (   X == FX, Y == FY -> R = forward
    ;   X =:= -FX, Y =:= -FY -> R = backward ).
turn_role(T, N, Facing, Offs, R) :-
    faces(Facing, T, FD), faces(Facing, N, ND), nth0(FD, Offs, d(X, Y)), nth0(ND, Offs, d(NX, NY)),
    (   NX =:= Y, NY =:= -X -> R = left            % (screen coordinates: y grows down)
    ;   NX =:= -Y, NY =:= X -> R = right
    ;   NX =:= -X, NY =:= -Y -> R = reverse ).

% The states some reaction of which has a rate reading a key (a keyed
% table of true): a reaction clause (pair, per direction, or site) whose
% source unifies with the state and one of whose proofs gives a rate
% containing '$key'(K).
responsive_states(Model, CT, M, Table) :-
    model_rclauses(Model, R0),
    ( model_dir_rclauses(Model, Rs) -> append(Rs, R1) ; R1 = [] ),
    model_site_clauses(Model, Sites),
    findall(H-B, ( member(rc(_, H, B, _, _), R0) ; member(rc(_, H, B, _, _), R1) ; member(sc(H, B, _), Sites) ), Cls),
    findall(kc(A, Rd), ( member(H-B, Cls), reaction_reads(H, B, A, Rd) ), KCs),
    model_hclauses(Model, hclauses(HCs, _)), key_readers(HCs, KPs),
    include(may_read_key(KPs), Cls, KeyCls),
    keyed_table(Model, CT, KCs, reads_key(Model, M, KeyCls), Table).

% key_readers(+HCs, -KPs): the predicates whose proofs can reach key/2 (the
% only source of '$key'(K)), by a fixpoint over the helper clauses, every
% subterm of a body counting as a call; all if some body calls a goal it
% builds (call/N), which this cannot follow
key_readers(HCs, KPs) :-
    (   member(hc(_, B, _), HCs), sub_term(G, B), compound(G), compound_name_arity(G, call, _) -> KPs = all
    ;   key_readers_(HCs, [key/2], KPs) ).
key_readers_(HCs, KPs0, KPs) :-
    findall(F/A, ( member(hc(H, B, _), HCs), functor(H, F, A), \+ memberchk(F/A, KPs0),
                   ( mentions(B, KPs0) ; has_key_term(H-B) ) ), New0),
    sort(New0, New),
    (   New == [] -> KPs = KPs0
    ;   append(KPs0, New, KPs1), key_readers_(HCs, KPs1, KPs) ).
mentions(T, KPs) :- sub_term(G, T), callable(G), functor(G, F, A), memberchk(F/A, KPs), !.
may_read_key(all, _) :- !.
may_read_key(KPs, H-B) :- ( mentions(B, KPs) ; has_key_term(H-B) ), !.
has_key_term(T) :- sub_term(X, T), compound(X), compound_name_arity(X, '$key', 1), !.
% what a reaction clause's rate can depend on, besides its source A: the
% neighbour, the direction, the rate and the body (not the outputs)
reaction_reads(r(A, _, R), B, A, R-B) :- !.
reaction_reads(H, B, A, Nb-R-Dir-B) :- H =.. [r, A, Nb, _, _, R|Dir].
reads_key(Model, M, Cls, S, true) :-
    once(( member(H-B, Cls), copy_term(H-B, H1-B1), arg(1, H1, A), \+ A \= S, A = S,
           functor(H1, _, Ar), ( Ar =:= 3 -> RI = 3 ; RI = 5 ),
           catch(run_bounded(Model, findall(Rt, ( M:B1, arg(RI, H1, Rt) ), Rts), responsive), _, fail),
           member(Rt1, Rts), sub_term(T, Rt1), compound(T), T = '$key'(_) )).

% Per policy: the states it plays, each with its features (a list of numbers,
% one length per policy).
drive_json(Model, M, CT, HCs, Policies, Table) :-
    drive_clauses(HCs, DCs, KCs),
    (   DCs == [] -> Policies = [], Table = null
    ;   keyed_table(Model, CT, KCs, drive_value(Model, M, DCs), Table),
        findall(PS-L, ( member([PS, F], Table.values), length(F, L) ), PLs0), sort(PLs0, PLs),
        findall(PS, member(PS-_, PLs), PSs0), sort(PSs0, PSs),
        findall(_{ policy: PS, features: L },
                ( member(PS, PSs), findall(L1, member(PS-L1, PLs), Ls),
                  ( Ls = [L] -> true ; rd_error(drive_features_of_different_lengths, PS-Ls) ) ),
                Policies) ).
drive_clauses(HCs, DCs, KCs) :-
    findall(H-B, ( member(hc(H, B, _), HCs), functor(H, drive, 3) ), DCs),
    findall(kc(S, P-F-B), member(drive(P, S, F)-B, DCs), KCs).
drive_value(Model, M, DCs, S, [PS, F]) :- drive_of(Model, M, DCs, S, P, F), str(P, PS).
% The states policy P plays: one of each class of the fields drive/3 reads
% (lib/rd_keyed.pl), with its features
drive_states(Model, CT, P, States) :-
    model_module(Model, M), model_hclauses(Model, hclauses(HCs, _)),
    drive_clauses(HCs, DCs, KCs),
    keyed_states(Model, CT, KCs, Reps),
    findall(S-F, ( member(S, Reps), drive_of(Model, M, DCs, S, P1, F), P1 == P ), States).
drive_of(Model, M, DCs, S, P, F) :-
    member(H-B, DCs), copy_term(H-B, drive(P, S1, F)-B1), S1 = S,
    run_bounded(Model, findall(P-F, M:B1, [P-F|_]), drive), !,
    ( atom(P), is_list(F), forall(member(X, F), number(X)) -> true
    ; rd_error(bad_drive, drive(P, S, F)-'drive(Policy, State, Features): Policy an atom, Features a list of numbers') ).


% happen(Shape, Owner, Rate): gamma waits of shape Shape (inf: regular, 1:
% exponential) and mean 1/Rate, for the owner's one clock: world(Name) (or a
% bare atom) or terminal(Name), one clock per terminal
trigger_json(happen(Sh, Ow, R), L, _{ shape: ShJ, owner: OS, kind: KS, rate: R }) :-
    (   ground(Ow), ( Sh == inf ; number(Sh), Sh > 0 ), number(R), R > 0
    ->  true
    ;   rd_error(happen_head_not_a_clock, line(L, happen(Sh, Ow, R))-'happen(Shape, Owner, Rate): Shape a number or inf, Owner world(Name) or terminal(Name), Rate a positive number') ),
    ( Sh == inf -> ShJ = "inf" ; ShJ = Sh ),
    ( Ow = terminal(N) -> KS = "terminal" ; Ow = world(N) -> KS = "world" ; N = Ow, KS = "world" ),
    format(string(OS), '~q', [N]).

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

% A character's spawn cells: spawn(Name, X, Y)'s answers for it, in the
% order found (each once), or [] and dynamic when its clauses read the game
spawn_cells(Model, M, HCs, Nm, Pts, Dyn) :-
    findall(H-B, ( member(hc(H, B, _), HCs), H = spawn(N0, _, _), \+ N0 \= Nm ), Cls),
    catch(( run_bounded(Model, findall([X, Y], ( member(spawn(N1, X, Y)-B1, Cls), copy_term(spawn(N1, X, Y)-B1, spawn(Nm, X, Y)-B2),
                                                  M:B2, integer(X), integer(Y) ), Pts0), spawn),
            foldl([P, S0, S]>>( memberchk(P, S0) -> S = S0 ; append(S0, [P], S) ), Pts0, [], Pts), Dyn = false ),
          rd(game_read_outside_a_trigger, _), ( Pts = [], Dyn = true )).

% the same, ground, in the order found (each answer once)
answers_in_order(Model, HCs, Template, As) :-
    model_module(Model, M), functor(Template, F, Ar),
    findall(H-B, ( member(hc(H,B,_), HCs), functor(H, F, Ar) ), Cs),
    run_bounded(Model, findall(T, ( member(H-B, Cs), copy_term(H-B, T-B1), T = Template, M:B1 ), As0), game(F/Ar)),
    foldl([A, S0, S]>>( memberchk(A, S0) -> S = S0 ; append(S0, [A], S) ), As0, [], As),
    forall(member(A, As), ( ground(A) -> true ; rd_error(game_clause_not_ground, A) )).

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

%% keys

default_code(up, "ArrowUp").       default_code(down, "ArrowDown").
default_code(left, "ArrowLeft").   default_code(right, "ArrowRight").
default_code(space, " ").          default_code(enter, "Enter").

% The keys read by key/2 in rates, in their order: each one's browser code
% (key_code/2 or the default) and how long a tap stays latched if nothing
% processes it (key_latch(Key, Ms), the first answer for the key, so a clause
% with Key unbound sets a default; otherwise 250 ms), and how a held key
% repeats (key_repeat(Key, Delay, Repeat) in ms, likewise; otherwise 0, 0: a
% held key is active the whole time it is held).
indicator_keys(Model, Names, Info) :-
    model_hclauses(Model, hclauses(HCs, _)),
    answers(Model, HCs, key_code(_, _), KCs),
    answers_open(Model, HCs, key_latch(_, _), Lats),
    answers_open(Model, HCs, key_repeat(_, _, _), Reps),
    findall(_{ key: KS, code: Code, latch_ms: Ms, delay_ms: DJ, repeat_ms: RJ },
            ( member(K, Names), str(K, KS),
              ( key_code_of(KCs, K, Code) -> true ; rd_error(key_without_code, K-'name it with key_code(Key, Code)') ),
              ( member(key_latch(K1, Ms0), Lats), K1 = K -> true ; Ms0 = 250 ),
              ( number(Ms0), Ms0 >= 0 -> Ms = Ms0 ; rd_error(bad_key_latch, key_latch(K, Ms0)) ),
              ( member(key_repeat(K2, D0, R0), Reps), K2 = K -> true ; D0 = 0, R0 = 0 ),
              ( repeat_ms(D0, DJ), repeat_ms(R0, RJ) -> true ; rd_error(bad_key_repeat, key_repeat(K, D0, R0)-'times in ms, or inf') ) ),
            Info).
% (inf, never, as the string "inf" in JSON)
repeat_ms(X, J) :- ( X == inf -> J = "inf" ; number(X), X >= 0, J = X ).

key_code_of(KCs, K, Code) :-
    (   member(key_code(K, C), KCs) -> atom_string(C, Code)
    ;   default_code(K, Code) -> true
    ;   atom(K), atom_length(K, 1) -> atom_string(K, Code)
    ;   atom_string(K, Code) ).

%% meters

meter_json(Ctx, meter(N, Spec), J) :-
    ( atomic(N) -> str(N, NS) ; rd_error(bad_meter_name, N) ),
    (   Spec = stock(I, Lo, Hi), maplist(number, [I, Lo, Hi]), Lo =< I, I =< Hi
    ->  J = _{ name: NS, kind: "stock", initial: I, min: Lo, max: Hi }
    ;   Spec = count(P)
    ->  cases(Ctx, P, Cs), J = _{ name: NS, kind: "count", cases: Cs }
    ;   Spec = supply(P), Ctx = ctx(_, CT, _)
    ->  code(CT, P, C), J = _{ name: NS, kind: "supply", particle: C }
    ;   Spec = memory(K), atom(K)
    ->  str(K, KS), J = _{ name: NS, kind: "memory", key: KS }
    ;   rd_error(bad_meter, meter(N, Spec)) ).

show_json(show(Me, Style, Label, Corner), _{ meter: MS, style: SJ, label: LS, corner: CS }) :-
    str(Me, MS), str(Label, LS),
    ( memberchk(Corner, [top_left, top_right, bottom_left, bottom_right]) -> str(Corner, CS)
    ; rd_error(bad_show_corner, Corner) ),
    (   Style = number(D), integer(D) -> SJ = _{ kind: "number", digits: D }
    ;   Style = bar(Mx, Col), number(Mx) -> str(Col, CoS), SJ = _{ kind: "bar", max: Mx, color: CoS }
    ;   Style = pips(Mx, Col), integer(Mx) -> str(Col, CoS), SJ = _{ kind: "pips", max: Mx, color: CoS }
    ;   rd_error(bad_show_style, Style) ).
