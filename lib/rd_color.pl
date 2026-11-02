:- module(rd_color, [ compile_colors/3,   % +Model, +CT, -Json
                      compile_init/3      % +Model, +CT, -Json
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
