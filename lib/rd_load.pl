:- module(rd_load, [ load_model/3,          % +File, +Options, -Model
                     model_module/2,        % +Model, -Module
                     rd_progress/1,         % +Stage (progress reports, when switched on)
                     rd_progress/3,         % +Stage, +Done, +Total
                     rd_stage/1,            % +Label (CPU time per stage, with RDC_STAGES set)
                     body_call/4,           % +Body, +Polarity, -Pred, -Polarity2 (the predicates a body calls)
                     legal_state/2,         % +Module, +State: some legal state matches (the type, or cell/1 untabled)
                     first_answer/3,        % +Model, +Goal, -true (Goal's first answer, untabled)
                     model_rclauses/2,      % +Model, -RClauses
                     model_cclauses/2,      % +Model, -CellClauses
                     model_hclauses/2,      % +Model, -HelperClauses
                     model_option/3,        % +Model, +Opt, +Default
                     model_topology/2,      % +Model, -WorldName
                     model_world/2,         % +Model, -world(Name, Degree, Offsets, Exports)
                     model_degree/2,        % +Model, -Degree
                     model_directional/1,   % +Model: uses directions (world-specific module)
                     model_dir_rclauses/2,  % +Model, -[RClauses per direction] (models with r/6)
                     model_direction/3,     % +Model, +Dir, -ModelForDir
                     load_world/3,          % +NameOrFile, +Options, -World
                     wrap_negation/2,
                     run_bounded/3,         % +Model, :Goal, +What
                     add_inferences/2,      % +N, +What (a cached result's share of the budget)
                     model_time_bases/2,    % +Model, -[Name-Expr] (Expr over '$t')
                     rd_error/2,            % +Kind, +Detail (throws)
                     with_effects/2,        % :Goal, -Effects (the proof's side effects)
                     '$rd_gain'/2, '$rd_all_gain'/2, '$rd_swap'/0, '$rd_remove'/1, '$rd_reset_clock'/1,   % reaction effects
                     '$rd_carry'/7, '$rd_carry_unbound'/2, '$rd_release'/3, '$rd_site_carry'/4,   % bonds (carry/2, release/1)
                     '$rd_effect'/1,        % a script's effects
                     '$rd_read'/3, '$rd_self'/1, '$rd_locate'/3, '$rd_removed'/1,
                     '$rd_cursor_at'/3, '$rd_measure'/3, '$rd_count'/2, '$rd_recall'/2, '$rd_terminal'/1,   % a script's reads
                     '$rd_route'/6,         % route/6 (lib/rd_route.pl; native in the game layer)
                     '$rd_route'/7,         % route/7: along the given directions only
                     '$rd_random_between'/3, '$rd_random_member'/2,   % (the game's generator while it plays)
                     '$rd_tally'/2,         % tally/2 (in a site reaction)
                     model_site_clauses/2,  % +Model, -[sc(r(A, C, Rate), Body, Line)]
                     game_effect/1,         % ?Effect: an effect only a trigger may have
                     no_game_effects/2,     % +Effects, +Where
                     builtin_goal/1         % ?Name/Arity: the goals load_model injects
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
:- use_module(library(ordsets)).
:- use_module(rd_actions).

:- meta_predicate run_bounded(+, 0, +), with_effects(0, -).

%!  rd_error(+Kind, +Detail)
%   All compiler rejections go through here so callers can catch rd(Kind,Detail).
rd_error(Kind, Detail) :- throw(rd(Kind, Detail)).

model_module(model(M, _, _, _, _), M).
model_rclauses(model(_, R, _, _, _), R).
model_cclauses(model(_, _, C, _, _), C).
model_hclauses(model(_, _, _, _, H), H).

model_option(model(_,_,_,Opts,_), Opt, Default) :- option_default(Opt, Opts, Default).
model_site_clauses(Model, SCs) :- model_option(Model, site_clauses(SCs), []).

model_world(Model, W) :- model_option(Model, world(W), none), W \== none.
model_topology(Model, Name) :- model_world(Model, world(Name, _, _, _)).
model_degree(Model, K) :- model_world(Model, world(_, K, _, _)).
model_directional(Model) :- model_option(Model, directional(D), false), D == true.

% r(A, B, C, D, Rate, Dir): the rewrite on bonds in direction Dir. For each
% direction d the model's reaction clauses are its r/5 clauses and its r/6
% clauses with Dir = d (a clause whose head cannot take d is left out); a
% model without r/6 has one list for all directions.
model_dir_rclauses(Model, Rs) :- model_option(Model, dir_rclauses(Rs), none), Rs \== none.
model_direction(model(M, R, C, Opts, H), D, model(M, RD, C, Opts, H)) :-
    ( memberchk(dir_rclauses(Rs), Opts) -> nth0(D, Rs, RD) ; RD = R ).

%% ---------------------------------------------------------------------------
%% Worlds
%
% A world file (worlds/NAME.pl, or any path) is pure Prolog with three
% required facts and the rules for its vocabulary:
%
%   neighbors([d(DX,DY), ...]).    backend: neighbor offsets; list order is
%                                  (neighbours/1 is accepted too)
%                                  the direction order (indices 0..k-1)
%   boundary(periodic, Y).         backend: x is periodic; Y is periodic
%                                  (x,y) ~ (x, y+H), or periodic_sheared(N):
%                                  (x,y) ~ (x - H/N, y + H), needing H mod N = 0
%                                  (N = 2 maps an axial hex torus onto a
%                                  rectangle)
%   exports([F/A, ...]).           vocabulary visible to models
%
% Rules may use the allowed builtins, the world's own predicates, and three
% predicates derived from neighbours/1: direction(D) (0..k-1), num_dirs(K)
% and offset(D, d(DX,DY)). Every exported predicate is evaluated at load time
% to a finite set of ground facts, which are injected into the model. Models
% always see direction/1 and num_dirs/1, and only the world's exports beyond
% those: a world that exports no rotation offers none.
%
% The current kernels support periodic boundaries and offsets with
% |DX|, |DY| =< 1, up to 16 neighbours.

world_core(direction/1). world_core(num_dirs/1). world_core(offset/2).

load_world(Spec, Options, world(Name, K, Offs, Facts)) :-
    world_file(Spec, File, Name),
    read_source(File, Terms0),
    % (neighbors/1, the American spelling, or neighbours/1)
    (   member(t(NT, true, _, _), Terms0), ( NT = neighbors(Offs) ; NT = neighbours(Offs) ), ground(Offs) -> true
    ;   rd_error(world_missing_neighbours, File) ),
    length(Offs, K),
    ( K >= 1, K =< 16 -> true ; rd_error(world_degree_unsupported, File-K) ),
    (   forall(member(O, Offs), (O = d(X,Y), integer(X), integer(Y), abs(X) =< 1, abs(Y) =< 1, O \== d(0,0))),
        sort(Offs, SO), length(SO, K)
    ->  true ; rd_error(world_bad_neighbours, File-Offs) ),
    (   member(t(boundary(BX, BY), true, _, _), Terms0) -> true ; rd_error(world_missing_boundary, File) ),
    (   BX == periodic, BY == periodic -> Bnd = periodic
    ;   BX == periodic, BY = periodic_sheared(SN), integer(SN), SN >= 1 -> Bnd = sheared(SN)
    ;   rd_error(world_boundary_unsupported, File-boundary(BX,BY)) ),
    (   member(t(exports(Ex), true, _, _), Terms0), is_list(Ex) -> true ; rd_error(world_missing_exports, File) ),
    exclude([t(H,_,_,_)]>>(functor(H,F,A), memberchk(F/A, [neighbors/1, neighbours/1, boundary/2, exports/1])), Terms0, Rules),
    K1 is K - 1,
    findall(t(C, true, 0, []), ( between(0, K1, D), ( C = direction(D) ; nth0(D, Offs, Off), C = offset(D, Off) ) ), CoreA),
    Core = [t(num_dirs(K), true, 0, [])|CoreA],
    append(Rules, Core, All),
    defined_preds(All, Defined),
    forall(member(T, Rules), check_clause(T, Defined)),
    forall(member(F/A, Ex), ( memberchk(F/A, Defined) -> true ; rd_error(world_export_undefined, File-(F/A)) )),
    variant_sha1(File-All, Hash), sub_atom(Hash, 0, 12, _, Short), atom_concat(rdw_, Short, WM),
    install_module(WM, All, Defined),
    option_default(inference_limit(Lim), Options, 5_000_000),
    findall(Fact, ( member(F/A, Ex), functor(G, F, A),
                    call_with_inference_limit(findall(G, WM:G, Gs), Lim, Res),
                    ( Res == inference_limit_exceeded -> rd_error(world_export_not_finite, F/A) ; true ),
                    member(Fact, Gs),
                    ( ground(Fact) -> true ; rd_error(world_export_nonground, Fact) ) ), Facts0),
    sort(Facts0, ExFacts),
    findall(direction(D), between(0, K1, D), DirFacts),
    append([[num_dirs(K)], DirFacts, ExFacts], Facts1),
    Facts = facts(Facts1, Ex, Bnd).

world_file(Spec, File, Name) :-
    (   atom(Spec), exists_file(Spec) -> File = Spec, file_base_name(Spec, B), file_name_extension(Name, _, B)
    ;   module_property(rd_load, file(Here)), file_directory_name(Here, Lib), file_directory_name(Lib, Root),
        atomic_list_concat([Root, '/worlds/', Spec, '.pl'], F1),
        ( exists_file(F1) -> File = F1, Name = Spec ; rd_error(unknown_world, Spec) ) ).

% Pure builtins permitted in model bodies.
allowed_builtin((_,_)).        allowed_builtin((_;_)).
allowed_builtin((_->_)).       allowed_builtin(\+ _).
allowed_builtin(true).         allowed_builtin(fail).      allowed_builtin(false).
allowed_builtin('$rd_release'(_, _, _)).     % (release/1 in a site or pair reaction: reaction/5)
allowed_builtin('$rd_site_carry'(_, _, _, _)).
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
allowed_builtin(time(_)).      % reaction bodies only (checked in load_model)
allowed_builtin(forall(_,_)). allowed_builtin(once(_)).
allowed_builtin(findall(_,_,_)). allowed_builtin(aggregate_all(_,_,_)). allowed_builtin(length(_,_)).
allowed_builtin(random_between(_,_,_)). allowed_builtin(random_member(_,_)).
% pure list predicates (library(lists))
allowed_builtin(append(_,_,_)). allowed_builtin(append(_,_)). allowed_builtin(reverse(_,_)).
allowed_builtin(msort(_,_)). allowed_builtin(sort(_,_)). allowed_builtin(sort(_,_,_,_)).
allowed_builtin(select(_,_,_)). allowed_builtin(selectchk(_,_,_)). allowed_builtin(subtract(_,_,_)).
allowed_builtin(delete(_,_,_)). allowed_builtin(last(_,_)). allowed_builtin(numlist(_,_,_)).
allowed_builtin(list_to_set(_,_)). allowed_builtin(max_member(_,_)). allowed_builtin(min_member(_,_)).
allowed_builtin(keysort(_,_)). allowed_builtin(pairs_keys_values(_,_,_)). allowed_builtin(sumlist(_,_)).
allowed_builtin(atom_chars(_,_)). allowed_builtin(atom_length(_,_)). allowed_builtin(sub_atom(_,_,_,_,_)).
allowed_builtin(atomic_list_concat(_,_)). allowed_builtin(atomic_list_concat(_,_,_)).

control((_,_)). control((_;_)). control((_->_)). control(\+ _). control(forall(_,_)). control(once(_)).
% goals inside a term (the rest of the term is data)
inner_goal(findall(_, G, _), G). inner_goal(aggregate_all(_, G, _), G).

%!  load_model(+File, +Options, -Model)
%   Options: inference_limit(N) (compile-time budget per top-level query).
load_model(File, Options, model(M, RClauses, CClauses, Opts2, HClauses)) :-
    read_source(File, Terms00),
    % world: a world(Name) fact in the model, or the world option; default vn
    findall(WN, member(t(world(WN), true, _, _), Terms00), WNs),
    exclude([t(H,_,_,_)]>>(functor(H, world, 1)), Terms00, Terms01),
    (   WNs = [WN0] -> true ; WNs == [] -> WN0 = none ; rd_error(several_world_declarations, WNs) ),
    (   memberchk(world(WO), Options) -> true ; memberchk(topology(WO), Options) -> true ; WO = none ),
    (   WN0 \== none, WO \== none, WN0 \== WO -> rd_error(world_mismatch, model(WN0)-option(WO))
    ;   WN0 \== none -> WSpec = WN0 ; WO \== none -> WSpec = WO ; WSpec = vn ),
    load_world(WSpec, Options, World), World = world(_, _, _, facts(WFacts, WExports, _)),
    findall(F/A, ( member(Fc, WFacts), functor(Fc, F, A) ), WP0), sort(WP0, WorldPreds),
    forall(( member(t(H0,_,L0,_), Terms01), functor(H0, F0, A0),
             ( memberchk(F0/A0, WorldPreds) ; world_core(F0/A0) ; memberchk(F0/A0, WExports) ) ),
           rd_error(redefines_world_predicate, line(L0, F0/A0))),
    % time(T) may appear only in reaction bodies
    forall(( member(t(H2,B2,L2,_), Terms01), \+ functor(H2, r, 5), body_call(B2, pos, time/1, _) ),
           rd_error(time_outside_reaction, line(L2, H2))),
    % the built-in goals (gain/2, move/1, and the board, cursor, meter and
    % message goals of triggers) may be called anywhere, but not defined
    forall(( member(t(H7,_,L7,_), Terms01), functor(H7, F7, A7), ( builtin_goal(F7/A7) ; qualifier_goal(F7/A7) ) ),
           rd_error(reserved_predicate, line(L7, F7/A7))),
    % input/2 is gone: a rate reads keys through key/2
    forall(( member(t(_,B3,L3,_), Terms01), body_call(B3, pos, input/2, _) ),
           rd_error(input_removed, line(L3)-'a rate reads a key with key(K, G); see rate_unification_plan.md')),
    % time_basis(Name, T, Expr) declares a named time function; the
    % generated basis(Name, Y) binds Y to the symbol '$basis'(Name), which
    % rates may use only linearly (rd_analyze substitutes Expr)
    forall(( member(t(H4,_,L4,_), Terms01), functor(H4, basis, 2) ),
           rd_error(reserved_predicate, line(L4, basis/2))),
    (   member(t(H5,_,_,_), Terms01), functor(H5, time_basis, 3)
    ->  Terms01b = [t(basis(BN, '$basis'(BN)), time_basis(BN, _, _), 0, [])|Terms01]
    ;   Terms01b = Terms01 ),
    desugar_species(Terms01b, Terms0),
    % dir/3 and faces/2 are gone: the direction is r's sixth field
    forall(( member(t(HD,_,LD,_), Terms0), ( functor(HD, dir, 3) ; functor(HD, faces, 2) ) ),
           rd_error(direction_weights_removed, line(LD, HD)-'the direction is the sixth field of r: r(A, B, C, D, Rate, Dir), Rate on bonds in direction Dir')),
    % directional: r/6 clauses, or a world predicate called anywhere
    % (game-layer clauses run outside the simulation and do not count)
    (   \+ \+ ( member(t(H1,_,_,_), Terms0), functor(H1, r, 6)
              ; member(t(H1,B1,_,_), Terms0), \+ ( functor(H1, F1, A1), ( game_pred(F1/A1) ; F1/A1 == r/3 ) ),
                body_call(B1, pos, Q1, _), memberchk(Q1, WorldPreds) )
    ->  Dirl = true ; Dirl = false ),
    exclude([O]>>(O = directional(_) ; O = world(_) ; O = topology(_)), Options, Options1),
    Opts = [directional(Dirl), world(World), site_clauses(SiteClauses)|Options1],
    findall(t(C, true, 0, []), member(C, WFacts), BuiltinTerms0),
    % offset(D, d(DX, DY)): each direction's offset, for game code;
    % not counted above as a sign that the reactions use directions
    World = world(_, _, WOffs, _),
    findall(t(offset(D, O), true, 0, []), nth0(D, WOffs, O), OffTerms),
    append(BuiltinTerms0, OffTerms, BuiltinTerms),
    append(Terms0, BuiltinTerms, Terms),
    partition([t(H,_,_,_)]>>functor(H,r,5), Terms, RTerms0, Other1a),
    partition([t(H,_,_,_)]>>functor(H,r,6), Other1a, R6Terms, Other1),
    % r(A, C, Rate): a single-site reaction (lib/rd_site.pl), whose body may
    % tally the neighbours in a state
    partition([t(H,_,_,_)]>>functor(H,r,3), Other1, SiteTerms, Other0),
    % (update_hood/6 clauses are reactions too: lib/rd_hood.pl)
    (   RTerms0 == [], R6Terms == [], SiteTerms == [], \+ ( member(t(HH, _, _, _), Other0), functor(HH, update_hood, 6) )
    ->  rd_error(no_reactions, File) ; true ),
    % (a model of site reactions only gets one pair clause that never fires)
    % (no r/5 clause: a placeholder that never fires, on one state only, so
    % that a large state space, such as polymer ports, is not enumerated for it)
    ( RTerms0 == [] -> RTerms = [t(r(X0, Y0, X0, Y0, 0.0), false, 0, [])] ; RTerms = RTerms0 ),
    findall(sc(r(A3, C3, R3), B3, L3), ( member(t(r(A3, C3, R3), B30, L3, _), SiteTerms), wrap_negation(B30, B3) ), SiteClauses),
    % gain(Meter, N) and move(Cursor) record side effects of the proof
    % they are called in: the effects of each proof travel with its outcome
    % (with_effects/2), so outcomes that differ only in their effects are
    % distinct events (rd_analyze)
    findall(t(G, B, 0, []), builtin_clause(G, B), BuiltinGoals),
    append(BuiltinGoals, Other0, Other),
    defined_preds(Other, Defined),
    % a model may not redefine a Prolog builtin (it would fail obscurely later)
    forall(( member(F/A, Defined), functor(G, F, A), predicate_property(system:G, built_in) ),
           ( member(t(H0, _, L0, _), Other), functor(H0, F, A) -> rd_error(redefines_builtin, line(L0, F/A)) ; true )),
    ( memberchk(cell/1, Defined) -> true ; rd_error(no_cell_predicate, File) ),
    forall(member(T, Terms), check_clause(T, Defined)),
    check_stratified(Other, Defined),
    variant_sha1(File-Terms, Hash), sub_atom(Hash, 0, 12, _, Short),
    % (untabled(true): a module of its own, nothing tabled; the game plays its
    % scripts in one, so that a helper's answers come in clause order, as
    % the game's interpreter gives them)
    ( memberchk(untabled(true), Options) -> atom_concat(rdu_, Short, M) ; atom_concat(rdm_, Short, M) ),
    % a predicate that (perhaps through others) has side effects is not tabled:
    % a tabled predicate's answers are reused without running its body again
    gain_callers(Other, Defined, Untabled0),
    % nor is a predicate only scripts reach (begin/0, happen/3, paint/3), as
    % a level generator is: its answers are drawn afresh at each run, and no
    % table outlives the run
    script_only(Terms, Defined, ScriptOnly),
    % nor one only icon/3 or describe/2,3 reaches: its answers are an
    % icon's layers, drawn in the order the clauses give them, or a
    % description, the first answer (a table's order depends on the Prolog
    % version)
    only_from([icon/3, describe/2, describe/3], Terms, Defined, IconOnly),
    append([Untabled0, ScriptOnly, IconOnly], Untabled1), sort(Untabled1, Untabled2),
    ( memberchk(untabled(true), Options) -> Untabled = Defined ; Untabled = Untabled2 ),
    % '$rd_cell'/1: cell/1 untabled, for the compiler's legality checks
    % (legal_state/2): a tabled call on a partly bound state would table
    % every legal state it matches, which grows with the state count;
    % '$rd_legal'/1 tables only whether one does, once per call variant
    callgraph_recursive(Other, Defined, Rec0),
    (   \+ memberchk(cell/1, Rec0), \+ memberchk(untabled(true), Options)
    ->  findall(t('$rd_cell'(CX), CB, CL, CN), member(t(cell(CX), CB, CL, CN), Other), UCs),
        % '$rd_legal'/1, tabled: one answer per call variant, the state
        % itself, if some legal state matches it
        LT = t('$rd_legal'(LX), (copy_term(LX, LY), once('$rd_cell'(LY))), 0, []),
        append([Other, UCs, [LT]], OtherC), DefinedC = ['$rd_cell'/1, '$rd_legal'/1|Defined], Untabled1x = ['$rd_cell'/1|Untabled]
    ;   OtherC = Other, DefinedC = Defined, Untabled1x = Untabled ),
    install_module(M, OtherC, DefinedC, Untabled1x),
    % the predicates that (perhaps through others) read or change the game
    findall(P-Q, ( member(t(H8,B8,_,_), Other), functor(H8, F8, A8), P = F8/A8,
                   body_call(B8, _, Q, _), memberchk(Q, Defined) ), Es8),
    sort(Es8, GEs), findall(G9, game_goal(G9), GameGoals), gain_reach(GameGoals, GEs, GameReach),
    % tally/2 counts a site's neighbours: only a site reaction r(A, C, Rate)
    % has one (found statically, with the clause's line)
    gain_reach([tally/2], GEs, TallyReach),
    append(RTerms0, R6Terms, PairTerms),
    forall(( member(t(H6, B6, L6, _), PairTerms), body_call(B6, _, Q6, _), memberchk(Q6, TallyReach) ),
           rd_error(tally_outside_a_site_reaction, line(L6, H6))),
    desugar_rates(RTerms, Defined-GameReach, RClauses0),
    numbered(RClauses0, 1, RClauses),
    % r/6: each direction's clause list (model_dir_rclauses/2)
    (   R6Terms == [] -> Opts2 = Opts
    ;   length(RClauses, N5), length(WOffs, NDirs), NDirs1 is NDirs - 1,
        findall(RD, ( between(0, NDirs1, Dd), dir_rclauses(R6Terms, Dd, Defined-GameReach, N5, RClauses, RD) ), Rs),
        Opts2 = [dir_rclauses(Rs)|Opts] ),
    include([t(H,_,_,_)]>>functor(H,cell,1), Other, CTerms),
    findall(cc(H,B,L), member(t(H,B,L,_), CTerms), CClauses),
    findall(hc(H,B1,L), (member(t(H,B,L,_), Other), wrap_negation(B, B1)), HClauses0),
    callgraph_recursive(Other, Defined, Rec),
    HClauses = hclauses(HClauses0, Rec).

% species(S, Color) :- Body  declares legal states and their display colour:
% it stands for  cell(S) :- Body  and  color(S, Color) :- Body.
desugar_species(Ts0, Ts) :-
    (   \+ ( member(t(H,_,_,_), Ts0), functor(H, species, 2) ) -> Ts = Ts0
    ;   ( member(t(H,_,L,_), Ts0), ( functor(H, cell, 1) ; functor(H, color, 2) ) )
    ->  rd_error(species_with_cell_or_color, line(L, H))
    ;   findall(T, ( member(T0, Ts0),
                     (   T0 = t(species(S, C), B, L, N)
                     ->  ( T = t(cell(S), B, L, N) ; T = t(color(S, C), B, L, N) )
                     ;   T = T0 ) ), Ts) ).

numbered([], _, []).
numbered([rc(H,B,L,Names)|T], I, [rc(I,H,B,L,Names)|T2]) :- I2 is I+1, numbered(T, I2, T2).

% the clauses for direction D: the r/5 clauses, then each r/6 clause with its
% Dir unified with D (numbered after the r/5 clauses, by its place among the
% r/6 clauses, so it has the same number in every direction)
dir_rclauses(R6Terms, D, Ctx, N5, RClauses, RD) :-
    findall(RC, ( nth1(J, R6Terms, T6),
                  copy_term(T6, t(r(A, B, C, E, R, Dir), Body0, L, Names)),
                  Dir = D, bond_goals(Body0, c(A, B, C, E, D), Body),
                  desugar_rates([t(r(A, B, C, E, R), Body, L, Names)], Ctx, [rc(H, B2, L2, N2)]),
                  I is N5 + J, RC = rc(I, H, B2, L2, N2) ), R6s),
    append(RClauses, R6s, RD).

read_source(File, Terms) :- read_source(File, [], Terms).

% include('file.pl') splices that file's clauses in (path relative to the
% including file); a file included twice on one chain is an error.
read_source(File, Chain, Terms) :-
    absolute_file_name(File, Abs, [access(read)]),
    ( memberchk(Abs, Chain) -> rd_error(include_cycle, Abs) ; true ),
    setup_call_cleanup(open(Abs, read, In, [encoding(utf8)]),
                       read_all(In, Terms0), close(In)),
    file_directory_name(Abs, Dir),
    foldl({Dir,Abs,Chain}/[T, A0, A1]>>(
              (   T = t(include(F), true, _, _)
              ->  ( atom(F) -> true ; rd_error(include_needs_a_file_name, F) ),
                  directory_file_path(Dir, F, Path),
                  read_source(Path, [Abs|Chain], Sub), append(A0, Sub, A1)
              ;   append(A0, [T], A1) )),
          Terms0, [], Terms).

read_all(In, Terms) :-
    read_term(In, T0, [syntax_errors(error), term_position(P), variable_names(Names), module(rd_syntax)]),
    ( T0 == end_of_file -> Terms = []
    ; stream_position_data(line_count, P, Line),
      ( T0 = (:- D) -> rd_error(directive_not_allowed, line(Line, D)) ; true ),
      reaction_clause(T0, Line, T),
      ( T = (H :- B) -> true ; H = T, B = true ),
      ( callable(H) -> true ; rd_error(clause_head_not_callable, line(Line, H)) ),
      Terms = [t(H,B,Line,Names)|Rest],
      read_all(In, Rest)
    ).

%% Reaction syntax ----------------------------------------------------------
%
% A model file is read with two operators of its own (module rd_syntax):
% @ (550, xfx), the rate, and => (1150, below :-), the reaction arrow.
%
%   A => C @ R.                    a site reaction, r(A, C, R)
%   A => C @ R :- Body.            the same with conditions
%   A => C :- Body.                the rate given by rate(R) in Body
%   A + B => C + D @ R [:- Body].  a pair reaction, r(A, B, C, D, R), or
%                                  r(A, B, C, D, R, Dir) when Body has dir(Dir)
%                                  (r/6 with a direction of its own when Body
%                                  carries a bond but names no direction)
%
% A rate is stated exactly once: @ R, or rate(R) somewhere in the body. A
% plain Prolog reader rejects every form (an undeclared @, or => and :- at
% one priority), so no reaction reads as an SSU rule (Head => Body). The
% body's qualifiers are those of the r forms: dir and carry in a pair
% reaction; tally, and carry on home ports, in a site reaction.
:- op(550, xfx, rd_syntax:(@)).
:- op(1150, xfx, rd_syntax:(=>)).

% (written canonically: this file does not declare the two operators)
reaction_clause(':-'('=>'(L, Rhs), Body), Line, Clause) :- !, reaction(L, Rhs, Body, Line, Clause).
reaction_clause('=>'(L, Rhs), Line, Clause) :- !, reaction(L, Rhs, none, Line, Clause).
reaction_clause(T, _, T).

reaction(L, Rhs, Body0, Line, (Head :- Body)) :-
    ( Rhs = '@'(Out, R) -> At = yes(R) ; Out = Rhs, At = no ),
    ( Body0 == none -> Body1 = true ; Body1 = Body0 ),
    rate_goals(Body1, RV, Body2, Found),
    (   At = yes(R)
    ->  ( Found == true -> rd_error(rate_given_twice, line(Line, 'a reaction states its rate once: @ R or rate(R)')) ; true ),
        RV = R
    ;   Found == true -> true
    ;   rd_error(reaction_without_rate, line(Line, 'give the rate as @ R, or as rate(R) in the body'))
    ),
    (   L = (A + B)
    ->  ( Out = (C + D) -> true ; rd_error(reaction_shape, line(Line, 'a pair reaction A + B => C + D needs two states on each side')) ),
        dir_goal(Body2, Line, Dir, Body3),
        check_qualifiers(pair, Body3, Line),
        % (no dir: every direction, as r/5; a carry reads the direction
        % internally, to place the neighbor, so a body with one takes r/6
        % with a direction of its own, the implicit dir(_))
        (   Dir \== none -> Head = r(A, B, C, D, RV, Dir)
        ;   sub_term(X, Body3), nonvar(X), X = carry(_, _) -> Head = r(A, B, C, D, RV, _)
        ;   Head = r(A, B, C, D, RV) ),
        % (release acts on the ports of either cell: fix-up effects on their
        % partners, run when the outcome fires)
        pair_release_goals(Body3, A, B, C, D, Body)
    ;   ( Out = (_ + _) -> rd_error(reaction_shape, line(Line, 'a site reaction A => C has one state on each side')) ; true ),
        check_qualifiers(site, Body2, Line),
        % (release and carry act on the cell's own ports: fix-up effects on
        % its partners, which the site attempt runs, rd_codegen)
        release_goals(Body2, L, Out, Body4),
        Head = r(L, Out, RV), Body = Body4
    ).

% release(home:P) and release(home:P/End): the bond at that port is let go
% politely (its partner's port set to null, as is this cell's)
release_goals(G, _, _, G) :- var(G), !.
release_goals(release(S), A, C, '$rd_release'(S, A, C)) :- !.
release_goals(carry(F, T), A, C, '$rd_site_carry'(F, T, A, C)) :- !.
release_goals(G, A, C, G1) :-
    member(G-F, [(X,Y)-',', (X;Y)-';', (X->Y)-'->', (X*->Y)-'*->']), !,
    release_goals(X, A, C, X1), release_goals(Y, A, C, Y1), G1 =.. [F, X1, Y1].
release_goals(\+ X, A, C, \+ X1) :- !, release_goals(X, A, C, X1).
release_goals(G, _, _, G).

pair_release_goals(G, _, _, _, _, G) :- var(G), !.
pair_release_goals(release(S), A, B, C, D, '$rd_release'(S, X, Y)) :- !,
    % (only the released cell's states: the other cell's fields stay out of the key)
    ( ( memberchk(S, [neighbor, neighbour]) ; nonvar(S), S = N:_, memberchk(N, [neighbor, neighbour]) ) -> X = B, Y = D ; X = A, Y = C ).
pair_release_goals(G, A, B, C, D, G1) :-
    member(G-F, [(X,Y)-',', (X;Y)-';', (X->Y)-'->', (X*->Y)-'*->']), !,
    pair_release_goals(X, A, B, C, D, X1), pair_release_goals(Y, A, B, C, D, Y1), G1 =.. [F, X1, Y1].
pair_release_goals(\+ X, A, B, C, D, \+ X1) :- !, pair_release_goals(X, A, B, C, D, X1).
pair_release_goals(G, _, _, _, _, G).

% each rate(E) in the body becomes RV = E; Found is true if there was one
rate_goals(G, _, G, false) :- var(G), !.
rate_goals(rate(E), RV, RV = E, true) :- !.
rate_goals(G, RV, G1, Found) :-
    member(G-F, [(X,Y)-',', (X;Y)-';', (X->Y)-'->', (X*->Y)-'*->']), !,
    rate_goals(X, RV, X1, F1), rate_goals(Y, RV, Y1, F2),
    G1 =.. [F, X1, Y1], ( (F1 == true ; F2 == true) -> Found = true ; Found = false ).
rate_goals(\+ X, RV, \+ X1, Found) :- !, rate_goals(X, RV, X1, Found).
rate_goals(G, _, G, false).

% dir(Dir) among the body's top-level goals: the direction (r/6), removed;
% none if absent (every direction, as r/5); elsewhere or twice, an error
dir_goal(Body, Line, Dir, Rest) :-
    rx_conj(Body, Gs),
    partition([G]>>(nonvar(G), G = dir(_)), Gs, Ds, Others),
    (   Ds == [] -> Dir = none
    ;   Ds = [dir(Dir)] -> true
    ;   rd_error(dir_twice, line(Line, 'a pair reaction has at most one dir(Dir)'))
    ),
    ( sub_term(X, Others), nonvar(X), X = dir(_) -> rd_error(dir_not_top_level, line(Line, 'dir(Dir) must be one of the body''s top-level goals')) ; true ),
    rx_list(Others, Rest).
rx_conj(G, [G]) :- var(G), !.
rx_conj((X, Y), L) :- !, rx_conj(X, LX), rx_conj(Y, LY), append(LX, LY, L).
rx_conj(true, []) :- !.
rx_conj(G, [G]).
rx_list([], true).
rx_list([G], G) :- !.
rx_list([G|Gs], (G, R)) :- rx_list(Gs, R).

% the qualifiers each form allows
check_qualifiers(pair, Body, Line) :-
    ( sub_term(X, Body), nonvar(X), X = tally(_, _) -> rd_error(qualifier_not_allowed, line(Line, 'tally is for site reactions (A => C)')) ; true ),
    true.
check_qualifiers(site, Body, Line) :-
    ( sub_term(X, Body), nonvar(X), X = dir(_) -> rd_error(qualifier_not_allowed, line(Line, 'dir is for pair reactions (A + B => C + D)')) ; true ),
    ( sub_term(X, Body), nonvar(X), X = carry(F, T), \+ ( home_side(F), home_side(T) )
    -> rd_error(qualifier_not_allowed, line(Line, 'a site reaction carries home ports only: carry(home:P, home:Q)')) ; true ),
    ( sub_term(X, Body), nonvar(X), X = release(S), \+ home_side(S)
    -> rd_error(qualifier_not_allowed, line(Line, 'a site reaction releases home ports only: release(home) or release(home:P)')) ; true ).
home_side(V) :- var(V), !, fail.
home_side(home:_).
home_side(home).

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
check_body(G, Defined, Line) :- inner_goal(G, I), !, check_body(I, Defined, Line).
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
body_call(G, Pol, Q, Pol2) :- inner_goal(G, I), !, body_call(I, Pol, Q, Pol2).
body_call(G, Pol, F/A, Pol) :- functor(G, F, A).

install_module(M, Terms, Defined) :- install_module(M, Terms, Defined, []).
install_module(M, Terms, Defined, Untabled) :-
    ( current_module(M) -> true
    ; tmp_file_stream(text, Tmp, S),
      format(S, ':- module(~q, []).~n', [M]),
      forall(member(I, ['$rd_gain'/2, '$rd_all_gain'/2, '$rd_swap'/0, '$rd_remove'/1, '$rd_reset_clock'/1, '$rd_effect'/1, '$rd_read'/3,
                        '$rd_carry'/7, '$rd_carry_unbound'/2, '$rd_release'/3, '$rd_site_carry'/4,
                        '$rd_self'/1, '$rd_locate'/3, '$rd_removed'/1, '$rd_cursor_at'/3, '$rd_measure'/3,
                        '$rd_count'/2, '$rd_recall'/2, '$rd_terminal'/1, '$rd_route'/6, '$rd_route'/7, '$rd_tally'/2,
                        '$rd_random_between'/3, '$rd_random_member'/2]),
             format(S, ':- import(rd_load:(~q)).~n', [I])),
      forall(member(P, Defined),
             ( memberchk(P, Untabled) -> format(S, ':- discontiguous ~q.~n', [P])
             ; format(S, ':- table ~q.~n:- discontiguous ~q.~n', [P, P]) )),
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
desugar_rates([t(r(A,B,C,D,R),Body0,Line,Names)|T], Defined-GameReach, [rc(r(A,B,C1,D1,R1),Body2,Line,Names)|T2]) :-
    wrap_negation(Body0, Body),
    ( atom(R) ->
        ( memberchk(rate/2, Defined) -> true ; rd_error(named_rate_without_rate_2, line(Line, R)) ),
        Body1 = (Body, rate(R, R1))
    ; R1 = R, Body1 = Body ),
    deferred_body(Body1, GameReach, A, B, C, D, C1, D1, Body2),
    desugar_rates(T, Defined-GameReach, T2).

% A reaction may not read or change the game (its board beyond the pair,
% cursors, terminals, meters): reactions see terminals only through key/2 and
% idle/1, and send them messages as side effects.
deferred_body(Body, GameReach, _, _, C, D, C, D, Body) :-
    conj_list(Body, Gs),
    (   member(G, Gs), reaches_game(G, GameReach)
    ->  rd_error(reaction_reads_the_game, G-'a reaction sees terminals only through key/2 and idle/1, and sends them gain/2, all_gain/2, swap and remove/1')
    ;   true ).
conj_list((X, Y), L) :- !, conj_list(X, L1), conj_list(Y, L2), append(L1, L2, L).
conj_list(X, [X]).
list_conj([], true).
list_conj([X], X) :- !.
list_conj([X|Xs], (X, Y)) :- list_conj(Xs, Y).
reaches_game(G, GameReach) :- body_call(G, _, Q, _), memberchk(Q, GameReach), !.

%!  model_time_bases(+Model, -Defs) is det.
%   The model's time_basis/3 declarations as Name-Expr, Expr over '$t'
%   (cached per model module).
model_time_bases(Model, Defs) :-
    model_module(Model, M),
    (   nb_current(rd_time_bases_cache, M-Defs0) -> Defs = Defs0
    ;   (   current_predicate(M:time_basis/3)
        ->  run_bounded(Model, findall(N-E, ( M:time_basis(N, T, E), T = '$t' ), Defs1), enumerate(time_basis/3))
        ;   Defs1 = [] ),
        forall(member(N-E, Defs1),
               (   atom(N), ground(E) -> true ; rd_error(bad_time_basis, N-E) )),
        findall(N, member(N-_, Defs1), Ns), msort(Ns, NsS),
        ( append(_, [N1, N2|_], NsS), N1 == N2 -> rd_error(duplicate_time_basis, N1) ; true ),
        % (by name: the tabled time_basis/3 gives its answers in an order
        % that varies from one run to the next, and the cache keys hold the
        % bases; every use looks a basis up by name)
        keysort(Defs1, Defs2),
        nb_setval(rd_time_bases_cache, M-Defs2), Defs = Defs2 ).

%!  first_answer(+Model, +Goal, -Found) is semidet.
%   Goal's first answer (binding Goal), found depth first clause by clause
%   through the model's predicates without their tables: a tabled call
%   lists every answer before the first, which for a predicate of the
%   states is every state. A clause with a cut is called as it is.
first_answer(Model, Goal, true) :-
    model_module(Model, M), model_hclauses(Model, hclauses(HCs, _)),
    once(fa_solve(M, HCs, Goal)).
fa_solve(_, _, true) :- !.
fa_solve(M, HCs, (A, B)) :- !, fa_solve(M, HCs, A), fa_solve(M, HCs, B).
fa_solve(M, HCs, (C -> T ; E)) :- !, ( fa_solve(M, HCs, C) -> fa_solve(M, HCs, T) ; fa_solve(M, HCs, E) ).
fa_solve(M, HCs, (A ; B)) :- !, ( fa_solve(M, HCs, A) ; fa_solve(M, HCs, B) ).
fa_solve(M, HCs, \+ G) :- !, \+ fa_solve(M, HCs, G).
fa_solve(M, HCs, G) :-
    callable(G), functor(G, F, N), functor(H0, F, N),
    (   memberchk(hc(H0, _, _), HCs), \+ ( member(hc(H1, B1, _), HCs), functor(H1, F, N), sub_term(X, B1), X == ! )
    ->  member(hc(H, B, _), HCs), functor(H, F, N), copy_term(H-B, G-B2), fa_solve(M, HCs, B2)
    ;   call(M:G) ).

%!  run_bounded(+Model, :Goal, +What)
%   Run Goal once (deterministically, it is normally a findall) under the
%   model's compile-time inference budget. Exceeding it is a rejection.
run_bounded(model(_,_,_,Opts,_), Goal, What) :-
    option_default(inference_limit(Lim), Opts, 50_000_000),
    option_default(total_inference_limit(Tot), Opts, 4_000_000_000),
    statistics(inferences, I0),
    call_with_inference_limit(Goal, Lim, Res),
    ( Res == inference_limit_exceeded -> rd_error(compile_budget_exceeded, What-Lim) ; true ),
    % the whole compilation is also bounded (the spec's I_max)
    statistics(inferences, I1),
    ( nb_current(rd_inferences, U0) -> true ; U0 = 0 ),
    U is U0 + I1 - I0, nb_setval(rd_inferences, U), nb_setval(rd_total_inference_limit, Tot),
    ( U =< Tot -> true ; rd_error(compile_budget_exceeded_total, What-used(U, Tot)) ).

%!  add_inferences(+N, +What)
%   A result taken from the compile cache (lib/rd_cache.pl) counts the
%   inferences its computation counted, so whether a compile stays within
%   its budget does not depend on what the cache holds.
add_inferences(N, What) :-
    ( nb_current(rd_inferences, U0) -> true ; U0 = 0 ),
    U is U0 + N, nb_setval(rd_inferences, U),
    ( nb_current(rd_total_inference_limit, Tot) -> true ; Tot = 4_000_000_000 ),
    ( U =< Tot -> true ; rd_error(compile_budget_exceeded_total, What-used(U, Tot)) ).

option_default(Opt, Opts, Default) :-
    ( memberchk(Opt, Opts) -> true ; arg(1, Opt, Default) ).

% The built-in goals, as clauses in every model module.
%
% In a reaction (side effects of a proof, messages to terminals, never state
% the simulation reads): gain(Meter, N) to the terminal whose cursor is at A,
% all_gain(Meter, N) to every terminal, swap (the cursors at A and B change
% places), remove(source) and remove(target) (the cursor at A, or at B, is
% removed); and in a rate, tally/2 (site reactions), key/2 and idle/1.
%
% In a terminal's script or a world timer (begin/0, happen/3, paint/3), which
% run while the game is played: write/3, spray/6, place(T, X, Y), remove_cursor(T),
% respawn(T, X, Y, S), press(T, Key), release(T, Key), store(Key, Value), restart,
% gain(T, M, N), all_gain/2, say/1, pause/1 and finish/1 are effects; read/3,
% count_type/2, stage/1, self(T), locate(T, X, Y), removed(T),
% cursor_at(X, Y, T) and measure(T, M, V) read the game as it is.
builtin_clause(gain(Me, N), '$rd_gain'(Me, N)).
builtin_clause(all_gain(Me, N), '$rd_all_gain'(Me, N)).
builtin_clause(swap, '$rd_swap').
builtin_clause(carry(F, T), '$rd_carry_unbound'(F, T)).   % (in an r/6 reaction it is '$rd_carry'/7: dir_rclauses)
builtin_clause(remove(W), '$rd_remove'(W)).
builtin_clause(reset_clock(W), '$rd_reset_clock'(W)).   % (the cell's clock restarts as if its state changed)
builtin_clause(write(X, Y, S), '$rd_effect'(write(X, Y, S))).
builtin_clause(place(T, X, Y), '$rd_effect'(place(T, X, Y))).
builtin_clause(remove_cursor(T), '$rd_effect'(remove_cursor(T))).
builtin_clause(respawn(T, X, Y, S), '$rd_effect'(respawn(T, X, Y, S))).
builtin_clause(press(T, K), '$rd_effect'(press(T, K))).
builtin_clause(release(T, K), '$rd_effect'(release(T, K))).
builtin_clause(store(K, V), '$rd_effect'(store(K, V))).
builtin_clause(restart, '$rd_effect'(restart)).
builtin_clause(spray(P, X1, Y1, X2, Y2, S), '$rd_effect'(spray(P, X1, Y1, X2, Y2, S))).
builtin_clause(gain(T, Me, N), '$rd_effect'(gain(T, Me, N))).
builtin_clause(say(T), '$rd_effect'(say(T))).
builtin_clause(pause(T), '$rd_effect'(pause(T))).
builtin_clause(finish(T), '$rd_effect'(finish(T))).
builtin_clause(read(X, Y, S), '$rd_read'(X, Y, S)).
builtin_clause(self(T), '$rd_self'(T)).
builtin_clause(locate(T, X, Y), '$rd_locate'(T, X, Y)).
builtin_clause(removed(T), '$rd_removed'(T)).
builtin_clause(cursor_at(X, Y, T), '$rd_cursor_at'(X, Y, T)).
builtin_clause(measure(T, M, V), '$rd_measure'(T, M, V)).
builtin_clause(count_type(P, N), '$rd_count'(P, N)).
builtin_clause(recall(K, V), '$rd_recall'(K, V)).  % (the script's memory: its terminal's, or the world's)
builtin_clause(terminal(T), '$rd_terminal'(T)).    % (the terminals, in the order they joined)
builtin_clause(route(X0, Y0, X1, Y1, F, Ds), '$rd_route'(X0, Y0, X1, Y1, F, Ds)).   % (a shortest path's directions over cells matching F)
builtin_clause(route(X0, Y0, X1, Y1, F, S, Ds), '$rd_route'(X0, Y0, X1, Y1, F, S, Ds)).   % (the same, stepping only in the directions S)
% random numbers: while the game plays, from its seeded script generator (so
% a script draws the same in Prolog and in the game's own interpreter, and
% replays); otherwise SWI-Prolog's
builtin_clause(random_between(L, H, X), '$rd_random_between'(L, H, X)).
builtin_clause(random_member(X, Xs), '$rd_random_member'(X, Xs)).
builtin_clause(tally(P, N), '$rd_tally'(P, N)).    % (in a site reaction: neighbours in a state)
builtin_clause(key(K, G), G = '$key'(K)).          % (in a rate: 1 where a cursor's terminal has key K active)
builtin_clause(idle(G), G = '$idle').              % (in a rate: 1 where no cursor is)
builtin_goal(F/A) :- builtin_clause(G, _), functor(G, F, A).
% the goals of reactions; every other built-in reads or changes the game
reaction_goal(gain/2). reaction_goal(all_gain/2). reaction_goal(swap/0). reaction_goal(remove/1).
reaction_goal(tally/2). reaction_goal(key/2). reaction_goal(idle/1). reaction_goal(carry/2).
reaction_goal(reset_clock/1).
% the qualifiers the reaction syntax translates (reaction/5): no model defines them
qualifier_goal(dir/1). qualifier_goal(rate/1). qualifier_goal(release/1).
game_goal(F/A) :- builtin_goal(F/A), \+ reaction_goal(F/A).
game_effect(write(_, _, _)). game_effect(place(_, _, _)). game_effect(remove_cursor(_)).
game_effect(gain(_, _, _)). game_effect(spray(_, _, _, _, _, _)). game_effect(say(_)).
game_effect(respawn(_, _, _, _)). game_effect(press(_, _)). game_effect(release(_, _)).
game_effect(store(_, _)). game_effect(restart). game_effect(pause(_)). game_effect(finish(_)).

'$rd_effect'(E) :- ( board_hook(_) -> true ; rd_error(game_effect_outside_a_script, E) ), rd_effect(E).

% Reactions are tabulated before the game runs, so their effects are
% messages to terminals only.
no_game_effects(Es, Where) :-
    ( member(E, Es), game_effect(E) -> rd_error(game_effect_outside_a_trigger, Where-E) ; true ).

% The board, the cursors and the meters exist only while a game is played:
% rd_play sets the hook rd_load:board_hook/1 to the module that reaches them.
:- dynamic board_hook/1.
'$rd_read'(X, Y, S) :- game_hook(read(X, Y, S), H), H:board_read(X, Y, S).
'$rd_self'(T) :- game_hook(self(T), H), H:board_self(T).
'$rd_locate'(T, X, Y) :- game_hook(locate(T, X, Y), H), H:board_locate(T, X, Y).
'$rd_removed'(T) :- game_hook(removed(T), H), H:board_removed(T).
'$rd_cursor_at'(X, Y, T) :- game_hook(cursor_at(X, Y, T), H), H:board_cursor_at(X, Y, T).
'$rd_measure'(T, M, V) :- game_hook(measure(T, M, V), H), H:board_measure(T, M, V).
'$rd_count'(P, N) :- game_hook(count_type(P, N), H), H:board_count(P, N).
'$rd_recall'(K, V) :- game_hook(recall(K, V), H), H:board_recall(K, V).
'$rd_terminal'(T) :- game_hook(terminal(T), H), H:board_terminal(T).
'$rd_random_between'(L, H, X) :- ( board_hook(Hk) -> Hk:board_random(L, H, X) ; random_between(L, H, X) ).
'$rd_random_member'(X, Xs) :-
    is_list(Xs), length(Xs, N), N > 0, N1 is N - 1, '$rd_random_between'(0, N1, I), nth0(I, Xs, X).
'$rd_route'(X0, Y0, X1, Y1, F, Ds) :- game_hook(route(X0, Y0, X1, Y1, F, Ds), H), H:board_route(X0, Y0, X1, Y1, F, all, Ds).
'$rd_route'(X0, Y0, X1, Y1, F, S, Ds) :- game_hook(route(X0, Y0, X1, Y1, F, S, Ds), H), H:board_route(X0, Y0, X1, Y1, F, S, Ds).

% tally(Pattern, N) in a site reaction, while lib/rd_site.pl tabulates it for
% one count per known pattern: N is the count of the pattern (a variant of
% it); a pattern not yet known counts 0 and is recorded, also where the
% proof then fails (a body that needs a count above 0, which this first
% pass cannot give, must still make its pattern known: '$rd_tally_seen')
'$rd_tally'(P, N) :-
    (   nb_current('$rd_tally', tally(Pats, Ns, New))
    ->  (   nth0(I, Pats, Q), Q =@= P -> nth0(I, Ns, N)
        ;   N = 0, copy_term(P, P1), b_setval('$rd_tally', tally(Pats, Ns, [P1|New])),
            ( nb_current('$rd_tally_seen', S0) -> true ; S0 = [] ), nb_setval('$rd_tally_seen', [P1|S0]) )
    ;   rd_error(tally_outside_a_site_reaction, tally(P, N)) ).
game_hook(G, H) :- ( board_hook(H) -> true ; rd_error(game_read_outside_a_trigger, G) ).

%!  with_effects(:Goal, -Effects)
%   Run Goal, and return the side effects of the proof found, sorted:
%   gain(Meter, Total) and all_gain(Meter, Total) per meter (the amounts
%   summed), swap, remove(source), remove(target), and in a script its
%   effects. The record is a backtrackable global, so each proof has exactly
%   the effects on its path.
with_effects(Goal, Effects) :-
    b_setval('$rd_effects', []),
    call(Goal),
    b_getval('$rd_effects', E0),
    (   E0 == [] -> Effects = []
    ;   reverse(E0, E1),
        % (plain loops: this runs for every proof the compiler makes, and
        % a findall costs a cleanup handler each in some Prolog builds)
        effect_gains(E1, G0, A0), msort(G0, G1), sum_gains(G1, Gains), msort(A0, A1), sum_gains(A1, AllGains),
        tagged_gains(Gains, gain, GEs), tagged_gains(AllGains, all_gain, AEs),
        include(kept_effect, E1, Os),
        append([GEs, AEs, Os], E2), sort(E2, Effects) ).
effect_gains([], [], []).
effect_gains([E|Es], G, A) :-
    (   copy_term(E, gain(M, N)) -> G = [M-N|G1], A = A1
    ;   copy_term(E, all_gain(M, N)) -> G = G1, A = [M-N|A1]
    ;   G = G1, A = A1 ),
    effect_gains(Es, G1, A1).
tagged_gains([], _, []).
tagged_gains([M-N|Ps], T, [E|Es]) :- E =.. [T, M, N], tagged_gains(Ps, T, Es).
kept_effect(E) :- ( E == swap ; E = remove(_) ; E = reset_clock(_) ; E = bondfix(_, _, _, _, _, _) ; E = bondsym(_, _, _, _, _, _) ; game_effect(E) ), !.
sum_gains([], []).
sum_gains([M-N|T], Out) :-
    ( atom(M), number(N) -> true ; rd_error(gain_needs_a_meter_and_a_number, gain(M, N)) ),
    ( T = [M-N2|T2] -> N3 is N + N2, sum_gains([M-N3|T2], Out) ; Out = [M-N|Out1], sum_gains(T, Out1) ).

'$rd_gain'(M, N) :-
    ( board_hook(_) -> rd_error(gain_2_outside_a_reaction, gain(M, N)-'a script names its terminal: gain(T, M, N)') ; true ),
    rd_effect(gain(M, N)).
'$rd_all_gain'(M, N) :- rd_effect(all_gain(M, N)).
'$rd_swap' :- ( board_hook(_) -> rd_error(swap_outside_a_reaction, swap) ; rd_effect(swap) ).
% reset_clock(home), reset_clock(neighbor): when the outcome fires, that
% cell's clock restarts as if its state had changed (a declared clock starts
% a new delay), though its state may not have: the clock is part of the
% state. Nothing on kernels without clocks.
'$rd_reset_clock'(W0) :-
    ( memberchk(W0-W, [home-home, neighbor-neighbour, neighbour-neighbour]) -> true
    ; rd_error(reset_clock_needs_home_or_neighbor, reset_clock(W0)) ),
    ( board_hook(_) -> rd_error(reset_clock_outside_a_reaction, reset_clock(W0)) ; true ),
    rd_effect(reset_clock(W)).
'$rd_remove'(W) :-
    ( memberchk(W, [source, target]) -> true ; rd_error(remove_needs_source_or_target, remove(W)) ),
    ( board_hook(_) -> rd_error(remove_outside_a_reaction, remove(W)-'a script removes its cursor: remove_cursor(T)') ; true ),
    rd_effect(remove(W)).
% In a reaction or a command the effects belong to the proof (backtrackable).
% In a trigger they are performed as Prolog output is, in the order they are
% called and kept on backtracking, so effects inside forall/2 count.
:- dynamic trigger_effect/1.
rd_effect(E) :-
    (   board_hook(_) -> assertz(trigger_effect(E))
    ;   ( nb_current('$rd_effects', L) -> true ; L = [] ),
        b_setval('$rd_effects', [E|L]) ).

% the built-ins and the predicates that reach them through the call graph
gain_callers(Terms, Defined, Callers) :-
    findall(P-Q, ( member(t(H,B,_,_), Terms), functor(H, F, A), P = F/A,
                   body_call(B, _, Q, _), ( memberchk(Q, Defined) ; random_goal(Q) ) ), Es0),
    sort(Es0, Es),
    findall(P, ( builtin_goal(P) ; random_goal(P) ), Bs), gain_reach(Bs, Es, Callers).
% (a predicate drawing random numbers gives a fresh answer at each call)
random_goal(random_between/3). random_goal(random_member/2).

% The predicates reached from scripts (begin/0, happen/3, paint/3) and from
% nothing else: not from reactions, cell/1, display or any other declaration.
script_only(Terms, Defined, Only) :- only_from([begin/0, happen/3, paint/3], Terms, Defined, Only).
% the predicates reached only from Entries (and not themselves entries)
only_from(Scripts, Terms, Defined, Only) :-
    findall(P-Q, ( member(t(H,B,_,_), Terms), functor(H, F, A), P = F/A,
                   body_call(B, _, Q, _), memberchk(Q, Defined) ), Es0), sort(Es0, Es),
    called_preds(Terms, Called),
    findall(P, ( member(t(H,_,_,_), Terms), functor(H, F, A), P = F/A, \+ memberchk(P, Scripts),
                 \+ ord_memberchk(P, Called) ), Others0), sort(Others0, Others),
    reach(Scripts, Es, FromScripts), reach(Others, Es, FromOthers),
    findall(P, ( member(P, FromScripts), \+ memberchk(P, FromOthers), \+ memberchk(P, Scripts) ), Only).
% the helpers: the predicates some clause body calls (so not entry points)
called_preds(Terms, Called) :-
    findall(P, ( member(t(_,B,_,_), Terms), body_call(B, _, P, _) ), Ps), sort(Ps, Called).
reach(Set, Es, Out) :-
    findall(Q, ( member(P-Q, Es), memberchk(P, Set), \+ memberchk(Q, Set) ), New0), sort(New0, New),
    ( New == [] -> Out = Set ; append(Set, New, Set1), reach(Set1, Es, Out) ).
gain_reach(Set, Es, Out) :-
    findall(P, ( member(P-Q, Es), memberchk(Q, Set), \+ memberchk(P, Set) ), New0), sort(New0, New),
    ( New == [] -> Out = Set ; append(Set, New, Set1), gain_reach(Set1, Es, Out) ).

% input(Name, _) goals anywhere in a body
input_goal(V, _) :- var(V), !, fail.
input_goal(input(N, _), N) :- !.
input_goal(G, N) :- control(G), G =.. [_|As], member(A, As), input_goal(A, N).

% Top-level goals of a clause body (conjunctions flattened).
conj_goals(B, [B]) :- var(B), !.
conj_goals((A, B), Gs) :- !, conj_goals(A, G1), conj_goals(B, G2), append(G1, G2, Gs).
conj_goals(G, [G]).

%% Progress ---------------------------------------------------------------
%
% rd_progress(Stage) marks the start of a stage of the compile and
% rd_progress(Stage, Done, Total) a count within it. Nothing is printed
% unless the flag rd_progress is true (the browser's compiler sets it, and
% its worker passes the lines on to the page as they are written). A count
% is printed when it moves by a twentieth of its total, or reaches it.
rd_progress(Stage) :-
    (   nb_current(rd_progress, true)
    ->  format(user_error, "%%rdc-progress ~w 0 0~n", [Stage]), flush_output(user_error), nb_setval(rd_progress_step, -1)
    ;   true ).
% legal_state(+M, +S): some state cell/1 allows matches S (on the cell
% type where it is exact, rd_type type_legal/3: a state with open fields
% is then never searched for; else through '$rd_legal'/1 when there is
% one; it binds nothing). A ground state is
% tested by the untabled '$rd_cell'/1 directly: a table per ground state
% is a table per state (the game's keys visit a quarter of a million of
% Pipeline's, 78 MB of tables), and a test of a ground state is a check
% rather than a search.
legal_state(M, S) :-
    (   catch(rd_type:type_legal(M, S, L), type_legal_inexact, fail) -> L == true
    ;   current_predicate(M:'$rd_legal'/1)
    ->  ( ground(S) -> \+ \+ M:'$rd_cell'(S) ; \+ \+ M:'$rd_legal'(S) )
    ;   \+ \+ M:cell(S) ).

% rd_stage(Label): with the environment variable RDC_STAGES set, the CPU
% seconds since the previous mark and the global stack in use, on stderr
% (RDC_STAGES=gc collects garbage first; RDC_STAGES=cp also counts the
% choice points left, by predicate, which keep what came before alive)
rd_stage(Label) :-
    (   getenv('RDC_PROF', PS0)
    ->  atomic_list_concat(PSs, ',', PS0), term_to_atom(Label, LA),
        forall(( member(PS, PSs), atomic_list_concat([A, B], ':', PS) ),
               ( ( LA == A -> profiler(_, cputime) ; true ),
                 ( LA == B -> profiler(_, false), format("==== ~w~n", [PS]), show_profile([top(150), cumulative(true)]), show_profile([top(60), cumulative(false)]), reset_profiler ; true ) ))
    ;   true ),
    (   getenv('RDC_STAGES', _)
    ->  ( getenv('RDC_STAGES', gc) -> garbage_collect ; true ),
        statistics(cputime, T), ( nb_current(rd_stage_t, T0) -> true ; T0 = 0 ), nb_setval(rd_stage_t, T),
        statistics(globalused, G), D is T - T0, GM is G / 1048576,
        statistics(stack, St), StM is St / 1048576,
        ( catch(statistics(table_space_used, TS), _, fail) -> TSM is TS / 1048576 ; TSM = 0 ),
        get_time(Now), Wall is integer(Now),
        format(user_error, "%%rdc-stage ~w ~3f s (global ~1f MB, stacks ~1f MB, tables ~1f MB, at ~w)~n", [Label, D, GM, StM, TSM, Wall]),
        ( getenv('RDC_STAGES', cp) -> prolog_current_choice(Ch), choice_count(Ch, 0, NCh), format(user_error, "%%rdc-choices ~w ~w~n", [Label, NCh]),
          findall(PI-PPI, ( choice_in(Ch, C1), prolog_choice_attribute(C1, frame, F), catch(prolog_frame_attribute(F, predicate_indicator, PI), _, fail), ( catch((prolog_frame_attribute(F, parent, PF), prolog_frame_attribute(PF, parent, PF2), prolog_frame_attribute(PF2, predicate_indicator, PPI)), _, fail) -> true ; PPI = none ) ), PIs), msort(PIs, S), clumped_pairs(S, Cl), format(user_error, "   ~w~n", [Cl]) ; true )
    ;   true ).
choice_in(Ch, Ch).
choice_in(Ch, C) :- prolog_choice_attribute(Ch, parent, P), choice_in(P, C).
clumped_pairs([], []).
clumped_pairs([X|Xs], [X-N|R]) :- take_eq(X, Xs, 1, N, Rest), clumped_pairs(Rest, R).
take_eq(X, [Y|Ys], N0, N, R) :- Y == X, !, N1 is N0 + 1, take_eq(X, Ys, N1, N, R).
take_eq(_, R, N, N, R).
choice_count(Ch, N0, N) :-
    ( prolog_choice_attribute(Ch, parent, P) -> N1 is N0 + 1, choice_count(P, N1, N) ; N = N0 ).
rd_progress(Stage, Done, Total) :-
    (   nb_current(rd_progress, true), Total > 0
    ->  Step is Done * 20 // Total,
        (   ( Done =:= Total ; \+ nb_current(rd_progress_step, Step) )
        ->  nb_setval(rd_progress_step, Step),
            format(user_error, "%%rdc-progress ~w ~w ~w~n", [Stage, Done, Total]), flush_output(user_error)
        ;   true )
    ;   true ).

%% Bonds --------------------------------------------------------------------
%
% A directed bond joins an out port of one cell to an in port of a
% neighbour (spec/polymer-proposal.md). A port is a field of a state holding
% a direction or null, declared by bond_dir(Pair, State, Dir, End), End in or
% out; ports come in named pairs (a monomer's prev and next), and
% bond_type(Pair, Type) says which pairs may meet (the same type).
%
% carry(From:Pair, To:Pair1), in an r/6 reaction (From and To each home or
% neighbour): the bonds at Pair of the From cell before the reaction are at
% Pair1 of the To cell after it (Pair/End for one end). The output's port is
% bound to the bond's new direction, the partner's end is redirected to it
% when the outcome fires (an effect, bondfix/6, which also checks that the
% partner's pair may meet Pair1's kind and that its new state is legal,
% else the outcome does not happen; a partner that does not point back is no
% bond, and the To cell's port is reset to null instead), and a bond that would
% stretch makes the outcome impossible: its partner is no longer a
% neighbour of To, or To's port cannot hold the new direction (no legal
% state has it there, as when cell/1 allows a port only orthogonal
% directions on the Moore world). A bond to the other cell of the pair is not carried (the
% outcome is impossible); a null port stays null.

% carry/2 goals in an r/6 body, given the clause's states and direction
bond_goals(G, _, G) :- var(G), !.
bond_goals((X, Y), C, (X1, Y1)) :- !, bond_goals(X, C, X1), bond_goals(Y, C, Y1).
bond_goals((X ; Y), C, (X1 ; Y1)) :- !, bond_goals(X, C, X1), bond_goals(Y, C, Y1).
bond_goals((X -> Y), C, (X1 -> Y1)) :- !, bond_goals(X, C, X1), bond_goals(Y, C, Y1).
bond_goals(carry(F, T), c(A, B, C, E, D), '$rd_carry'(F, T, A, B, C, E, D)) :- !.
bond_goals(G, _, G).

'$rd_carry_unbound'(F, T) :- rd_error(carry_outside_r6, carry(F, T)-'carry/2 needs a direction: use it in an r/6 reaction').

:- module_transparent('$rd_carry'/7).
'$rd_carry'(From0, To0, A, B, C, E, D) :-
    context_module(M),
    rd_load:carry_side(From0, FromS, P0, Ends0), rd_load:carry_side(To0, ToS, P1, Ends1),
    ( Ends0 == all -> Ends = [in, out] ; Ends = Ends0 ),
    ( Ends1 == all -> true ; Ends1 == Ends -> true ; rd_error(carry_ends_differ, carry(From0, To0)) ),
    rd_load:side_state(FromS, A, B, S0), rd_load:side_state(ToS, C, E, S1),
    M:offset(D, d(MX, MY)),
    rd_load:side_pos(FromS, MX, MY, FX, FY), rd_load:side_pos(ToS, MX, MY, TX, TY),
    rd_load:carry_ends(Ends, M, P0, S0, FromS, FX, FY, P1, S1, TX, TY, MX, MY).
% release(home:P[/End]) in a site reaction, and release(home:P[/End]) or
% release(neighbor:P[/End]) in a pair reaction: each port of the pair P (or
% the one end) that holds a direction lets its bond go: the output's port is
% null, and when the outcome fires the partner's port that points back is
% set to null too (bondfix with New null; a partner that does not point back
% is left alone). release(home) and release(neighbor) let go of every port
% the cell has. The release is best effort: a partner whose new state
% cell/1 rules out, or that is the pair's other cell (whose new state the
% outcome gives), keeps its port (rd_codegen bond_partner). The released
% ports are read from the states, so they are keys of the table.
:- module_transparent('$rd_release'/3).
'$rd_release'(Spec, S0, S1) :-
    context_module(M),
    (   ( Spec == home ; nonvar(Spec), Spec = home:_ ) -> Side = home
    ;   ( memberchk(Spec, [neighbor, neighbour]) ; nonvar(Spec), Spec = N:_, memberchk(N, [neighbor, neighbour]) ) -> Side = neighbour
    ;   rd_error(bad_release, Spec-'release(home), release(neighbor), or release(Side:Pair), release(Side:Pair/End)') ),
    ( current_predicate(M:bond_dir/4) -> true ; rd_error(release_without_bonds, Spec-'release/1 lets go of bonds, and the model declares none (bond_dir/4)') ),
    rd_load:release_spec(M, Spec, Side, S0, S1).
release_spec(M, Spec, Side, S0, S1) :-
    (   nonvar(Spec), Spec = _:P/End0 -> Ps = [P], Ends = [End0]
    ;   nonvar(Spec), Spec = _:P -> Ps = [P], Ends = [in, out]
    ;   findall(P, M:bond_dir(P, S0, _, _), Ps0), sort(Ps0, Ps), Ends = [in, out] ),
    release_pairs(Ps, Ends, M, Side, S0, S1).
release_pairs([], _, _, _, _, _).
release_pairs([P|Ps], Ends, M, Side, S0, S1) :- release_ends(Ends, M, P, Side, S0, S1), release_pairs(Ps, Ends, M, Side, S0, S1).
release_ends([], _, _, _, _, _).
release_ends([End|Es], M, P, Side, A, C) :-
    (   M:bond_dir(P, A, D0, End)
    ->  ( var(D0) -> ( D0 = null ; M:direction(D0) ) ; true ),
        ( M:bond_dir(P, C, CP, End) -> CP = null ; true ),    % (an output with the port holds null there)
        (   D0 == null -> true
        ;   M:offset(D0, d(OX, OY)), BX is -OX, BY is -OY, M:offset(Back, d(BX, BY)),
            ( End == out -> PEnd = in ; PEnd = out ),
            ( current_predicate(M:bond_type/2), M:bond_type(P, Kind0) -> Kind = Kind0 ; Kind = P ),
            rd_effect(bondfix(Side, D0, PEnd, Back, null, rep(Kind, Side, P))) )
    ;   true ),
    release_ends(Es, M, P, Side, A, C).

% carry(home:P, home:Q) in a site reaction: the bonds at P are at Q of the
% output (a port renamed, the bond staying put): the partner keeps its
% port, its kind is checked against Q's, and a partner that does not point
% back leaves Q null (the repair)
:- module_transparent('$rd_site_carry'/4).
'$rd_site_carry'(F, T, A, C) :-
    context_module(M),
    rd_load:carry_side(F, home, P0, Ends0), rd_load:carry_side(T, home, P1, Ends1),
    ( Ends0 == all -> Ends = [in, out] ; Ends = Ends0 ),
    ( Ends1 == all -> true ; Ends1 == Ends -> true ; rd_error(carry_ends_differ, carry(F, T)) ),
    rd_load:site_carry_ends(Ends, M, P0, P1, A, C).
site_carry_ends([], _, _, _, _, _).
site_carry_ends([End|Es], M, P0, P1, A, C) :-
    (   M:bond_dir(P0, A, D0, End)
    ->  M:bond_dir(P1, C, D0, End),
        (   D0 == null -> true
        ;   M:offset(D0, d(OX, OY)), BX is -OX, BY is -OY, M:offset(Back, d(BX, BY)),
            ( End == out -> PEnd = in ; PEnd = out ),
            ( current_predicate(M:bond_type/2), M:bond_type(P1, Kind0) -> Kind = Kind0 ; Kind = P1 ),
            rd_effect(bondfix(home, D0, PEnd, Back, Back, rep(Kind, home, P1))) )
    ;   true ),
    site_carry_ends(Es, M, P0, P1, A, C).

carry_ends([], _, _, _, _, _, _, _, _, _, _, _, _).
carry_ends([End|Es], M, P0, S0, FromS, FX, FY, P1, S1, TX, TY, MX, MY) :-
    carry_end(M, End, P0, S0, FromS, FX, FY, P1, S1, TX, TY, MX, MY),
    carry_ends(Es, M, P0, S0, FromS, FX, FY, P1, S1, TX, TY, MX, MY).

carry_side(S0:P/End, S, P, [End]) :- !, carry_where(S0), side_name(S0, S).
carry_side(S0:P, S, P, all) :- !, carry_where(S0), side_name(S0, S).
carry_side(X, _, _, _) :- rd_error(bad_carry, X-'home:Pair or neighbor:Pair (or Pair/in, Pair/out)').
side_name(neighbor, neighbour) :- !.        % (the American spelling, as models write it)
side_name(S, S).
carry_where(home) :- !.
carry_where(neighbour) :- !.
carry_where(neighbor) :- !.
carry_where(X) :- rd_error(bad_carry, X-'home or neighbor').
side_state(home, A, _, A).
side_state(neighbour, _, B, B).
side_pos(home, _, _, 0, 0).
side_pos(neighbour, MX, MY, MX, MY).

% one end: a port the From state does not have is no bond to carry
carry_end(M, End, P0, S0, FromS, FX, FY, P1, S1, TX, TY, MX, MY) :-
    (   M:bond_dir(P0, S0, D0, End)
    ->  (   var(D0)
        ->  % the port is a pass-through field (rd_analyze classify): the
            % output's port is that field through carry's direction map,
            % and the fix-up reads the direction when the outcome fires
            % (stretched bonds and illegal states are refused then)
            M:offset(Dir, d(MX, MY)),
            M:bond_dir(P1, S1, X, End), X = '$cmap'(D0, FromS, ToS, Dir),
            ( TX =:= 0, TY =:= 0 -> ToS = home ; ToS = neighbour ),
            ( End == out -> PEnd = in ; PEnd = out ),
            ( current_predicate(M:bond_type/2), M:bond_type(P1, Kind0) -> Kind = Kind0 ; Kind = P1 ),
            rd_effect(bondsym(FromS, D0, PEnd, ToS, Dir, rep(Kind, ToS, P1)))
        ;   D0 == null
        ->  M:bond_dir(P1, S1, null, End)
        ;   M:offset(D0, d(OX, OY)),
            PX is FX + OX, PY is FY + OY,                       % the partner, from home
            \+ ( PX =:= 0, PY =:= 0 ), \+ ( PX =:= MX, PY =:= MY ),
            VX is PX - TX, VY is PY - TY,                       % from To
            M:offset(D1, d(VX, VY)),                            % (fails: stretched)
            M:bond_dir(P1, S1, D1, End),
            legal_state(M, S1),                                   % the port can hold it (fails: stretched)
            BX is -OX, BY is -OY, M:offset(Back, d(BX, BY)),    % the partner's end points back
            WX is -VX, WY is -VY, M:offset(New, d(WX, WY)),     % and will point at To
            ( End == out -> PEnd = in ; PEnd = out ),
            ( current_predicate(M:bond_type/2), M:bond_type(P1, Kind0) -> Kind = Kind0 ; Kind = P1 ),
            ( TX =:= 0, TY =:= 0 -> ToS1 = home ; ToS1 = neighbour ),
            rd_effect(bondfix(FromS, D0, PEnd, Back, New, rep(Kind, ToS1, P1))) )
    ;   true ).
