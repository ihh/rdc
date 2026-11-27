:- module(rd_mf, [ mf_class/4,    % +Directional, +ClockShapes, +Timed, -Class
                   texpr_py/2     % +Expr, -PythonSource
                 ]).

/** <module> When mean field and the pair approximation apply.

Both closures (rdmf.pl, tools/meanfield.py) treat a model as a continuous-time
Markov chain on a lattice of degree k whose pair rates are the same on every
bond. Three properties of the source decide what they give:

  * Time. Rates that do not depend on t give autonomous equations, so fixed
    points and their stability are defined. Rates that use time(T) or a
    declared basis function give time-dependent equations: trajectories only.
  * Clocks. A state with clock/2,3 declared is observed in snapshots (rd_clock):
    a ring shows the first transition of the Markov chain since the last, so
    a cell's transitions are thinned by 1 - (1 + R Mean / Shape)^-Shape per
    ring, R its total rate, and its waiting times carry the clock's memory.
    The closures model neither, so with declared clocks both are
    approximations. States with no clock declared are the Markov chain.
  * Directions. With r/6 a pair's rates depend on the bond's direction; a
    site has one bond per direction, so mean field (which sees no bonds)
    takes each pair's rates averaged over the directions (rdmf.pl). The pair
    approximation uses one pair law for every direction; with r/6 bond
    statistics depend on direction, so it is an approximation.

Class is a dict: mean_field ("autonomous" or "time-dependent"), exact_rates
(true unless clocks are non-exponential), pair ("isotropic" or "approximate"),
notes (strings) and summary (one line, printed by rdc.pl and rdmf.pl).
*/

:- use_module(rd_texpr).

mf_class(Dir, Shapes, Timed, _{mean_field: MF, exact_rates: XR, pair: PA, notes: Notes, summary: Sum}) :-
    ( Timed == true -> MF = "time-dependent" ; MF = "autonomous" ),
    sort(Shapes, Odd),                          % (the shapes of declared clocks)
    ( Odd == [] -> XR = true ; XR = false ),
    ( Dir == true -> PA = "approximate" ; PA = "isotropic" ),
    findall(N, note(Timed, Odd, Dir, N), Notes),
    ( Timed == true -> What = "trajectories only" ; What = "fixed points and trajectories" ),
    ( PA == "isotropic" -> PS = "isotropic closure" ; PS = "approximate (r/6: bonds differ by direction)" ),
    ( XR == true -> Ex = ""
    ; format(string(Ex), "; both approximate (declared clocks, shapes ~w, are snapshots)", [Odd]) ),
    format(string(Sum), "mean field: ~w (~w); pair approximation: ~w~w", [MF, What, PS, Ex]).

note(true, _, _, "rates depend on time: no fixed points, trajectories only").
note(_, Odd, _, N) :- Odd \== [],
    format(string(N), "declared clocks (shapes ~w) are snapshots of the Markov chain: the closures ignore their thinning and memory", [Odd]).
note(_, _, true, "r/6: mean field takes each pair's rates averaged over the directions; the pair approximation uses one pair law for all directions").

%% texpr_py(+Expr, -Src): a rate expression over '$t' (rd_texpr) as Python
%% source over t, using math functions and per(t, P, [(x, v), ...]) for
%% periodic/3 (knots at times, as rd_texpr:periodic_knots/3 gives them).
texpr_py(E, S) :- py(E, S).

py(X, S) :- number(X), !, F is float(X), format(string(S), "(~w)", [F]).
py('$t', "t") :- !.
py(pi, "pi") :- !.
py(-A, S) :- !, py(A, SA), format(string(S), "(-~w)", [SA]).
py(periodic(_, P, Ks), S) :- !,
    rd_texpr:periodic_knots(P, Ks, P1-Ks1),
    findall(KS, ( member(X-V, Ks1), format(string(KS), "(~w, ~w)", [X, V]) ), KSs),
    atomic_list_concat(KSs, ', ', KJ),
    format(string(S), "per(t, ~w, [~w])", [P1, KJ]).
py(A**N, S) :- !, py(A, SA), format(string(S), "(~w**~w)", [SA, N]).
py(A^N, S) :- !, py(A, SA), format(string(S), "(~w**~w)", [SA, N]).
py(E, S) :- E =.. [Op, A, B], memberchk(Op, [+, -, *, /]), !,
    py(A, SA), py(B, SB), format(string(S), "(~w ~w ~w)", [SA, Op, SB]).
py(E, S) :- E =.. [F, A, B], memberchk(F, [min, max]), !,
    py(A, SA), py(B, SB), format(string(S), "~w(~w, ~w)", [F, SA, SB]).
py(E, S) :- E =.. [F, A], memberchk(F, [abs, sqrt, sin, cos, exp, acos]), !,
    py(A, SA), format(string(S), "~w(~w)", [F, SA]).
