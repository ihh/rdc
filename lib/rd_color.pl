:- module(rd_color, [ compile_colors/3,   % +Model, +CT, -Json
                      compile_init/3,     % +Model, +CT, -Json
                      compile_icons/3     % +Model, +CT, -Json (null if none)
                    ]).

/** <module> Display metadata: cell colours and initial-state weights.

color(Cell, Color) :- Body.   Color is '#rrggbb' or rgb(R,G,B) (0..255).
Clauses are tried in order and the first that succeeds gives the colour, as in
Prolog. Each clause is compiled like a one-cell reaction: matched against the
cell type (one case per alternative its pattern selects), and tabulated over
only the fields its body or colour reads. The viewer evaluates a code by
running the cases in order: mask test, key, row lookup.

init(Cell, Weight).   Weights for random initial states (finite, ground answers).
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_analyze).
:- use_module(rd_tools).
:- use_module(rd_keyed).
:- use_module(library(lists)).
:- use_module(library(apply)).

compile_colors(Model, CT, Cases) :-
    model_hclauses(Model, hclauses(HCs, _)),
    findall(hc(H,B,L), (member(hc(H,B,L), HCs), functor(H, color, 2)), CCs),
    findall(J, ( nth1(I, CCs, CC), color_case(Model, CT, I, CC, J) ), Cases).

color_case(Model, CT, I, hc(H, Body, Line), _{ clause: I, line: Line, ma: MAs, va: VAs,
                                               keys: Keys, rows: Rows }) :-
    copy_term(H-Body, color(P, C)-B1),
    match(P, CT, 0, a, Tests, Recs),
    foldl([t(_,Mi,Vi), M0-V0, M1-V1]>>(M1 is M0 \/ Mi, V1 is V0 \/ Vi), Tests, 0-0, MA-VA),
    classify(Recs, B1, C, none, none, KeyRecs, _),
    maplist(key_comp, KeyRecs, KCs0), strides(KCs0, 1, KCs),
    foldl([kc(_,_,_,R,_),S0,S1]>>(S1 is S0*R), KCs, 1, Size),
    ( Size =< 1 << 16 -> true ; rd_error(color_table_over_budget, clause(I, Line, Size)) ),
    model_module(Model, M),
    run_bounded(Model,
        findall(Key-RGB, ( enum_keys(KeyRecs, KCs, 0, Key),
                           once(M:B1), rgb(C, I, Line, RGB) ), Rows0),
        color(I)),
    sort(Rows0, Rows1),
    maplist([K-V, [K,V]]>>true, Rows1, Rows),
    Rows \== [],
    format(string(MAs), '~w', [MA]), format(string(VAs), '~w', [VA]),
    maplist([kc(a,O,W,R,St), _{off:O, width:W, radix:R, stride:St}]>>true, KCs, Keys).

rgb(C, _, _, V) :- atom(C), atom_concat('#', Hex, C), atom_length(Hex, 6), !,
    atom_concat('0x', Hex, X), atom_number(X, V).
rgb(rgb(R,G,B), _, _, V) :- integer(R), integer(G), integer(B), !,
    V is (max(0,min(255,R)) << 16) \/ (max(0,min(255,G)) << 8) \/ max(0,min(255,B)).
rgb(C, I, Line, _) :- rd_error(bad_color, clause(I, Line, C)).

compile_init(Model, CT, Init) :-
    model_hclauses(Model, hclauses(HCs, _)),
    (   memberchk(hc(init(_,_),_,_), HCs)
    ->  model_module(Model, M),
        run_bounded(Model, findall(Cell-W0, M:init(Cell, W0), Ps0), init/2),
        sort(Ps0, Ps),
        findall(_{code: S, weight: W, term: T},
                ( member(Cell-W0, Ps),
                  ( ground(Cell), number(W0), W0 > 0 -> true ; rd_error(bad_init, Cell-W0) ),
                  encode(CT, Cell, Code), W is float(W0),
                  format(string(S), '~w', [Code]), format(string(T), '~w', [Cell]) ),
                Init)
    ;   Init = [] ).

%!  compile_icons(+Model, +CT, -Json)
%   icon(State, Icon, Options): every clause matching a state is drawn, in
%   clause order (and a clause's answers in the order found), so a cell can
%   carry several icons. Icon is a path in the game-icons.net collection
%   ('lorc/ghost', CC BY 3.0) or url(Address). Options: color(C) (the icon's
%   colour; otherwise black or white, whichever contrasts with color/2),
%   scale(S) (of the cell), at(DX, DY) (offset in cells), turn(Degrees)
%   (clockwise), face(Dir) (turned from facing up to face direction Dir).
%   Json: { images: [Src, ...], table: Keyed } with Keyed a table keyed by
%   class (lib/rd_keyed.pl: the fields the icon clauses read) whose values
%   are each state's draws, [Draw, ...].
compile_icons(Model, CT, Json) :-
    model_hclauses(Model, hclauses(HCs, _)),
    forall(( member(hc(H0, _, L0), HCs), functor(H0, icon, 2) ),
           rd_error(icon_needs_options, line(L0, H0)-'icon(State, Icon, Options), e.g. [color(C)]')),
    findall(H-B-L, ( member(hc(H,B,L), HCs), functor(H, icon, 3) ), ICs),
    (   ICs == [] -> Json = null
    ;   model_module(Model, M),
        findall(kc(S, I-O-B), member(icon(S, I, O)-B-_, ICs), KCs),
        keyed_table(Model, CT, KCs, icon_answers(Model, M, ICs), T0),
        findall(Src, ( member(Ds, T0.values), Ds \== null, member(I-_-L, Ds), icon_src(I, L, Src) ), Srcs0), list_to_set(Srcs0, Images),
        maplist([Ds, Js]>>( Ds == null -> Js = null ; findall(D, ( member(I-O-L, Ds), icon_draw(Images, I, O, L, D) ), Js) ), T0.values, Vs),
        Json = _{ images: Images, table: T0.put(values, Vs) } ).
% a state's icons: every clause's answers, in order (none: no value)
icon_answers(Model, M, ICs, S, Ds) :-
    findall(I-O-L, ( member(H-B-L, ICs), copy_term(H-B, icon(S1, I, O)-B1), \+ S1 \= S, S1 = S,
                     run_bounded(Model, findall(I-O, M:B1, IOs), icon/3), member(I-O, IOs) ), Ds),
    Ds \== [].

icon_draw(Images, I, O, L, D) :-
    icon_src(I, L, Src), nth0(K, Images, Src),
    ( is_list(O) -> true ; rd_error(bad_icon_options, line(L, O)) ),
    D0 = _{ image: K, color: null, scale: 1, dx: 0, dy: 0, turn: 0, face: null },
    foldl(icon_option(L), O, D0, D).
icon_option(_, color(C), D0, D) :- !, format(string(S), '~w', [C]), D = D0.put(color, S).
icon_option(_, scale(S), D0, D) :- number(S), S > 0, !, D = D0.put(scale, S).
icon_option(_, at(X, Y), D0, D) :- number(X), number(Y), !, D = D0.put(_{ dx: X, dy: Y }).
icon_option(_, turn(T), D0, D) :- number(T), !, D = D0.put(turn, T).
icon_option(_, face(F), D0, D) :- integer(F), !, D = D0.put(face, F).
icon_option(L, O, _, _) :- rd_error(bad_icon_option, line(L, O)-'color(C), scale(S), at(DX, DY), turn(Degrees), face(Dir)').

icon_src(url(U), _, S) :- !, format(string(S), '~w', [U]).
icon_src(I, _, S) :- atom(I), sub_atom(I, _, _, _, '/'), !, format(string(S), 'game-icons:~w', [I]).
icon_src(I, L, _) :- rd_error(bad_icon, line(L, I)).
