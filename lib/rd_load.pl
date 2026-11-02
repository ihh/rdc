:- module(rd_load, [ load_model/3,          % +File, +Options, -Model
                     model_module/2,        % +Model, -Module
                     model_rclauses/2,      % +Model, -RClauses
                     model_cclauses/2,      % +Model, -CellClauses
                     model_hclauses/2,      % +Model, -HelperClauses
                     model_option/3,        % +Model, +Opt, +Default
                     model_topology/2,      % +Model, -vn|hex|moore
                     model_directional/1,   % +Model: uses dir/3 or direction built-ins
                     topology_degree/2,
                     wrap_negation/2,
                     run_bounded/3,         % +Model, :Goal, +What
                     rd_error/2             % +Kind, +Detail (throws)
                   ]).

/** <module> Load a reaction-diffusion model into a sandboxed, tabled module.

The model file is read with read_term/3; nothing in it is executed until it has
been checked against a whitelist of pure builtins. User predicates (including
cell/1) are then loaded into a fresh module with every predicate tabled, so
finite recursive relations (transitive closures, etc.) terminate with
least-fixed-point semantics.

Reaction clauses r(A,B,C,D,Rate) are NOT loaded as a predicate. They are kept
as clause data, because the stochastic semantics is per clause (each clause is
an event channel; proofs within a clause are deduplicated).

Sugar: a reaction whose Rate is a non-numeric atom N is rewritten to
`r(A,B,C,D,R) :- Body, rate(N,R)`, provided the model defines rate/2.
*/

:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(ugraphs)).

:- meta_predicate run_bounded(+, 0, +).

%!  rd_error(+Kind, +Detail)
%   All compiler rejections go through here so callers can catch rd(Kind,Detail).
rd_error(Kind, Detail) :- throw(rd(Kind, Detail)).

model_module(model(M, _, _, _, _), M).
model_rclauses(model(_, R, _, _, _), R).
model_cclauses(model(_, _, C, _, _), C).
model_hclauses(model(_, _, _, _, H), H).

model_option(model(_,_,_,Opts,_), Opt, Default) :- option_default(Opt, Opts, Default).

model_topology(Model, T) :- model_option(Model, topology(T), vn).
model_directional(Model) :- model_option(Model, directional(D), false), D == true.

topology_degree(vn, 4).
topology_degree(hex, 6).
topology_degree(moore, 8).

%% Direction built-ins, available in every model and the same on every
%% topology: directions are 0..deg-1 in clockwise order (y grows downward)
%% starting east; is_next_dir(L, R) holds when R = (L+1) mod deg, and
%% is_opposite(O, D) when O = (D + deg/2) mod deg.
direction_builtin(direction/1).
direction_builtin(is_next_dir/2).
direction_builtin(is_opposite/2).
direction_builtin(num_dirs/1).

direction_clauses(T, Cls) :-
    topology_degree(T, N), N1 is N - 1, Half is N // 2,
    findall(direction(D), between(0, N1, D), C1),
    findall(is_next_dir(L, R), (between(0, N1, L), R is (L + 1) mod N), C2),
    findall(is_opposite(O, D), (between(0, N1, D), O is (D + Half) mod N), C3),
    append([C1, C2, C3, [num_dirs(N)]], Cls).

% Pure builtins permitted in model bodies.
allowed_builtin((_,_)).        allowed_builtin((_;_)).
allowed_builtin((_->_)).       allowed_builtin(\+ _).
allowed_builtin(true).         allowed_builtin(fail).      allowed_builtin(false).
allowed_builtin(_ = _).        allowed_builtin(_ \= _).
allowed_builtin(_ == _).       allowed_builtin(_ \== _).
allowed_builtin(_ @< _).       allowed_builtin(_ @> _).
allowed_builtin(_ @=< _).      allowed_builtin(_ @>= _).
allowed_builtin(compare(_,_,_)).
allowed_builtin(_ is _).
allowed_builtin(_ =:= _).      allowed_builtin(_ =\= _).
allowed_builtin(_ < _).        allowed_builtin(_ > _).
allowed_builtin(_ =< _).       allowed_builtin(_ >= _).
allowed_builtin(between(_,_,_)). allowed_builtin(succ(_,_)). allowed_builtin(plus(_,_,_)).
allowed_builtin(member(_,_)).  allowed_builtin(memberchk(_,_)).
allowed_builtin(nth0(_,_,_)).  allowed_builtin(nth1(_,_,_)).
allowed_builtin(sum_list(_,_)). allowed_builtin(max_list(_,_)). allowed_builtin(min_list(_,_)).
allowed_builtin(atom(_)).      allowed_builtin(number(_)).  allowed_builtin(integer(_)).
allowed_builtin(atomic(_)).    allowed_builtin(compound(_)).
allowed_builtin(functor(_,_,_)). allowed_builtin(arg(_,_,_)). allowed_builtin(_ =.. _).

control((_,_)). control((_;_)). control((_->_)). control(\+ _).

%!  load_model(+File, +Options, -Model)
%   Options: inference_limit(N) (compile-time budget per top-level query).
load_model(File, Options, model(M, RClauses, CClauses, Opts, HClauses)) :-
    option_default(topology(Topo), Options, vn),
    ( topology_degree(Topo, _) -> true ; rd_error(unknown_topology, Topo) ),
    read_source(File, Terms0),
    forall(( member(t(H0,_,L0,_), Terms0), functor(H0, F0, A0), direction_builtin(F0/A0) ),
           rd_error(redefines_direction_builtin, line(L0, F0/A0))),
    % directional: dir/3 defined, or a direction built-in called anywhere
    (   \+ \+ ( member(t(H1,_,_,_), Terms0), functor(H1, dir, 3)
              ; member(t(_,B1,_,_), Terms0), body_call(B1, pos, Q1, _), direction_builtin(Q1) )
    ->  Dirl = true ; Dirl = false ),
    exclude([O]>>(O = directional(_)), Options, Options1),
    ( memberchk(topology(_), Options1) -> Options2 = Options1 ; Options2 = [topology(Topo)|Options1] ),
    Opts = [directional(Dirl)|Options2],
    direction_clauses(Topo, DCls),
    findall(t(C, true, 0, []), member(C, DCls), BuiltinTerms),
    append(Terms0, BuiltinTerms, Terms),
    partition([t(H,_,_,_)]>>functor(H,r,5), Terms, RTerms, Other),
    ( RTerms == [] -> rd_error(no_reactions, File) ; true ),
    defined_preds(Other, Defined),
    ( memberchk(cell/1, Defined) -> true ; rd_error(no_cell_predicate, File) ),
    forall(member(T, Terms), check_clause(T, Defined)),
    check_stratified(Other, Defined),
    variant_sha1(File-Terms-Topo, Hash), sub_atom(Hash, 0, 12, _, Short),
    atom_concat(rdm_, Short, M),
    install_module(M, Other, Defined),
    desugar_rates(RTerms, Defined, RClauses0),
    numbered(RClauses0, 1, RClauses),
    include([t(H,_,_,_)]>>functor(H,cell,1), Other, CTerms),
    findall(cc(H,B,L), member(t(H,B,L,_), CTerms), CClauses),
    findall(hc(H,B1,L), (member(t(H,B,L,_), Other), wrap_negation(B, B1)), HClauses0),
    callgraph_recursive(Other, Defined, Rec),
    HClauses = hclauses(HClauses0, Rec).

numbered([], _, []).
numbered([rc(H,B,L,Names)|T], I, [rc(I,H,B,L,Names)|T2]) :- I2 is I+1, numbered(T, I2, T2).

read_source(File, Terms) :-
    setup_call_cleanup(open(File, read, In, [encoding(utf8)]),
                       read_all(In, Terms), close(In)).

read_all(In, Terms) :-
    read_term(In, T, [syntax_errors(error), term_position(P), variable_names(Names)]),
    ( T == end_of_file -> Terms = []
    ; stream_position_data(line_count, P, Line),
      ( T = (:- D) -> rd_error(directive_not_allowed, line(Line, D)) ; true ),
      ( T = (H :- B) -> true ; H = T, B = true ),
      ( callable(H) -> true ; rd_error(clause_head_not_callable, line(Line, H)) ),
      Terms = [t(H,B,Line,Names)|Rest],
      read_all(In, Rest)
    ).

defined_preds(Terms, Preds) :-
    findall(F/A, (member(t(H,_,_,_), Terms), functor(H,F,A)), Ps0),
    sort(Ps0, Preds).

check_clause(t(H,B,Line,_), Defined) :-
    functor(H, F, A),
    ( allowed_builtin(H), \+ (F/A == rate/2) -> rd_error(redefines_builtin, line(Line, F/A)) ; true ),
    check_body(B, Defined, Line).

check_body(V, _, Line) :- var(V), !, rd_error(variable_goal, line(Line)).
check_body(G, Defined, Line) :- control(G), !,
    G =.. [_|Args], forall(member(X, Args), check_body(X, Defined, Line)).
check_body(G, Defined, Line) :-
    ( callable(G) -> true ; rd_error(goal_not_callable, line(Line, G)) ),
    functor(G, F, A),
    ( memberchk(F/A, Defined) -> true
    ; allowed_builtin(G) -> true
    ; rd_error(predicate_not_allowed, line(Line, F/A)) ).

%   Negation is only allowed on predicates outside the caller's recursive
%   component (stratified negation), so tabled \+ sees complete tables.
check_stratified(Terms, Defined) :-
    findall(P-Q, (member(t(H,B,_,_),Terms), functor(H,F,A), P=F/A,
                  body_call(B, pos, Q0, _), Q0 = Q, memberchk(Q, Defined)), Es0),
    sort(Es0, Es),
    vertices_edges_to_ugraph(Defined, Es, G),
    transitive_closure(G, C),
    forall(( member(t(H,B,Line,_),Terms), functor(H,F,A),
             body_call(B, pos, Q, neg), memberchk(Q, Defined) ),
           ( ( reaches(C, Q, F/A) ) -> rd_error(unstratified_negation, line(Line, F/A-Q)) ; true )).

% Predicates that lie on a cycle of the call graph (not safe to unfold).
callgraph_recursive(Terms, Defined, Rec) :-
    findall(P-Q, (member(t(H,B,_,_),Terms), functor(H,F,A), P=F/A,
                  body_call(B, pos, Q, _), memberchk(Q, Defined)), Es0),
    sort(Es0, Es),
    vertices_edges_to_ugraph(Defined, Es, G),
    transitive_closure(G, C),
    findall(P, (member(P, Defined), reaches(C, P, P)), Rec).

reaches(C, From, To) :- memberchk(From-Ns, C), memberchk(To, Ns).

body_call(V, _, _, _) :- var(V), !, fail.
body_call(\+ G, _, Q, neg) :- !, body_call(G, neg, Q, _).
body_call(G, Pol, Q, Pol2) :- control(G), !, G =.. [_|Args], member(X, Args), body_call(X, Pol, Q, Pol2).
body_call(G, Pol, F/A, Pol) :- functor(G, F, A).

install_module(M, Terms, Defined) :-
    ( current_module(M) -> true
    ; tmp_file_stream(text, Tmp, S),
      format(S, ':- module(~q, []).~n', [M]),
      forall(member(P, Defined), format(S, ':- table ~q.~n', [P])),
      forall(member(t(H,B,_,_), Terms),
             ( wrap_negation(B, B1), portray_clause(S, (H :- B1)) )),
      close(S),
      load_files(Tmp, [module(M), silent(true)]),
      delete_file(Tmp)
    ).

% \+ G must be called on a ground goal (floundering otherwise).
wrap_negation(V, V) :- var(V), !.
wrap_negation(\+ G, (ground(G) -> \+ G1 ; throw(rd(nonground_negation, G)))) :- !, wrap_negation(G, G1).
wrap_negation(G, G1) :- control(G), !, G =.. [F|As], maplist(wrap_negation, As, Bs), G1 =.. [F|Bs].
wrap_negation(G, G).

desugar_rates([], _, []).
desugar_rates([t(r(A,B,C,D,R),Body0,Line,Names)|T], Defined, [rc(r(A,B,C,D,R1),Body1,Line,Names)|T2]) :-
    wrap_negation(Body0, Body),
    ( atom(R) ->
        ( memberchk(rate/2, Defined) -> true ; rd_error(named_rate_without_rate_2, line(Line, R)) ),
        Body1 = (Body, rate(R, R1))
    ; R1 = R, Body1 = Body ),
    desugar_rates(T, Defined, T2).

%!  run_bounded(+Model, :Goal, +What)
%   Run Goal once (deterministically, it is normally a findall) under the
%   model's compile-time inference budget. Exceeding it is a rejection.
run_bounded(model(_,_,_,Opts,_), Goal, What) :-
    option_default(inference_limit(Lim), Opts, 50_000_000),
    call_with_inference_limit(Goal, Lim, Res),
    ( Res == inference_limit_exceeded -> rd_error(compile_budget_exceeded, What-Lim) ; true ).

option_default(Opt, Opts, Default) :-
    ( memberchk(Opt, Opts) -> true ; arg(1, Opt, Default) ).
