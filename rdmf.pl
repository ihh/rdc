/** <module> rdmf: export a model's pair generator for mean-field analysis.

    swipl rdmf.pl -- MODEL.pl OUT.json [--world=NAME|FILE]

Enumerates the states (cell/1) and, for every ordered pair (A,B), the
channels (A,B) -> (C,D) with their rates, using the reference semantics
(rd_ref), so the mean-field equations come from the same definition the
compiler is tested against. tools/meanfield.py reads the JSON. Meant for
small state spaces: the work is quadratic in the number of states.

Time is symbolic during the export: a rate that depends on time(T) or on a
declared basis function is written as a Python expression over t ("expr"),
and the others as numbers ("rate"). The classification of rd_mf (printed,
and stored as "class") says what the closures give for this model: fixed
points need time-independent rates, the closures are approximations under
non-exponential clocks, and the pair approximation is one under dir/3. A
state whose dir/3 weights are all zero never initiates, so its channels as
A are dropped.
*/
:- use_module(lib/rd_load).
:- use_module(lib/rd_ref).
:- use_module(lib/rd_dir).
:- use_module(lib/rd_clock).
:- use_module(lib/rd_mf).
:- use_module(library(http/json)).
:- use_module(library(main)).

:- initialization(main, main).

main(Argv) :-
    argv_options(Argv, Pos, Opts),
    ( Pos = [Model, Out] -> true
    ; format(user_error, "usage: swipl rdmf.pl -- MODEL.pl OUT.json [--world=NAME|FILE]~n", []), halt(2) ),
    catch(export(Model, Out, Opts), rd(Kind, Detail),
          ( format(user_error, "REJECTED: ~w~n  ~W~n", [Kind, Detail, [quoted(true), max_depth(12)]]), halt(1) )).

export(File, Out, Opts) :-
    findall(world(W), memberchk(world(W), Opts), WOpts),
    load_model(File, WOpts, M),
    model_degree(M, K), model_module(M, Mod), model_topology(M, Topo),
    ref_cells(M, Cells), length(Cells, NS),
    ( NS > 400 -> format(user_error, "warning: ~D states; the export is quadratic~n", [NS]) ; true ),
    findall(Name, ( member(C, Cells), term_string(C, Name) ), Names),
    % states that never initiate (all dir/3 weights zero)
    ( model_directional(M) -> Dir = true,
        findall(A, ( member(A, Cells), ref_dir_weights(M, A, Topo, Ws), sum_list(Ws, 0.0) ), Mute)
    ; Dir = false, Mute = [] ),
    findall(Sh, ( member(C, Cells), ref_clock(M, C, clock(Sh, _)) ), Shapes),
    setup_call_cleanup(nb_setval(rd_time, '$t'),
        findall(T, ( nth0(IA, Cells, A), \+ memberchk(A, Mute), nth0(IB, Cells, B),
                     ref_channels(M, A, B, Chs), member((C-D)-R0, Chs),
                     nth0(IC, Cells, C), nth0(ID, Cells, D),
                     term(IA, IB, IC, ID, R0, T) ),
                Terms),
        nb_setval(rd_time, 0.0)),
    ( member(T, Terms), get_dict(expr, T, _) -> Timed = true ; Timed = false ),
    mf_class(Dir, Shapes, Timed, Class),
    findall(_{state: Nm, weight: W},
            ( current_predicate(Mod:init/2), Mod:init(S, W0), W is float(W0),
              nth0(I, Cells, S), nth0(I, Names, Nm) ), Init),
    length(Terms, NT),
    file_base_name(File, Base),
    setup_call_cleanup(open(Out, write, St),
                       json_write_dict(St, _{model: Base, degree: K, states: Names, init: Init,
                                             terms: Terms, class: Class}),
                       close(St)),
    format("~w: ~w states, ~w channels, degree ~w -> ~w~n  ~s~n", [Base, NS, NT, K, Out, Class.summary]).

% a channel with a constant rate (dropped if zero), or one whose rate depends on t
term(IA, IB, IC, ID, R0, _{a: IA, b: IB, c: IC, d: ID, rate: R}) :-
    \+ sub_term('$t', R0), !, R is float(R0), R > 0.
term(IA, IB, IC, ID, R0, _{a: IA, b: IB, c: IC, d: ID, expr: S}) :- texpr_py(R0, S).
