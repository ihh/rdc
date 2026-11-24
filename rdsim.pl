/** <module> rdsim: a pure Prolog simulator for constant-rate rdc models.

    swipl rdsim.pl -- MODEL.pl --size=N --time=T --seed=S [--every=DT]

Samples the Markov law of spec/rdc-spec.tex, section 3, on an N x N periodic
world: the bond from site i in direction d, with states (a, b), fires outcome
(c, e) at rate k p_a(d) q(a, b; c, e).

The algorithm is uniformization (fact (iv) of the spec). Let M bound the total
rate q(a, b; .) over all pairs. Proposals arrive as a Poisson process of rate
N^2 k M. Each picks a site uniformly and a direction d from p_a, then fires
outcome (c, e) with probability q / M and otherwise does nothing. The rate of
one bond's outcome is N^2 k M * (1 / N^2) * p_a(d) * (q / M) = k p_a(d) q.

Design decisions:

  * Rules are never evaluated during a run. rd_ref:ref_channels/4, the
    executable specification, tabulates every ordered pair once at load time,
    so the simulator shares its rule semantics with the compiler's reference.
    The cost is S^2 pair evaluations, so models above max_states/1 are refused.
  * States are integers 1..S during a run, which makes the pair table a nested
    compound read by arg/3 in constant time.
  * The grid is an AVL tree (library(assoc)) from site index to state. An
    update costs O(log N) and allocates, and no destructive assignment is
    involved, so any earlier grid stays valid. Speed is not a goal here.
  * Gaps are Exp(1) / rate, drawn one at a time. A run stops at the first
    proposal past T and discards it: the exponential gap is memoryless, so the
    grid held at that moment is the state at exactly T.
*/
:- module(rdsim, [ rdsim_load/3,      % +File, +Size, -Sim
                   rdsim_seed/1,      % +Seed
                   rdsim_init/2,      % +Sim, -Grid
                   rdsim_grid/3,      % +Sim, +StateTerms, -Grid
                   rdsim_run/7,       % +Sim, +T0, +T1, +Grid0, -Grid, -Proposals, -Events
                   rdsim_counts/3,    % +Sim, +Grid, -Counts
                   rdsim_states/2,    % +Sim, -StateTerms
                   rdsim_bound/2,     % +Sim, -M
                   rdsim_channels/4   % +Sim, +A, +B, -Channels
                 ]).

:- use_module(lib/rd_load).
:- use_module(lib/rd_ref).
:- use_module(lib/rd_dir).
:- use_module(library(apply)).
:- use_module(library(assoc)).
:- use_module(library(lists)).
:- use_module(library(main)).
:- use_module(library(pairs)).

% Run main/1 only when this file is the script, so that a test can load it.
:- if(( current_prolog_flag(os_argv, Argv),
        member(Arg, Argv),
        file_base_name(Arg, 'rdsim.pl') )).
:- initialization(main, main).
:- endif.

% The pair table has S^2 rows, each computed by running every reaction clause.
max_states(256).

%% ---------------------------------------------------------------------------
%% Loading: from a model file to tables

%!  rdsim_load(+File, +Size, -Sim) is det.
%   Sim = sim(Size, Degree, M, States, Table, Dirs, Init), where
%     States  is states(S1, ..., Sn), the sorted state terms
%     Table   is pairs(Row1, ...), Row_a = row(Channels_a1, ...), and a channel
%             list holds ch(Rate, C, E) with C and E state indices
%     Dirs    is dirs(D1, ...), D_a = mute or weighted(Total, [Offset-Weight])
%     Init    is Total-[StateIndex-Weight]
rdsim_load(File, Size, sim(Size, K, M, States, Table, Dirs, Init)) :-
    ( integer(Size), Size >= 3 -> true ; rd_error(grid_too_small, Size) ),
    load_model(File, [], Model),
    reject_unsupported(Model),
    model_world(Model, world(_, K, Offsets, _)),
    ref_cells(Model, Cells),
    length(Cells, S),
    max_states(Max),
    ( S =< Max -> true ; rd_error(too_many_states, S-limit(Max)) ),
    States =.. [states|Cells],
    numbered_states(Cells, Index),
    pair_table(Model, Cells, Index, Table, M),
    direction_table(Model, Cells, Offsets, Dirs),
    init_weights(Model, Cells, Index, Init).

% This simulator covers the constant-rate Markov law only. Evaluating a
% time-dependent rate at one time would give a wrong law without any error, so
% these models are refused by name.
reject_unsupported(Model) :-
    model_hclauses(Model, hclauses(HCs, _)),
    forall(member(hc(H, _, L), HCs), reject_head(H, L)),
    model_rclauses(Model, RCs),
    forall(( member(rc(_, _, Body, L, _), RCs), calls_time(Body) ),
           rd_error(unsupported_time_dependent_rate, line(L))),
    model_world(Model, world(Name, _, _, facts(_, _, Boundary))),
    ( Boundary == periodic -> true
    ; rd_error(unsupported_sheared_world, Name-Boundary) ).

reject_head(clock(_, _), L)        :- !, rd_error(unsupported_clock, line(L, clock/2)).
reject_head(clock(_, _, _), L)     :- !, rd_error(unsupported_clock, line(L, clock/3)).
reject_head(time_basis(_, _, _), L) :- !, rd_error(unsupported_time_dependent_rate, line(L, time_basis/3)).
reject_head(_, _).

% The loader confines time/1 to reaction bodies, so only those need a search.
calls_time(V) :- var(V), !, fail.
calls_time(time(_)).
calls_time((A, B)) :- ( calls_time(A) ; calls_time(B) ).
calls_time((A ; B)) :- ( calls_time(A) ; calls_time(B) ).
calls_time((A -> B)) :- ( calls_time(A) ; calls_time(B) ).
calls_time(\+ A) :- calls_time(A).

numbered_states(Cells, Index) :-
    findall(Cell-I, nth1(I, Cells, Cell), Pairs),
    list_to_assoc(Pairs, Index).

% M is the largest row total over all ordered pairs.
pair_table(Model, Cells, Index, Table, M) :-
    maplist(pair_row(Model, Cells, Index), Cells, Rows, RowMaxes),
    Table =.. [pairs|Rows],
    max_list([0.0|RowMaxes], M).

pair_row(Model, Cells, Index, A, Row, RowMax) :-
    maplist(pair_channels(Model, Index, A), Cells, Lists, Totals),
    Row =.. [row|Lists],
    max_list([0.0|Totals], RowMax).

pair_channels(Model, Index, A, B, Channels, Total) :-
    ref_channels(Model, A, B, Refs),
    maplist(indexed_channel(Index), Refs, Channels),
    foldl([ch(R, _, _), T0, T1]>>(T1 is T0 + R), Channels, 0.0, Total).

indexed_channel(Index, (C-E)-Rate, ch(Rate, CI, EI)) :-
    get_assoc(C, Index, CI),
    get_assoc(E, Index, EI).

% Per state, the directions with positive weight, each as its lattice offset.
% A state whose weights are all zero never initiates (mute).
direction_table(Model, Cells, Offsets, Dirs) :-
    maplist(state_directions(Model, Offsets), Cells, Ds),
    Dirs =.. [dirs|Ds].

state_directions(Model, Offsets, Cell, Entry) :-
    ref_dir_weights(Model, Cell, _, Weights),
    (   member(W, Weights), \+ ( W >= 0, W < inf )
    ->  rd_error(bad_dir_weight, Cell-W)
    ;   true ),
    pairs_keys_values(Pairs, Offsets, Weights),
    include([_-W]>>(W > 0), Pairs, Positive),
    (   Positive == []
    ->  Entry = mute
    ;   sum_list(Weights, Total),
        Entry = weighted(Total, Positive) ).

% Initial weights follow rd_color:compile_init/3 (set of answers, positive
% weights). A model without init/2 starts uniform over its states, which is
% what the viewer does.
init_weights(Model, Cells, Index, Total-Pairs) :-
    model_hclauses(Model, hclauses(HCs, _)),
    (   memberchk(hc(init(_, _), _, _), HCs)
    ->  model_module(Model, Mod),
        run_bounded(Model, findall(C-W, Mod:init(C, W), Raw0), init/2),
        sort(Raw0, Raw),
        maplist(init_entry(Index), Raw, Pairs)
    ;   findall(I-1.0, nth1(I, Cells, _), Pairs) ),
    pairs_values(Pairs, Ws),
    sum_list(Ws, Total).

init_entry(Index, C-W0, I-W) :-
    (   ground(C), number(W0), W0 > 0, get_assoc(C, Index, I)
    ->  W is float(W0)
    ;   rd_error(bad_init, C-W0) ).

%% ---------------------------------------------------------------------------
%% Random numbers

%!  rdsim_seed(+Seed) is det.
%   Seed the generator from a nonnegative integer. set_random(seed(S)) cannot
%   take S directly on SWI-Prolog 9.0.4 (x86-64 macOS): every S below 2^32
%   gives one stream, S below 2^64 depends only on its high 32 bits, and the
%   first draws from consecutive larger seeds are strongly correlated. So S is
%   expanded to 256 well-mixed bits by four steps of the SplitMix64 generator.
rdsim_seed(Seed) :-
    ( integer(Seed), Seed >= 0 -> true ; rd_error(bad_seed, Seed) ),
    X0 is Seed /\ 0xFFFFFFFFFFFFFFFF,
    splitmix(X0, X1, A),
    splitmix(X1, X2, B),
    splitmix(X2, X3, C),
    splitmix(X3, _, D),
    Big is (1 << 256) + (A << 192) + (B << 128) + (C << 64) + D,
    set_random(seed(Big)).

splitmix(X0, X, Z) :-
    X is (X0 + 0x9E3779B97F4A7C15) /\ 0xFFFFFFFFFFFFFFFF,
    Z1 is ((X xor (X >> 30)) * 0xBF58476D1CE4E5B9) /\ 0xFFFFFFFFFFFFFFFF,
    Z2 is ((Z1 xor (Z1 >> 27)) * 0x94D049BB133111EB) /\ 0xFFFFFFFFFFFFFFFF,
    Z is Z2 xor (Z2 >> 31).

%% ---------------------------------------------------------------------------
%% Grids

%!  rdsim_init(+Sim, -Grid) is det.
%   Every site drawn independently from the init/2 weights.
rdsim_init(sim(N, _, _, _, _, _, Total-Pairs), Grid) :-
    Cells is N * N,
    Last is Cells - 1,
    numlist(0, Last, Sites),
    maplist(init_site(Total, Pairs), Sites, Entries),
    list_to_assoc(Entries, Grid).

init_site(Total, Pairs, Site, Site-State) :-
    U is random_float * Total,
    pick(Pairs, U, State).

%!  rdsim_grid(+Sim, +StateTerms, -Grid) is det.
%   A grid from a list of N^2 state terms, in row order.
rdsim_grid(sim(N, _, _, States, _, _, _), Terms, Grid) :-
    Cells is N * N,
    ( length(Terms, Cells) -> true ; rd_error(bad_grid_length, Cells) ),
    States =.. [_|Cs],
    numbered_states(Cs, Index),
    Last is Cells - 1,
    numlist(0, Last, Sites),
    maplist(grid_entry(Index), Sites, Terms, Entries),
    list_to_assoc(Entries, Grid).

grid_entry(Index, Site, Term, Site-I) :-
    ( get_assoc(Term, Index, I) -> true ; rd_error(unknown_state, Term) ).

%!  rdsim_counts(+Sim, +Grid, -Counts) is det.
%   Counts per state, in the order of rdsim_states/2.
rdsim_counts(sim(_, _, _, States, _, _, _), Grid, Counts) :-
    assoc_to_values(Grid, Values),
    msort(Values, Sorted),
    clumped_pairs(Sorted, Clumps),
    functor(States, _, S),
    numlist(1, S, Is),
    maplist([I, C]>>( memberchk(I-C0, Clumps) -> C = C0 ; C = 0 ), Is, Counts).

% Run lengths of a sorted list, as Item-Count.
clumped_pairs([], []).
clumped_pairs([X|T], [X-C|Cs]) :-
    run_length(T, X, 1, C, Rest),
    clumped_pairs(Rest, Cs).

run_length([X|T], X, C0, C, Rest) :- !, C1 is C0 + 1, run_length(T, X, C1, C, Rest).
run_length(Rest, _, C, C, Rest).

rdsim_states(sim(_, _, _, States, _, _, _), Terms) :- States =.. [_|Terms].

rdsim_bound(sim(_, _, M, _, _, _, _), M).

%!  rdsim_channels(+Sim, +A, +B, -Channels) is det.
%   The tabulated channels of a pair of state terms, as (C-E)-Rate.
rdsim_channels(sim(_, _, _, States, Table, _, _), A, B, Channels) :-
    States =.. [_|Cs],
    nth1(IA, Cs, A), nth1(IB, Cs, B), !,
    arg(IA, Table, Row),
    arg(IB, Row, Chs),
    findall((C-E)-R, ( member(ch(R, CI, EI), Chs), nth1(CI, Cs, C), nth1(EI, Cs, E) ), Channels).

%% ---------------------------------------------------------------------------
%% The simulation loop

%!  rdsim_run(+Sim, +T0, +T1, +Grid0, -Grid, -Proposals, -Events) is det.
%   Advance from time T0 to exactly T1.
rdsim_run(Sim, T0, T1, G0, G, Proposals, Events) :-
    Sim = sim(N, K, M, _, _, _, _),
    Rate is N * N * K * M,
    (   Rate =:= 0
    ->  G = G0, Proposals = 0, Events = 0     % no pair has a channel
    ;   run(Sim, Rate, T0, T1, G0, G, 0, Proposals, 0, Events) ).

run(Sim, Rate, T, T1, G0, G, P0, P, E0, E) :-
    Next is T - log(random_float) / Rate,
    (   Next >= T1
    ->  G = G0, P = P0, E = E0                 % memoryless: discard this proposal
    ;   propose(Sim, G0, G1, Fired),
        P1 is P0 + 1,
        E1 is E0 + Fired,
        run(Sim, Rate, Next, T1, G1, G, P1, P, E1, E) ).

% One proposal: a uniform site, a direction from its state's weights, then an
% outcome with probability rate / M, or none.
propose(sim(N, _, M, _, Table, Dirs, _), G0, G, Fired) :-
    I is random(N * N),
    get_assoc(I, G0, A),
    arg(A, Dirs, Directions),
    (   draw_offset(Directions, Offset)
    ->  neighbour(N, I, Offset, J),
        get_assoc(J, G0, B),
        arg(A, Table, Row),
        arg(B, Row, Channels),
        U is random_float * M,
        (   select_channel(Channels, U, C, E)
        ->  put_assoc(I, G0, C, G1),
            put_assoc(J, G1, E, G),
            Fired = 1
        ;   G = G0, Fired = 0 )
    ;   G = G0, Fired = 0 ).

draw_offset(weighted(Total, Pairs), Offset) :-
    U is random_float * Total,
    pick(Pairs, U, Offset).

% Walk a list of Item-Weight, with U uniform on [0, total). The last item takes
% whatever rounding leaves, and since zero weights were removed it is a legal
% choice.
pick([X-_], _, X) :- !.
pick([X-W|T], U, Y) :-
    (   U < W
    ->  Y = X
    ;   U1 is U - W,
        pick(T, U1, Y) ).

% Unlike pick/3, this can run off the end of the list: the remainder of M is
% the probability that the proposal does nothing.
select_channel([ch(R, C0, E0)|T], U, C, E) :-
    (   U < R
    ->  C = C0, E = E0
    ;   U1 is U - R,
        select_channel(T, U1, C, E) ).

neighbour(N, I, d(DX, DY), J) :-
    X is (I mod N + DX) mod N,
    Y is (I // N + DY) mod N,
    J is Y * N + X.

%% ---------------------------------------------------------------------------
%% Command line

main(Argv) :-
    argv_options(Argv, Pos, Opts),
    (   Pos = [File]
    ->  catch(simulate(File, Opts), rd(Kind, Detail),
              ( format(user_error, "REJECTED: ~w~n  ~W~n",
                       [Kind, Detail, [quoted(true), max_depth(12)]]),
                halt(1) ))
    ;   format(user_error,
               "usage: swipl rdsim.pl -- MODEL.pl --size=N --time=T --seed=S [--every=DT]~n", []),
        halt(2) ).

simulate(File, Opts) :-
    option_or(size(N), Opts, 32),
    option_or(time(T), Opts, 1.0),
    option_or(seed(Seed), Opts, 1),
    Default is T / 10,
    option_or(every(Every), Opts, Default),
    ( number(T), T > 0, number(Every), Every > 0 -> true
    ; rd_error(bad_time_options, time(T)-every(Every)) ),
    rdsim_seed(Seed),
    rdsim_load(File, N, Sim),
    rdsim_bound(Sim, M),
    rdsim_states(Sim, States),
    rdsim_init(Sim, G0),
    format("# ~w: ~dx~d, seed ~w, bound M = ~w~n", [File, N, N, Seed, M]),
    print_row(time, States),
    report(Sim, 0.0, G0),
    Steps is ceiling(T / Every - 1.0e-9),
    statistics(cputime, C0),
    advance(Sim, 1, Steps, Every, T, 0.0, G0, 0, Proposals, 0, Events),
    statistics(cputime, C1),
    Cpu is max(C1 - C0, 1.0e-6),
    EventRate is Events / Cpu,
    ProposalRate is Proposals / Cpu,
    format("# ~D proposals, ~D events in ~3f s CPU: ~0f events/s, ~0f proposals/s~n",
           [Proposals, Events, Cpu, EventRate, ProposalRate]).

option_or(Opt, Opts, Default) :-
    ( memberchk(Opt, Opts) -> true ; arg(1, Opt, Default) ).

% Report times are computed as Q * Every, so rounding does not accumulate.
advance(_, Q, Steps, _, _, _, _, P, P, E, E) :- Q > Steps, !.
advance(Sim, Q, Steps, Every, T, T0, G0, P0, P, E0, E) :-
    ( Q =:= Steps -> T1 = T ; T1 is min(Q * Every, T) ),
    rdsim_run(Sim, T0, T1, G0, G1, DP, DE),
    report(Sim, T1, G1),
    P1 is P0 + DP,
    E1 is E0 + DE,
    Q1 is Q + 1,
    advance(Sim, Q1, Steps, Every, T, T1, G1, P1, P, E1, E).

report(Sim, T, Grid) :-
    rdsim_counts(Sim, Grid, Counts),
    format(atom(Time), "~6f", [T]),
    print_row(Time, Counts).

% Tab-separated. State names may be compound terms such as s(0).
print_row(First, Items) :-
    format("~w", [First]),
    forall(member(X, Items), format("\t~w", [X])),
    nl.
