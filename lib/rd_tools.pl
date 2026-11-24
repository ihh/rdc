:- module(rd_tools, [ compile_tools/3,      % +Model, +CT, -Json (null if none)
                      pattern_cases/5      % +Model, +CT, +Pattern, +Body, -Cases
                    ]).

/** <module> Painting tools: what a player may place, where, and how much.

These predicates are display and input metadata, like color/2. They never
change the statistical law of the model: the viewer applies them between
simulation slices, as it applies any edit of the board.

palette(Cell).                     the placeable states, in clause order
                                   (default: init/2 states, then every state
                                   if the model has at most 24)
tool(Cell, Kind).                  brush and/or spray (default: both)
tool_radius(Cell, Min, Max, Def).  radius in cells (default 0, 32, 3)
tool_rate(Cell, Min, Max, Def).    spray rate, cells per second of wall-clock
                                   time (default 1, 10000, 100)
overwrites(New, Old).              New may replace Old. A particle with no
                                   matching clause may replace anything.
supply(Cell, Capacity, Refill).    at most Capacity in stock, starting full;
                                   Refill per unit of simulated time
                                   (default: unlimited)

For the single-valued predicates the first clause that matches a particle
applies, as with color/2.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_analyze).
:- use_module(library(lists)).
:- use_module(library(apply)).

tool_pred(palette, 1). tool_pred(tool, 2). tool_pred(tool_radius, 4).
tool_pred(tool_rate, 4). tool_pred(overwrites, 2). tool_pred(supply, 3).

compile_tools(Model, CT, Json) :-
    model_hclauses(Model, hclauses(HCs, _)),
    (   \+ ( member(hc(H,_,_), HCs), functor(H, F, A), ( tool_pred(F, A) ; F/A == place/3 ) )
    ->  Json = null
    ;   particles(Model, CT, HCs, Explicit, Cells0),
        % particles that only the game places (place/3): stock and overwrite
        % rules apply, but they are not offered for painting
        clauses_of(HCs, place, 3, PlCs), answers(Model, PlCs, place(_, _, _), Pls),
        model_option(Model, control(W), false),          % states carry the control bit (rd_npc)
        findall(P, ( member(place(_, _, P0), Pls), ( W == true -> P = k(0, P0) ; P = P0 ),
                     \+ memberchk(P, Cells0) ), Extra0), dedupe(Extra0, Extra),
        append(Cells0, Extra, Cells),
        maplist(particle(Model, CT, HCs), Cells, Ps0),
        maplist({Extra}/[C, J0, J]>>( memberchk(C, Extra) -> put_dict(paint, J0, false, J) ; put_dict(paint, J0, true, J) ),
                Cells, Ps0, Ps),
        Json = _{ explicit_palette: Explicit, particles: Ps } ).

% Clauses of F/A, in source order.
clauses_of(HCs, F, A, Cs) :-
    include({F,A}/[hc(H,_,_)]>>functor(H, F, A), HCs, Cs).

% All ground answers of the head, clause by clause.
answers(Model, Cs, Template, Answers) :-
    model_module(Model, M),
    % clause order between clauses; within one, the standard order of terms
    % (tabled answers come in no fixed order)
    run_bounded(Model,
        findall(As1, ( member(hc(H,B,_), Cs), copy_term(H-B, T-B1), T = Template,
                       findall(T, M:B1, As0), sort(As0, As1) ), Ass),
        tools),
    append(Ass, Answers),
    forall(member(T, Answers), ( ground(T) -> true ; rd_error(tool_clause_not_ground, T) )).

% The first clause matching Template, with a solution of its body.
first_answer(Model, Cs, Template, Answer) :-
    model_module(Model, M),
    member(hc(H,B,_), Cs), copy_term(H-B, Answer-B1), Answer = Template,
    run_bounded(Model, findall(Answer, once(M:B1), L), tools),
    L = [Answer], !.

particles(Model, CT, HCs, Explicit, Cells) :-
    clauses_of(HCs, palette, 1, PCs),
    (   PCs \== []
    ->  Explicit = true,
        answers(Model, PCs, palette(_), As),
        findall(C, member(palette(C), As), Cs0)
    ;   Explicit = false,
        compile_init_cells(Model, Init),
        ( ct_count(CT, N), N =< 24 -> all_cells(Model, All) ; All = [] ),
        findall(C, ( member(F-A, [tool-2, tool_radius-4, tool_rate-4, overwrites-2, supply-3]),
                     clauses_of(HCs, F, A, FCs), functor(T, F, A),
                     answers(Model, FCs, T, Ts), member(T1, Ts), arg(1, T1, C) ), Named),
        append([Init, All, Named], Cs0) ),
    dedupe(Cs0, Cells),
    model_module(Model, M),
    forall(member(C, Cells),
           ( once(M:cell(C)) -> true ; rd_error(tool_state_not_a_cell, C) )).

compile_init_cells(Model, Cells) :-
    model_hclauses(Model, hclauses(HCs, _)),
    clauses_of(HCs, init, 2, Cs),
    ( Cs == [] -> Cells = []
    ; answers(Model, Cs, init(_, _), As), findall(C, member(init(C, _), As), C0), sort(C0, Cells) ).

all_cells(Model, Cells) :-
    model_module(Model, M),
    run_bounded(Model, findall(C, M:cell(C), C0), tools), sort(C0, Cells).

dedupe(L, D) :- foldl([X, A0, A1]>>( memberchk(X, A0) -> A1 = A0 ; A1 = [X|A0] ), L, [], R), reverse(R, D).

particle(Model, CT, HCs, Cell, J) :-
    encode(CT, Cell, Code),
    format(string(CodeS), '~w', [Code]), format(string(Term), '~w', [Cell]),
    kinds(Model, HCs, Cell, Kinds),
    range(Model, HCs, tool_radius, Cell, radius, Radius),
    range(Model, HCs, tool_rate, Cell, rate, Rate),
    supply_of(Model, HCs, Cell, Supply),
    overwrite_cases(Model, CT, HCs, Cell, Over),
    J = _{ code: CodeS, term: Term, tools: Kinds, radius: Radius, rate: Rate,
           supply: Supply, overwrites: Over }.

kinds(Model, HCs, Cell, Kinds) :-
    clauses_of(HCs, tool, 2, Cs),
    answers(Model, Cs, tool(Cell, _), As),
    (   As == [] -> Kinds = ["brush", "spray"]
    ;   findall(K, member(tool(_, K), As), K0), sort(K0, K1),
        forall(member(K, K1), ( memberchk(K, [brush, spray]) -> true ; rd_error(bad_tool_kind, Cell-K) )),
        maplist([A, S]>>atom_string(A, S), K1, Kinds) ).

range(Model, HCs, F, Cell, What, J) :-
    clauses_of(HCs, F, 4, Cs), T =.. [F, Cell, Lo, Hi, Def],
    (   first_answer(Model, Cs, T, T)
    ->  ( valid_range(What, Lo, Hi, Def) -> true ; rd_error(bad_tool_range, T) ),
        J = _{ min: Lo, max: Hi, default: Def }
    ;   J = null ).

valid_range(radius, Lo, Hi, Def) :-
    integer(Lo), integer(Hi), integer(Def), Lo >= 0, Hi =< 64, Lo =< Def, Def =< Hi.
valid_range(rate, Lo, Hi, Def) :-
    number(Lo), number(Hi), number(Def), Lo > 0, Lo =< Def, Def =< Hi.

supply_of(Model, HCs, Cell, J) :-
    clauses_of(HCs, supply, 3, Cs), T = supply(Cell, Cap, Refill),
    (   first_answer(Model, Cs, T, T)
    ->  ( number(Cap), number(Refill), Cap >= 0, Refill >= 0 -> true ; rd_error(bad_supply, T) ),
        J = _{ capacity: Cap, refill: Refill }
    ;   J = null ).

% Which states New may replace, compiled like color/2: one-cell cases over the
% fields the clause reads, so a large state space needs no enumeration.
overwrite_cases(Model, CT, HCs, New, Cases) :-
    clauses_of(HCs, overwrites, 2, Cs),
    include({New}/[hc(overwrites(N,_),_,_)]>>( \+ N \= New ), Cs, Mine),
    (   Mine == [] -> Cases = null
    ;   findall(J, ( nth1(I, Mine, C), over_case(Model, CT, New, I, C, J) ), Cases) ).

over_case(Model, CT, New, _I, hc(H, Body, _Line), J) :-
    copy_term(H-Body, overwrites(N, P)-B1), N = New,
    pattern_case(Model, CT, P, B1, J).

%!  pattern_cases(+Model, +CT, +Pattern, +Body, -Cases)
%   States matching Pattern for which Body succeeds, as one-cell cases (mask
%   test, key over the fields Body reads, row lookup), like color/2.
pattern_cases(Model, CT, P, B, Cases) :-
    findall(J, ( copy_term(P-B, P1-B1), pattern_case(Model, CT, P1, B1, J) ), Cases).

pattern_case(Model, CT, P, B1, _{ ma: MAs, va: VAs, keys: Keys, rows: Rows }) :-
    match(P, CT, 0, a, Tests, Recs),
    foldl([t(_,Mi,Vi), M0-V0, M1-V1]>>(M1 is M0 \/ Mi, V1 is V0 \/ Vi), Tests, 0-0, MA-VA),
    classify(Recs, B1, 1, none, none, KeyRecs, _),
    maplist(key_comp, KeyRecs, KCs0), strides(KCs0, 1, KCs),
    foldl([kc(_,_,_,R,_),S0,S1]>>(S1 is S0*R), KCs, 1, Size),
    ( Size =< 1 << 16 -> true ; rd_error(pattern_table_over_budget, P-Size) ),
    model_module(Model, M),
    run_bounded(Model,
        findall(Key, ( enum_keys(KeyRecs, KCs, 0, Key), once(M:B1) ), Rows0),
        pattern),
    sort(Rows0, Rows), Rows \== [],
    format(string(MAs), '~w', [MA]), format(string(VAs), '~w', [VA]),
    maplist([kc(a,O,W,R,St), _{off:O, width:W, radix:R, stride:St}]>>true, KCs, Keys).
