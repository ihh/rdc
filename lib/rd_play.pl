:- module(rd_play, [ play_load/2,     % +File, -Counts (begin and happen)
                     play_seed/1,     % +Seed
                     play_run/4,      % +begin|happen, +Index, +Self, -Json
                     play_paint/5,    % +Tool, +X, +Y, +Self, -Json
                     play_spawns/3    % +Name, +Self, -Json
                   ]).

/** <module> Running a game's triggers while it is played.

The game layer (runtime/rd_game.mjs) runs begin/0 when the world starts and
each happen/3 clause when its clock rings: a world timer's once, a
terminal's for each terminal, with self/1 its terminal. They are ordinary
Prolog in the model's module, run here, on the WebAssembly build of
SWI-Prolog, in step with the game's ticks. A run looks for the first proof of
the clause's body. Its effects (write/3, spray/6, place/3, respawn/4,
remove_cursor/1, press/2, release/2, store/2, restart, gain/3, all_gain/2,
say/1, pause/1, finish/1) are performed as Prolog output is: in
the order they are called, and kept on backtracking, so effects inside
forall/2 count. If the body succeeds they come back as JSON for the game to
apply, all of them or none (a stock meter may not go below its minimum); if
it fails, none. A script acts only for its own terminal.

While a script runs, read/3, count_type/2, locate/3, removed/1, cursor_at/3
and measure/3 reach the board, the cursors and the meters through functions
the game sets on globalThis (rdCell, rdSites, rdCells, rdCount, rdCountPattern, rdLocate,
rdRemoved, rdCursorAt, rdMeasure). Outside a script (when a reaction is
tabulated, at compile time) they raise game_read_outside_a_trigger.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_seed).
:- use_module(rd_route).
:- use_module(rd_pattern, []).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(http/json)).

%!  play_load(+File, -Counts)
%   Load the model for play. Counts: _{begin: Nb, happen: Nh}.
play_load(File, _{ begin: NB, happen: NH }) :-
    % untabled: a helper's answers come in clause order, as the game's
    % interpreter gives them (rd_pattern, runtime/rd_vm.mjs)
    load_model(File, [untabled(true)], Model),
    infer_cell_type(Model, CT),
    model_module(Model, M),
    model_hclauses(Model, hclauses(HCs, _)),
    findall(B, member(hc(begin, B, _), HCs), Begins),
    findall(B, member(hc(happen(_, _, _), B, _), HCs), Happens),
    length(Begins, NB), length(Happens, NH),
    nb_setval(rd_play, play(M, CT, Begins, Happens)),
    retractall(pattern_codes_cache(_, _)).

play_seed(Seed) :- seed_random(Seed).

%!  play_run(+Kind, +Index, +Self, -Json)
%   Run begin clause (or happen clause) Index once, for terminal Self (an
%   integer; -1 for the world). Json: a list of effects, or {"error": Text}.
play_run(Kind, I, Self, Json) :-
    nb_getval(rd_play, play(M, CT, Bs, Hs)),
    (   atom_string(begin, Kind) -> nth0(I, Bs, Body0)
    ;   nth0(I, Hs, Body0) ),
    copy_term(Body0, Body),                 % (bindings of a cut query outlive it)
    ( integer(Self), Self >= 0 -> S = Self ; S = none ),
    ( atom_string(begin, Kind) -> script_limit(begin, Lim) ; script_limit(timer, Lim) ),
    catch(( b_setval(rd_self, S), run_body(M, Body, Es, Lim), maplist(effect_json(CT, S), Es, J0), exclude(==(none), J0, J) ),
          Err, error_json(Err, J)),
    with_output_to(string(Json), json_write(current_output, J, [width(0)])).

% A run's budget of inferences: a script that runs past it is stopped (an
% error, which the game takes as a failed run), so that no script, however
% written, can hang the game. begin/0 builds levels and gets more.
script_limit(begin, 5000000).
script_limit(timer, 500000).

%!  play_paint(+Tool, +X, +Y, +Self, -Json)
%   A painting tool written in Prolog, used at (X, Y) by terminal Self (an
%   integer; -1: no terminal, as when editing): the model's paint(Tool, X, Y),
%   Tool given as text, with self(T) the painting terminal. No proof:
%   nothing happens.
play_paint(ToolText, X, Y, Self, Json) :-
    nb_getval(rd_play, play(M, CT, _, _)),
    ( integer(Self), Self >= 0 -> S = Self ; S = none ),
    catch(( term_to_atom(Tool, ToolText),
            script_limit(timer, Lim), b_setval(rd_self, S), run_body(M, paint(Tool, X, Y), Es, Lim), maplist(effect_json(CT, S), Es, J0), exclude(==(none), J0, J) ),
          Err, error_json(Err, J)),
    with_output_to(string(Json), json_write(current_output, J, [width(0)])).

%!  play_spawns(+Name, +Self, -Json)
%   A character's spawn cells now (spawn(Name, X, Y) whose clauses read the
%   game), in the order found, each once: [[X, Y], ...].
play_spawns(NameText, Self, Json) :-
    nb_getval(rd_play, play(M, _, _, _)),
    ( integer(Self), Self >= 0 -> S = Self ; S = none ),
    catch(( term_to_atom(N, NameText), b_setval(rd_self, S),
            setup_call_cleanup(asserta(rd_load:board_hook(rd_play), Ref),
                               ( script_limit(timer, Lim),
                                 call_with_inference_limit(findall([X, Y], ( M:spawn(N, X, Y), integer(X), integer(Y) ), L0), Lim, R),
                                 ( R == inference_limit_exceeded -> throw(rd(script_ran_too_long, spawn(N))) ; true ) ),
                               erase(Ref)),
            foldl([P, A0, A]>>( memberchk(P, A0) -> A = A0 ; append(A0, [P], A) ), L0, [], J) ),
          Err, error_json(Err, J)),
    with_output_to(string(Json), json_write(current_output, J, [width(0)])).

% a state code from JavaScript: a decimal string (codes may pass 2^53)
code_of(T, C) :- ( number(T) -> C = T ; atom(T) -> atom_number(T, C) ; number_string(C, T) ).

run_body(M, Body, Es, Limit) :-
    retractall(rd_load:trigger_effect(_)),
    setup_call_cleanup(
        asserta(rd_load:board_hook(rd_play), Ref),
        ( call_with_inference_limit(once(M:Body), Limit, R),
          ( R == inference_limit_exceeded -> throw(rd(script_ran_too_long, Limit)) ; true )
        -> findall(E, rd_load:trigger_effect(E), Es) ; Es = [] ),
        ( erase(Ref), retractall(rd_load:trigger_effect(_)) )).

% a script's effects; those that name a terminal must name its own
effect_json(_, S, gain(T, Me, N), ["gain", T, MS, N]) :- !,
    own(S, T, gain(T, Me, N)),
    ( atom(Me), number(N) -> atom_string(Me, MS) ; rd_error(gain_needs_a_meter_and_a_number, gain(T, Me, N)) ).
effect_json(_, _, all_gain(Me, N), ["all_gain", MS, N]) :- !,
    ( atom(Me), number(N) -> atom_string(Me, MS) ; rd_error(gain_needs_a_meter_and_a_number, all_gain(Me, N)) ).
effect_json(CT, _, write(X, Y, S), ["write", X, Y, CS]) :- !,
    ( integer(X), integer(Y) -> true ; rd_error(write_needs_a_site, write(X, Y, S)) ),
    ( ground(S), catch(encode(CT, S, C), _, fail) -> number_string(C, CS) ; rd_error(write_state_not_a_cell, S) ).
effect_json(CT, _, spray(P, X1, Y1, X2, Y2, Sec), ["spray", CS, X1, Y1, X2, Y2, Sec]) :- !,
    ( maplist(integer, [X1, Y1, X2, Y2]), number(Sec), Sec >= 0 -> true
    ; rd_error(spray_needs_a_line_and_a_time, spray(P, X1, Y1, X2, Y2, Sec)) ),
    ( ground(P), catch(encode(CT, P, C), _, fail) -> number_string(C, CS) ; rd_error(write_state_not_a_cell, P) ).
effect_json(_, S, place(T, X, Y), ["place", T, X, Y]) :- !,
    own(S, T, place(T, X, Y)),
    ( integer(X), integer(Y) -> true ; rd_error(place_needs_a_site, place(T, X, Y)) ).
effect_json(_, S, remove_cursor(T), ["remove_cursor", T]) :- !, own(S, T, remove_cursor(T)).
effect_json(CT, S, respawn(T, X, Y, St), ["respawn", T, X, Y, CS]) :- !,
    own(S, T, respawn(T, X, Y, St)),
    ( integer(X), integer(Y) -> true ; rd_error(place_needs_a_site, respawn(T, X, Y, St)) ),
    ( ground(St), catch(encode(CT, St, C), _, fail) -> number_string(C, CS) ; rd_error(write_state_not_a_cell, St) ).
effect_json(_, S, E, [KS, T, KeyS]) :-
    E =.. [K, T, Key], memberchk(K, [press, release]), !,
    own(S, T, E), ( atom(Key) -> atom_string(Key, KeyS) ; rd_error(press_needs_a_key, E) ), atom_string(K, KS).
% store(Key, Value): in the script's memory (its terminal's, or the world's),
% Value kept as a JSON term (term_json/2), so memory serializes
effect_json(_, _, store(K, V), ["store", KS, VJ]) :- !,
    ( atom(K), ground(V), term_json(V, VJ) -> atom_string(K, KS)
    ; rd_error(store_needs_a_key_and_a_ground_value, store(K, V)) ).
effect_json(_, S, restart, ["restart"]) :- !,
    ( S == none -> true ; rd_error(restart_in_a_terminal_script, 'restart rebuilds the world: a world script (begin/0, happen(_, world(_), _)) does it') ).
effect_json(_, _, E, [KS, TS]) :-
    E =.. [K, T], memberchk(K, [say, pause, finish]), !,
    atom_string(K, KS), format(string(TS), '~w', [T]).
own(S, T, E) :- ( integer(S), T == S -> true ; rd_error(not_its_own_terminal, E-'a script acts only for its terminal (self/1)') ).

% Terms in the game's memory, as JSON (runtime/rd_vm.mjs reads and writes the
% same): {n: Integer}, {f: Float}, {a: Atom} ([] is {a: "[]"}), {c: Name,
% x: [Args]}
term_json(T, _{ n: T }) :- integer(T), !.
term_json(T, _{ f: T }) :- float(T), !.
term_json([], _{ a: "[]" }) :- !.
term_json(T, _{ a: S }) :- atom(T), !, atom_string(T, S).
term_json(T, _{ c: S, x: Js }) :- compound(T), compound_name_arguments(T, F, As), atom_string(F, S), maplist(term_json, As, Js).
json_term(D, T) :- get_dict(n, D, T), !.
json_term(D, T) :- get_dict(f, D, F), !, T is float(F).
json_term(D, T) :- get_dict(a, D, S), !, ( S == "[]" -> T = [] ; atom_string(T, S) ).
json_term(D, T) :- get_dict(c, D, S), get_dict(x, D, Js), atom_string(F, S), maplist(json_term, Js, As), compound_name_arguments(T, F, As).
error_json(rd(K, D), _{ error: S }) :- !, format(string(S), "~w: ~W", [K, D, [quoted(true), max_depth(12)]]).
error_json(E, _{ error: S }) :- message_to_codes(E, S).
message_to_codes(E, S) :-
    catch(( '$messages':translate_message(E, L, []),
            with_output_to(string(S), print_message_lines(current_output, '', L)) ),
          _, format(string(S), "~q", [E])).

% The board, cursors and meters, from the game (on the WebAssembly build only).
:- if(exists_source(library(wasm))).
:- use_module(library(wasm)).
board_read(X, Y, S) :-
    nb_getval(rd_play, play(_, CT, _, _)),
    (   integer(X), integer(Y)
    ->  call(':='(Str, rdCell(X, Y))), code_of(Str, C), decode(CT, C, S)
    ;   ground(S)
    ->  catch(encode(CT, S, C), _, fail), number_string(C, CS),
        call(':='(L, rdSites(CS))), member([X, Y], L)
    ;   call(':='(L, rdCells(0))), member([X, Y, Str], L), code_of(Str, C), decode(CT, C, S) ).

board_self(T) :- b_getval(rd_self, S), integer(S), T = S.
board_locate(T, X, Y) :- own_read(T), call(':='(L, rdLocate(T))), L = [X, Y].
board_removed(T) :- own_read(T), call(':='(R, rdRemoved(T))), R == true.
board_cursor_at(X, Y, T) :- integer(X), integer(Y), call(':='(T0, rdCursorAt(X, Y))), T0 >= 0, T = T0.
board_measure(T, Me, V) :-
    own_read(T), atom_string(Me, MS), call(':='(J, rdMeasure(T, MS))), J \== none, J \== "none", json_number(J, V0), V = V0.
% a terminal's script reads only its terminal; a world script (no self) reads
% any (a curriculum over every terminal)
own_read(T) :- b_getval(rd_self, S),
    (   S == none -> integer(T)
    ;   integer(S), T == S -> true
    ;   rd_error(not_its_own_terminal, T-'a script reads only its terminal (self/1)') ).
% count_type(Pattern, N): the cells whose states match Pattern, counted by
% the game, which matches each state it meets against the pattern (sent as
% a term), so no list of the matching states is made
board_count(P, N) :-
    term_variables(P, Vs),
    (   rd_pattern:term_vm(Vs, P, J)
    ->  atom_json_dict(TA, J, [width(0)]), atom_string(TA, Text), call(':='(N0, rdCountPattern(Text)))
    ;   pattern_codes(P, Cs), call(':='(N0, rdCount(Cs))) ),
    N = N0.
% recall(Key, Value): the script's memory (its terminal's, or the world's);
% fails for a key never stored
board_recall(K, V) :-
    atom(K), atom_string(K, KS), call(':='(Str0, rdRecall(KS))),
    text_to_string(Str0, Str), Str \== "",                % (the bridge gives an atom or a string)
    atom_json_dict(Str, D, [value_string_as(string)]), json_term(D, V0), V = V0.
% random_between/3 while the game plays: the game's script generator
board_random(L, H, X) :-
    integer(L), integer(H), H >= L, number_string(L, LS), number_string(H, HS),
    call(':='(J, rdRandom(LS, HS))), json_number(J, X0), X = X0.
% a number from the game as a JSON term ({n: Int} or {f: Float}): the bridge
% carries numbers beyond 32 bits only as text
json_number(J, N) :- text_to_string(J, S), atom_json_dict(S, D, []), json_term(D, N), number(N).
board_terminal(T) :- call(':='(L, rdTerminals(0))), member(T, L).
% route(X0, Y0, X1, Y1, Free, Dirs) and route(X0, Y0, X1, Y1, Free, Steps,
% Dirs) (Steps: all, or the directions it may step in): defined in
% lib/rd_route.pl; the game runs it natively (rdRoute). With checking on
% (rdCheckNative), the reference runs too and the two must agree.
board_route(X0, Y0, X1, Y1, Free, Steps, Dirs) :-
    maplist(integer, [X0, Y0, X1, Y1]),
    ( Steps == all -> SJ = "all" ; is_list(Steps), maplist(integer, Steps) -> SJ = Steps ; rd_error(bad_route_steps, Steps) ),
    ( is_list(Free) -> maplist(pattern_codes, Free, Css), append(Css, Cs0), sort(Cs0, Cs) ; pattern_codes(Free, Cs) ),
    call(':='(R, rdRoute(X0, Y0, X1, Y1, Cs, SJ))),
    ( ( R == none ; R == "none" ) -> Found = false, Ds0 = [] ; Found = true, Ds0 = R ),
    (   call(':='(Chk, rdCheckNative(0))), Chk == true
    ->  nb_getval(rd_play, play(M, _, _, _)), call(':='(WH, rdSize(0))), WH = [W, H],
        findall(D-O, ( M:offset(D, d(DX, DY)), ( Steps == all -> O = d(DX, DY) ; memberchk(D, Steps) -> O = d(DX, DY) ; O = none ) ), DOs0),
        msort(DOs0, DOs), pairs_values(DOs, Offs),
        route_reference(W, H, Offs, free_at(Cs), X0-Y0, X1-Y1, RDs, RFound),
        (   RFound == Found, ( Found == false -> true ; RDs == Ds0 ) -> true
        ;   rd_error(route_native_disagrees, route(X0, Y0, X1, Y1, Free, Steps)-native(Found, Ds0)-reference(RFound, RDs)) )
    ;   true ),
    Found == true, Dirs = Ds0.
free_at(Cs, X, Y) :- call(':='(S0, rdCell(X, Y))), text_to_string(S0, S), memberchk(S, Cs).
:- dynamic pattern_codes_cache/2.
pattern_codes(P, Cs) :-
    copy_term(P, K), numbervars(K, 0, _),
    (   pattern_codes_cache(K, Cs) -> true
    ;   nb_getval(rd_play, play(M, CT, _, _)),
        % (the pattern bound first: cell/1 enumerates only the states that match)
        findall(CS, ( copy_term(P, S), M:cell(S), encode(CT, S, C), number_string(C, CS) ), Cs0),
        sort(Cs0, Cs), assertz(pattern_codes_cache(K, Cs)) ).
:- else.
board_read(_, _, _) :- rd_error(game_read_outside_a_trigger, read/3).
board_self(_) :- rd_error(game_read_outside_a_trigger, self/1).
board_locate(_, _, _) :- rd_error(game_read_outside_a_trigger, locate/3).
board_removed(_) :- rd_error(game_read_outside_a_trigger, removed/1).
board_cursor_at(_, _, _) :- rd_error(game_read_outside_a_trigger, cursor_at/3).
board_measure(_, _, _) :- rd_error(game_read_outside_a_trigger, measure/3).
board_count(_, _) :- rd_error(game_read_outside_a_trigger, count_type/2).
board_recall(_, _) :- rd_error(game_read_outside_a_trigger, recall/2).
board_random(L, H, X) :- random_between(L, H, X).
board_terminal(_) :- rd_error(game_read_outside_a_trigger, terminal/1).
board_route(_, _, _, _, _, _, _) :- rd_error(game_read_outside_a_trigger, route/6).
:- endif.
