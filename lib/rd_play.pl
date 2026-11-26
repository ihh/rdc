:- module(rd_play, [ play_load/2,     % +File, -Counts (begin, happen and key)
                     play_seed/1,     % +Seed
                     play_run/3,      % +begin|happen|key, +Index, -Json
                     play_react/6,    % +Text, +X1, +Y1, +X2, +Y2, -Json
                     play_paint/4     % +Tool, +X, +Y, -Json
                   ]).

/** <module> Running a game's triggers while it is played.

The game layer (runtime/rd_game.mjs) runs begin/0 when a game starts and
each happen/3 clause when its clock rings. Both are ordinary Prolog in the
model's module, run here, on the WebAssembly build of SWI-Prolog, in step
with the game's ticks. A run looks for the first proof of the clause's body.
Its effects (write/3, place/3, gain/2, say/1, pause/1, finish/1) are
performed as Prolog output is: in the order they are called, and kept on
backtracking, so effects inside forall/2 count. If the body succeeds they
come back as JSON for the game to apply, all of them or none (a stock meter
may not go below its minimum); if it fails, none.

While a trigger runs, read/3, locate/3 and measure/2 reach the board, the
cursors and the meters through functions the game sets on globalThis
(rdCell, rdSites, rdCells, rdLocate, rdMeasure). Outside a trigger (when a
reaction is tabulated, at compile time) they raise
game_read_outside_a_trigger.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_seed).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(http/json)).

%!  play_load(+File, -Counts)
%   Load the model for play. Counts: _{begin: Nb, happen: Nh}.
play_load(File, _{ begin: NB, happen: NH, key: NK }) :-
    load_model(File, [], Model),
    infer_cell_type(Model, CT),
    model_module(Model, M),
    model_hclauses(Model, hclauses(HCs, _)),
    findall(B, member(hc(begin, B, _), HCs), Begins),
    findall(B, member(hc(happen(_, _, _), B, _), HCs), Happens),
    rd_game:key_goals(Model, HCs, Keys0),
    findall(G, member(key(_, _, G), Keys0), Keys),
    length(Begins, NB), length(Happens, NH), length(Keys, NK),
    nb_setval(rd_play, play(M, CT, Begins, Happens-Keys)),
    retractall(pattern_codes_cache(_, _)).

play_seed(Seed) :- seed_random(Seed).

%!  play_run(+Kind, +Index, -Json)
%   Run begin clause (or happen clause) Index once. Json: a list of effects,
%   or an object {"error": Text}.
play_run(Kind, I, Json) :-
    nb_getval(rd_play, play(M, CT, Bs, Hs-Ks)),
    (   atom_string(begin, Kind) -> nth0(I, Bs, Body0)
    ;   atom_string(key, Kind) -> nth0(I, Ks, Body0)
    ;   nth0(I, Hs, Body0) ),
    copy_term(Body0, Body),                 % (bindings of a cut query outlive it)
    catch(( run_body(M, Body, Es), maplist(effect_json(CT), Es, J0), exclude(==(none), J0, J) ),
          Err, error_json(Err, J)),
    with_output_to(string(Json), json_write(current_output, J, [width(0)])).

%!  play_react(+Text, +X1, +Y1, +X2, +Y2, -Json)
%   The rest of a reaction that has just fired on sites (X1, Y1) and (X2, Y2):
%   Text is cb(C, D, Rest) (rd_load:deferred_body/9). If Rest succeeds, C and
%   D are written at the two sites, with Rest's effects; move/1 in Rest moves
%   a cursor from one site to the other. If it fails, nothing happens.
play_react(Text, X1, Y1, X2, Y2, Json) :-
    nb_getval(rd_play, play(M, CT, _, _)),
    catch(( term_to_atom(cb(C, D, Rest), Text),
            Body = ( '$cells'(X1, Y1, X2, Y2), Rest,
                     ( ground(C) -> write(X1, Y1, C) ; true ), ( ground(D) -> write(X2, Y2, D) ; true ) ),
            run_body(M, Body, Es), maplist(effect_json(CT), Es, J0), exclude(==(none), J0, J) ),
          Err, error_json(Err, J)),
    with_output_to(string(Json), json_write(current_output, J, [width(0)])).

%!  play_paint(+Tool, +X, +Y, -Json)
%   A painting tool written in Prolog, used at (X, Y): the model's
%   paint(Tool, X, Y), Tool given as text. No proof: nothing happens.
play_paint(ToolText, X, Y, Json) :-
    nb_getval(rd_play, play(M, CT, _, _)),
    catch(( term_to_atom(Tool, ToolText),
            run_body(M, paint(Tool, X, Y), Es), maplist(effect_json(CT), Es, J0), exclude(==(none), J0, J) ),
          Err, error_json(Err, J)),
    with_output_to(string(Json), json_write(current_output, J, [width(0)])).

% a state code from JavaScript: a decimal string (codes may pass 2^53)
code_of(T, C) :- ( number(T) -> C = T ; atom(T) -> atom_number(T, C) ; number_string(C, T) ).

run_body(M, Body, Es) :-
    retractall(rd_load:trigger_effect(_)),
    setup_call_cleanup(
        asserta(rd_load:board_hook(rd_play), Ref),
        ( once(M:Body) -> findall(E, rd_load:trigger_effect(E), Es) ; Es = [] ),
        ( erase(Ref), retractall(rd_load:trigger_effect(_)) )).

effect_json(_, gain(Me, N), ["gain", MS, N]) :- !,
    ( atom(Me), number(N) -> atom_string(Me, MS) ; rd_error(gain_needs_a_meter_and_a_number, gain(Me, N)) ).
effect_json(_, move(_), none) :- !.                    % no two cells (outside keypress/3)
effect_json(_, move(Cu, p(X, Y, X2, Y2)), ["move", CS, X, Y, X2, Y2]) :- !, atom_string(Cu, CS).
effect_json(CT, write(X, Y, S), ["write", X, Y, CS]) :- !,
    ( integer(X), integer(Y) -> true ; rd_error(write_needs_a_site, write(X, Y, S)) ),
    ( ground(S), catch(encode(CT, S, C), _, fail) -> number_string(C, CS) ; rd_error(write_state_not_a_cell, S) ).
effect_json(_, place(Id, X, Y), ["place", IS, X, Y]) :- !,
    ( atom(Id), integer(X), integer(Y) -> atom_string(Id, IS) ; rd_error(place_needs_a_cursor_and_a_site, place(Id, X, Y)) ).
effect_json(_, E, [KS, TS]) :-
    E =.. [K, T], memberchk(K, [say, pause, finish]), !,
    atom_string(K, KS), format(string(TS), '~w', [T]).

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

board_locate(Id, X, Y) :-
    atom_string(Id, IS), call(':='(L, rdLocate(IS))), L = [X, Y].
board_measure(Me, V) :-
    atom_string(Me, MS), call(':='(V0, rdMeasure(MS))), number(V0), V = V0.
% count_type(Pattern, N): the states matching Pattern (found once per pattern),
% counted on the board by the game
board_count(P, N) :-
    pattern_codes(P, Cs), call(':='(N0, rdCount(Cs))), N = N0.
board_playing(C) :-
    call(':='(S, rdPlaying(0))), atom_string(A, S), A \== '', C = A.
board_stage(S) :- call(':='(S0, rdStage(0))), number(S0), S = S0.
:- dynamic pattern_codes_cache/2.
pattern_codes(P, Cs) :-
    copy_term(P, K), numbervars(K, 0, _),
    (   pattern_codes_cache(K, Cs) -> true
    ;   nb_getval(rd_play, play(M, CT, _, _)),
        findall(CS, ( M:cell(S), \+ S \= P, encode(CT, S, C), number_string(C, CS) ), Cs0),
        sort(Cs0, Cs), assertz(pattern_codes_cache(K, Cs)) ).
:- else.
board_read(_, _, _) :- rd_error(game_read_outside_a_trigger, read/3).
board_locate(_, _, _) :- rd_error(game_read_outside_a_trigger, locate/3).
board_measure(_, _) :- rd_error(game_read_outside_a_trigger, measure/2).
board_count(_, _) :- rd_error(game_read_outside_a_trigger, count_type/2).
board_playing(_) :- rd_error(game_read_outside_a_trigger, playing/1).
board_stage(_) :- rd_error(game_read_outside_a_trigger, stage/1).
:- endif.
