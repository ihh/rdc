/** <module> scrn_import: surface CRN manifests to rdc models.

    swipl tools/scrn_import.pl -- MANIFEST OUT

Reads a manifest of the surface CRN simulator (Clamons, Qian and Winfree
2020; github.com/sclamons/surface_crns) and writes OUT.pl, an rdc model, and
OUT.grid.json, its initial state. The manifest format: lines
"!START_TRANSITION_RULES" .. "!END_TRANSITION_RULES" hold rules
"(RATE) A -> B" or "(RATE) A + B -> C + D" (the rate in (..) or {..}
anywhere in the line, possibly a fraction "1/3"); "!START_INIT_STATE" ..
"!END_INIT_STATE" holds the grid, one row per line, cells separated by
whitespace (or by commas when a row has no whitespace); "!START_COLORMAP" ..
"!END_COLORMAP" holds "NAME: (R, G, B)" or "{CLASS} N1, N2: (R, G, B)";
"!INCLUDE FILE" splices a file in; "#" starts a comment, and lines starting
with "%" are comments; any other line is a setting "KEY = VALUE", of which
geometry (square | hex) and wrap (True | False, default False) matter here.

Semantics. In the simulator a unimolecular rule (r) A -> B fires at rate r
per site holding A, and a bimolecular rule (r) A + B -> C + D at rate r per
unordered adjacent pair holding A and B, the A site becoming C and the B
site D. A rule with A = B fires in either orientation, each at rate r.
rdc rates are per oriented bond, so a bimolecular rule is written once, on
bonds from A to B (which gives both of the above), and a unimolecular rule
as rate r/k on each of the site's k bonds. The square grid is the
4-neighbour world vn. The hex grid (rows offset by half a cell, odd rows
towards larger x) is rdc's axial hex world: offset cell (x, y) is axial
(x - floor(y/2) mod W, y), and with wrap the sheared torus is the
simulator's torus (H must be even, as the simulator requires). Without
wrap, the grid is padded with one column on the right and one or two rows
at the bottom of an inert state edge, which no rule reads; on the torus
this separates the grid's opposite sides exactly. Totalistic rules are not
supported.
*/
:- use_module(library(main)).
:- use_module(library(readutil)).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(http/json)).

:- initialization(main, main).

main(Argv) :-
    argv_options(Argv, Pos, _),
    (   Pos = [In, Out] -> true
    ;   format(user_error, "usage: swipl tools/scrn_import.pl -- MANIFEST OUT~n", []), halt(2) ),
    catch(import(In, Out), scrn(Msg, Args),
          ( format(user_error, "scrn_import: ", []), format(user_error, Msg, Args), nl(user_error), halt(1) )).

import(File, Out) :-
    manifest(File, M),
    M = m(Rules, Grid0, Colors, Settings),
    ( Grid0 == [] -> throw(scrn("~w: no initial state", [File])) ; true ),
    setting(Settings, geometry, square, Geo),
    setting(Settings, wrap, 'False', WrapS),
    ( memberchk(WrapS, ['True', true, 'TRUE', '1']) -> Wrap = true ; Wrap = false ),
    ( memberchk(Geo, [square, hex]) -> true ; throw(scrn("unsupported geometry ~w", [Geo])) ),
    Grid0 = [Row0|_], length(Row0, W),
    forall(member(R, Grid0), ( length(R, W) -> true ; throw(scrn("rows of the initial state differ in length", [])) )),
    length(Grid0, H),
    ( Geo == hex, Wrap == true, H mod 2 =:= 1 -> throw(scrn("a wrapping hex grid needs an even number of rows", [])) ; true ),
    pad(Wrap, Geo, W, H, Grid0, Wp, Hp, Grid),
    kernel_order(Geo, Wp, Hp, Grid, Cells),
    findall(S, ( member(r(_, Ins, Outs, _), Rules), ( member(S, Ins) ; member(S, Outs) ) ), S1),
    findall(S, ( member(Row, Grid0), member(S, Row) ), S2),
    append(S1, S2, S3), list_to_set(S3, Species0),
    ( Wrap == false -> append(Species0, [edge], Species) ; Species = Species0 ),
    ( Wrap == false, memberchk(edge, Species0) -> throw(scrn("the species name edge is reserved for padding", [])) ; true ),
    ( Geo == hex -> World = hex ; World = vn ),
    file_base_name(File, Base),
    atom_concat(Out, '.pl', PlFile), atom_concat(Out, '.grid.json', GridFile),
    file_base_name(GridFile, GridBase),
    setup_call_cleanup(open(PlFile, write, S),
        write_model(S, Base, GridBase, World, Geo, Wrap, W, H, Species, Rules, Colors, Cells),
        close(S)),
    maplist([A, Str]>>atom_string(A, Str), Cells, CellsJ),
    maplist([A, Str]>>atom_string(A, Str), Species, SpeciesJ),
    findall(K-V, member(K=V, Settings), KVs), dict_pairs(SetJ, settings, KVs),
    setup_call_cleanup(open(GridFile, write, G),
        json_write_dict(G, _{ source: Base, world: World, geometry: Geo, wrap: Wrap,
                              width: Wp, height: Hp, original_width: W, original_height: H,
                              states: SpeciesJ, grid: CellsJ, settings: SetJ }, [width(0)]),
        close(G)),
    length(Rules, NR), length(Species, NS),
    format("~w: ~w rules, ~w species, ~wx~w ~w grid (~wx~w after padding) -> ~w, ~w~n",
           [Base, NR, NS, W, H, Geo, Wp, Hp, PlFile, GridFile]).

setting(Settings, K, Def, V) :- ( memberchk(K=V0, Settings) -> V = V0 ; V = Def ).

%% Reading: includes spliced, comments removed, then sections.
manifest(File, m(Rules, Grid, Colors, Settings)) :-
    file_directory_name(File, Dir),
    lines(File, Dir, Lines),
    sections(Lines, Rules, Grid, Colors, Settings).

lines(File, Top, Lines) :-
    read_file_to_string(File, Str, []),
    split_string(Str, "\n", "\r", Ls0),
    file_directory_name(File, Here),
    maplist(splice(Here, Top), Ls0, Parts), append(Parts, Lines).

splice(Here, Top, L, Part) :-
    (   sub_string(L, 0, _, After, "!INCLUDE")
    ->  sub_string(L, _, After, 0, Name0), normalize_space(atom(Name), Name0),
        include_file(Name, Here, Top, F), lines(F, Top, Part)
    ;   strip_comment(L, L1), Part = [L1] ).

include_file(Name, Here, Top, F) :-
    (   exists_file(Name) -> F = Name
    ;   directory_file_path(Here, Name, F1), exists_file(F1) -> F = F1
    ;   directory_file_path(Top, Name, F2), exists_file(F2) -> F = F2
    ;   throw(scrn("cannot find included file ~w", [Name])) ).

strip_comment(L, L1) :- ( sub_string(L, B, _, _, "#") -> sub_string(L, 0, B, _, L1) ; L1 = L ).

skip_line(L) :- ( normalize_space(string(""), L) ; sub_string(L, 0, _, _, "%") ), !.

sections([], [], [], [], []).
sections([L|Ls], Rs, G, C, S) :-
    (   skip_line(L) -> sections(Ls, Rs, G, C, S)
    ;   starts(L, "!START_TRANSITION_RULES") -> block(Ls, "!END_TRANSITION_RULES", B, Rest),
        maplist(rule, B, Rs1), append(Rs1, Rs2, Rs), sections(Rest, Rs2, G, C, S)
    ;   starts(L, "!START_INIT_STATE") -> block(Ls, "!END_INIT_STATE", B, Rest),
        maplist(grid_row, B, G1), append(G1, G2, G), sections(Rest, Rs, G2, C, S)
    ;   starts(L, "!START_COLORMAP") -> block(Ls, "!END_COLORMAP", B, Rest),
        maplist(color_line, B, C1), append(C1, C2, C), sections(Rest, Rs, G, C2, S)
    ;   starts(L, "!START_TOTALISTIC_RULE") -> throw(scrn("totalistic rules are not supported", []))
    ;   starts(L, "!") -> throw(scrn("unrecognized section ~w", [L]))
    ;   option_line(L, KV), S = [KV|S1], sections(Ls, Rs, G, C, S1) ).

starts(L, P) :- sub_string(L, 0, _, _, P).

% the lines of a section that are not comments or blank, up to its end mark
block([], _, [], []).
block([L|Ls], End, B, Rest) :-
    (   starts(L, End) -> B = [], Rest = Ls
    ;   skip_line(L) -> block(Ls, End, B, Rest)
    ;   B = [L|B1], block(Ls, End, B1, Rest) ).

option_line(L, K=V) :-
    (   split_string(L, "=", " \t", [K0, V0]) -> atom_string(K, K0), atom_string(V, V0)
    ;   throw(scrn("improperly formatted option ~w", [L])) ).

%% Rules: r(Rate, Inputs, Outputs, Text)
rule(L, r(Rate, Ins, Outs, Text)) :-
    normalize_space(string(Text), L),
    (   sub_string(L, B, _, _, "(") -> Close = ")" ; sub_string(L, B, _, _, "{") -> Close = "}"
    ;   throw(scrn("no rate in rule ~w", [Text])) ),
    B1 is B + 1,
    (   sub_string(L, E, _, _, Close), E > B -> true ; throw(scrn("unclosed rate in rule ~w", [Text])) ),
    Len is E - B1, sub_string(L, B1, Len, _, RS),
    rate_value(RS, Text, Rate),
    sub_string(L, 0, B, _, Pre), E1 is E + 1, sub_string(L, E1, _, 0, Post),
    string_concat(Pre, Post, L1),
    (   sub_string(L1, A, 2, _, "->") -> true ; throw(scrn("no -> in rule ~w", [Text])) ),
    sub_string(L1, 0, A, _, InS), A2 is A + 2, sub_string(L1, A2, _, 0, OutS),
    species_list(InS, Text, Ins), species_list(OutS, Text, Outs),
    length(Ins, NI), length(Outs, NO),
    (   NI == NO, ( NI == 1 ; NI == 2 ) -> true
    ;   throw(scrn("rule ~w: only A -> B and A + B -> C + D are surface CRN rules", [Text])) ).

rate_value(RS, Text, Rate) :-
    split_string(RS, "/", " \t", Parts),
    (   catch(maplist([P, N]>>py_number(P, N), Parts, Ns), _, fail)
    ->  ( Ns = [Rate0] -> true ; Ns = [Num, Den], Den =\= 0 -> Rate0 is Num / Den
        ; throw(scrn("bad rate ~w in rule ~w", [RS, Text])) ),
        Rate is float(Rate0),
        ( Rate >= 0 -> true ; throw(scrn("negative rate in rule ~w", [Text])) )
    ;   throw(scrn("bad rate ~w in rule ~w", [RS, Text])) ).

% numbers as Python's float() reads them: ".5" and "5." too
py_number(P, N) :-
    ( sub_string(P, 0, 1, _, ".") -> string_concat("0", P, P1) ; P1 = P ),
    ( sub_string(P1, _, 1, 0, ".") -> string_concat(P1, "0", P2) ; P2 = P1 ),
    number_string(N, P2).

species_list(S, Text, Atoms) :-
    split_string(S, "+", " \t", Parts),
    maplist({Text}/[P, A]>>( species_name(P) -> atom_string(A, P)
                           ; throw(scrn("bad species name '~w' in rule ~w", [P, Text])) ), Parts, Atoms).

species_name(S) :- string_length(S, N), N > 0,
    forall(sub_atom(S, _, 1, _, C), ( char_type(C, alnum) ; C == ',' ; C == '_' )).

grid_row(L, Row) :-
    split_string(L, " \t", " \t", Parts0), exclude(==(""), Parts0, Parts),
    (   Parts = [One] -> split_string(One, ",", " \t", Cells0), exclude(==(""), Cells0, Cells)
    ;   Cells = Parts ),
    maplist([C, A]>>atom_string(A, C), Cells, Row).

% color(Names, R, G, B)
color_line(L, color(Names, R, G, B)) :-
    (   sub_string(L, Ob, _, _, "{"), sub_string(L, Cb, _, _, "}"), Cb > Ob
    ->  sub_string(L, 0, Ob, _, P1), Cb1 is Cb + 1, sub_string(L, Cb1, _, 0, P2), string_concat(P1, P2, L1)
    ;   L1 = L ),
    (   split_string(L1, ":", " \t", [NamesS, ColS])
    ->  split_string(NamesS, ",", " \t", NPs), exclude(==(""), NPs, NPs1),
        maplist([P, A]>>atom_string(A, P), NPs1, Names),
        split_string(ColS, "(),", " \t", CPs), exclude(==(""), CPs, CPs1),
        (   maplist([P, N]>>number_string(N, P), CPs1, [R, G, B]) -> true
        ;   throw(scrn("bad colour in ~w", [L])) )
    ;   throw(scrn("bad colormap line ~w", [L])) ).

%% Geometry: padding and the kernel's cell order.
% the kernel needs at least 3 cells per side
pad(true, _, W, H, G, W, H, G) :-
    ( W >= 3, H >= 3 -> true ; throw(scrn("a wrapping grid needs at least 3 cells per side", [])) ).
pad(false, Geo, W, H, G0, Wp, Hp, G) :-
    Wp is max(W + 1, 3), Hp0 is max(H + 1, 3),
    ( Geo == hex, Hp0 mod 2 =:= 1 -> Hp is Hp0 + 1 ; Hp = Hp0 ),
    NC is Wp - W, length(PadC, NC), maplist(=(edge), PadC),
    maplist({PadC}/[R0, R]>>append(R0, PadC, R), G0, G1),
    NPad is Hp - H, length(PadRow, Wp), maplist(=(edge), PadRow),
    length(PadRows, NPad), maplist(=(PadRow), PadRows),
    append(G1, PadRows, G).

% square: index y W + x; hex: offset (x, y) is axial (x - floor(y/2) mod W, y)
kernel_order(square, _, _, Grid, Cells) :- append(Grid, Cells).
kernel_order(hex, W, H, Grid, Cells) :-
    H1 is H - 1, W1 is W - 1,
    findall(S, ( between(0, H1, Y), between(0, W1, Q),
                 X is (Q + Y // 2) mod W, nth0(Y, Grid, Row), nth0(X, Row, S) ), Cells).

%% Output
write_model(S, Base, GridBase, World, Geo, Wrap, W, H, Species, Rules, Colors, Cells) :-
    format(S, "% Surface CRN imported from ~w by tools/scrn_import.pl.~n", [Base]),
    format(S, "% ~w grid, ~wx~w, wrap ~w; the initial state is in ~w.~n", [Geo, W, H, Wrap, GridBase]),
    format(S, "% A rule (r) A + B -> C + D fires at rate r on each unordered adjacent~n", []),
    format(S, "% pair holding A and B: written once, on bonds from A to B (rates here~n", []),
    format(S, "% are per oriented bond). A rule (r) A -> B fires at rate r per site:~n", []),
    format(S, "% r / k on each of its k bonds.~n", []),
    ( Wrap == false -> format(S, "% The grid is padded with the inert state edge (no wrap).~n", []) ; true ),
    format(S, "world(~w).~n~n", [World]),
    forall(member(Sp, Species), format(S, "cell(~q).~n", [Sp])),
    nl(S),
    forall(member(r(R, Ins, Outs, Text), Rules),
           (   R =:= 0 -> format(S, "% rate 0, omitted: ~w~n", [Text])
           ;   Ins = [A], Outs = [B]
           ->  format(S, "~q + X => ~q + X @ R :- num_dirs(K), R is ~w / K.   % ~w~n", [A, B, R, Text])
           ;   Ins = [A, B], Outs = [C, D],
               format(S, "~q + ~q => ~q + ~q @ ~w.   % ~w~n", [A, B, C, D, R, Text]) )),
    nl(S),
    forall(member(Sp, Species), ( species_color(Sp, Colors, R, G, B), format(S, "color(~q, rgb(~w, ~w, ~w)).~n", [Sp, R, G, B]) )),
    nl(S),
    forall(member(Sp, Species), ( aggregate_all(count, member(Sp, Cells), N), N > 0 -> format(S, "init(~q, ~w).~n", [Sp, N]) ; true )).

species_color(edge, _, 24, 24, 24) :- !.
species_color(Sp, Colors, R, G, B) :- member(color(Ns, R, G, B), Colors), memberchk(Sp, Ns), !.
species_color(Sp, _, R, G, B) :-
    term_hash(Sp, Hsh), R is 60 + Hsh mod 180, G is 60 + (Hsh // 180) mod 180, B is 60 + (Hsh // 32400) mod 180.
