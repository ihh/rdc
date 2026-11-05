/** <module> rdmf: export a model's pair generator for mean-field analysis.

    swipl rdmf.pl -- MODEL.pl OUT.json [--world=NAME|FILE]

Enumerates the states (cell/1) and, for every ordered pair (A,B), the
channels (A,B) -> (C,D) with their rates, using the reference semantics
(rd_ref), so the mean-field equations come from the same definition the
compiler is tested against. tools/meanfield.py reads the JSON. Meant for
small state spaces: the work is quadratic in the number of states.

Mean field assumes isotropic exponential clocks; models with dir/3 or
clock/2,3 are exported with a warning.
*/
:- use_module(lib/rd_load).
:- use_module(lib/rd_ref).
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
    model_degree(M, K), model_module(M, Mod),
    ref_cells(M, Cells), length(Cells, NS),
    ( NS > 400 -> format(user_error, "warning: ~D states; the export is quadratic~n", [NS]) ; true ),
    ( model_directional(M) -> format(user_error, "warning: dir/3 is ignored (mean field is isotropic)~n", []) ; true ),
    ( ( current_predicate(Mod:clock/2) ; current_predicate(Mod:clock/3) )
    -> format(user_error, "warning: clocks are ignored (mean field uses exponential clocks)~n", []) ; true ),
    findall(Name, ( member(C, Cells), term_string(C, Name) ), Names),
    findall(_{a: IA, b: IB, c: IC, d: ID, rate: R},
            ( nth0(IA, Cells, A), nth0(IB, Cells, B),
              ref_channels(M, A, B, Chs), member((C-D)-R0, Chs),
              R is float(R0), R > 0,
              nth0(IC, Cells, C), nth0(ID, Cells, D) ),
            Terms),
    findall(_{state: Nm, weight: W},
            ( current_predicate(Mod:init/2), Mod:init(S, W0), W is float(W0),
              nth0(I, Cells, S), nth0(I, Names, Nm) ), Init),
    length(Terms, NT),
    file_base_name(File, Base),
    setup_call_cleanup(open(Out, write, St),
                       json_write_dict(St, _{model: Base, degree: K, states: Names, init: Init, terms: Terms}),
                       close(St)),
    format("~w: ~w states, ~w channels, degree ~w -> ~w~n", [Base, NS, NT, K, Out]).
