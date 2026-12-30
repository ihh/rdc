/** <module> rdc: compile a reaction-diffusion Prolog model to WebAssembly.

    swipl rdc.pl -- MODEL.pl OUTDIR [--summary] [--check] [--vectors N|all] [--no-unfold]

Writes OUTDIR/model.wasm and OUTDIR/model.json. Rejections exit with status 1
and a diagnostic naming the clause and the failed obligation.
*/
:- use_module(lib/rd_load).
:- use_module(lib/rd_type).
:- use_module(lib/rd_ref).
:- use_module(lib/rd_analyze).
:- use_module(lib/rd_unfold).
:- use_module(lib/rd_check).
:- use_module(lib/rd_codegen).
:- use_module(lib/rd_color).
:- use_module(lib/rd_tools).
:- use_module(lib/rd_game).
:- use_module(lib/rd_bond).
:- use_module(lib/rd_agent).
:- use_module(lib/rd_repl).
:- use_module(lib/rd_play).
:- use_module(lib/rd_site).
:- use_module(lib/rd_hood).
:- use_module(lib/rd_dir).
:- use_module(lib/rd_clock).
:- use_module(lib/rd_mf).
:- use_module(lib/rd_drift).
:- use_module(lib/rd_cache).
:- use_module(lib/rd_json).
:- use_module(library(http/json)).
:- use_module(library(main)).

:- initialization(main, main).

main(Argv) :-
    set_prolog_flag(encoding, utf8),          % files are UTF-8 whatever the locale (LANG unset, in a container)
    argv_options(Argv, Pos, Opts),
    ( Pos = [Model, Out] -> true
    ; format(user_error, "usage: swipl rdc.pl -- MODEL.pl OUTDIR [--summary] [--check] [--vectors=N|all] [--no-unfold] [--no-merge] [--max-merge=N] [--no-classes] [--no-derived] [--profile] [--no-cache] [--world=NAME|FILE] [--trace] [--clocked] [--kernel=auto|uniformized|clocked] [--no-harmonic] [--basis] [--no-basis] [--epoch-batch=B] [--exact-epochs] [--layout=packed|aligned|auto] [--wide] [--max-width=N] [--ir-check] [--dispatch=a] [--lower=table|code|auto] [--lower-lines=L1,L2] [--lower-above=N] [--keys=latest|independent]~n", []),
      halt(2) ),
    catch(compile(Model, Out, Opts), rd(Kind, Detail),
          ( format(user_error, "REJECTED: ~w~n  ~W~n", [Kind, Detail, [quoted(true), max_depth(12)]]), halt(1) )).

compile(Model, Out, Opts) :-
    ( memberchk(trace(true), Opts) -> setenv('RDC_TRACE', 1) ; true ),
    nb_setval(rd_inferences, 0),
    % --layout=packed (the default) or aligned sets the cell layout (rd_type,
    % "Layout"); --layout=auto lets the cost model choose (choose_layout/5)
    ( memberchk(layout(LM), Opts) -> true ; LM = default ),
    ( memberchk(LM, [default, auto, packed, aligned]) -> true ; format(user_error, "unknown layout ~w (auto, packed, aligned)~n", [LM]), halt(2) ),
    ( memberchk(LM, [auto, default]) -> nb_setval(rd_layout, packed) ; nb_setval(rd_layout, LM) ), nb_setval(rd_layout_priority, []),
    findall(O, ( memberchk(world(Wn), Opts), O = world(Wn) ; memberchk(topology(Tn), Opts), O = world(Tn) ), WOpts),
    cache_begin(Out, Opts),
    rd_stage(start), rd_progress(load), load_model(Model, WOpts, M), rd_stage(load),
    nb_setval(rd_last_model, M),           % for queries (rd_repl), even if compiling fails later
    model_world(M, World), World = world(WName, _, _, _),
    rd_progress(types), infer_cell_type(M, CT0), word0_fields(M, CT0, CT1), rd_stage(types),
    choose_layout(LM, M, Opts, CT1, built(CT, Built)),
    Built = b(_, Log, Bytes, Meta0, Site, Async, Spike, KDeg, LiveReport, MF0),
    layout_report(CT),
    make_directory_path(Out),
    directory_file_path(Out, 'model.wasm', WF),
    setup_call_cleanup(open(WF, write, S, [type(binary)]), write(S, Bytes), close(S)),   % (Bytes: a string of byte codes)
    findall(L, ( member(unfolded(I,Line,G,NB,S0,S1), Log),
                 format(string(L), "clause ~w (line ~w): unfolded ~w into ~w branch(es), est. table ~D -> ~D",
                        [I,Line,G,NB,S0,S1]) ), LogS),
    file_base_name(Model, MB),
    compile_colors(M, CT, Colors), compile_init(M, CT, Init), rd_stage(colors_init),
    rd_progress(game), compile_tools(M, CT, Tools), rd_stage(tools), compile_game(M, CT, Game), rd_stage(game), compile_icons(M, CT, Icons), rd_stage(icons), bond_styles(M, CT, KDeg, BondStyles),
    _ = WName,
    finish_compile(M, Opts, Out, CT, MB, Meta0, Site, Async, Spike, LiveReport, MF0, LogS, Colors, Init, Tools, Game, Icons, BondStyles).

% The tables, the module and its metadata for the cell type CT (the IR, the
% analysis log, the module's bytes, its metadata, and what the rest of the
% compile reads of the kernels' setup)
build_module(M, CT, Opts, b(IR, Log, Bytes, Meta0, Site, Async, Spike, KDeg, LiveReport, MF0)) :-
    model_world(M, World),
    rd_progress(reactions), model_ir(M, CT, Opts, IR, Log), rd_stage(analysis),
    findall(O, ( memberchk(profile(true), Opts), O = profile(true)
               ; memberchk(merge(false), Opts), O = merge(false)
               ; memberchk(max_merge(MM), Opts), O = max_merge(MM)
               ; memberchk(classes(false), Opts), O = classes(false)
               ; memberchk(harmonic(false), Opts), O = harmonic(false)
               ; memberchk(basis(B), Opts), O = basis(B)
               ; memberchk(exact_epochs(true), Opts), O = exact_epochs(true)
               ; memberchk(epoch_batch(EB), Opts), O = epoch_batch(EB)
               ; memberchk(ir_check(true), Opts), O = ir_check(true)
               ; memberchk(dispatch(DM), Opts), O = dispatch(DM) ), COpts00),
    % key/2 (--keys=latest|independent, or the model's compile_option(keys(K))):
    % latest (the default) makes a cursor's key state the latest key held,
    % so key(K, G) is G = [K is that key]; independent gives every key an
    % indicator of its own, active together (spec section H)
    model_module(M, MMod),
    (   memberchk(keys(KM0), Opts) -> true
    ;   current_predicate(MMod:compile_option/1), catch(MMod:compile_option(keys(KM0)), _, fail) -> true
    ;   KM0 = latest ),
    ( memberchk(KM0, [latest, independent]) -> true ; format(user_error, "unknown keys mode ~w (latest, independent)~n", [KM0]), halt(2) ),
    append(COpts00, [keys(KM0)], COpts0),
    % Kernel (--kernel=auto|uniformized|clocked; --clocked = --kernel=clocked).
    % clock/2,3 always use the clocked kernel. time/1 alone keeps the
    % uniformized kernel (thinning at each attempt's time) unless clocked is
    % asked for. Constant-rate models default to auto: the module carries
    % both kernels (default clocks, clock(_, 1)) and the runtime switches
    % between them (rd_codegen, "Kernel switching").
    kernel_option(Opts, Kernel),
    mf_timed(IR, Timed),
    rd_progress(clocks), compile_clocks(M, CT, [], OwnClocks),
    % site reactions (lib/rd_site.pl) run on the uniformized, direct and
    % clocked kernels, with constant rates
    site_tables(M, CT, Site), rd_stage(clocks_sites),
    % Async: site reactions with asynchronous rates; Spike: coefficients on a
    % spike basis, applied to every cell at once at each spike (synchronous)
    (   Site = site(_, _, _, SRows, _, _, Spike, SInds, _, _) -> ( SRows == [] -> Async = false ; Async = true )
    ;   Async = false, Spike = none, SInds = [] ),
    % rates that read key and idle indicators (pair or site), and
    % time-dependent rates (pair or site: thinned against their bounds over
    % all t), keep to the uniformized kernel, or to the clocked kernel with
    % declared clocks (a cell's hazards after its delay are thinned too;
    % the delay itself may not depend on time, rd_clock); never to the
    % direct kernel, which keeps exact rates
    (   Site = site(_, _, _, SRows1, _, _, _, _, _, _), member(row(_, _, SOs1), SRows1), member(_-x(_, _), SOs1)
    ->  SiteTimed = true ; SiteTimed = false ),
    ( ( Timed == true ; SiteTimed == true ; SInds \== [] ) -> Thinned = true ; Thinned = false ),
    % (a switching module: the runtime keeps site models to the uniformized
    % and direct kernels)
    % bonds (lib/rd_bond.pl): a partner fix-up lists the sites it writes, and
    % the event-driven kernels refresh them after the event, a declared
    % clock's delay starting again where a partner's state changed. A site
    % reaction cannot reach a partner: a port it drops or rewrites dangles
    % until the partner's next carry resets it
    World = world(_, KDeg, _, _), bond_tables(M, CT, KDeg, BondSpec),
    % neighborhood rules (lib/rd_hood.pl, update_hood/6): tabulated by brute
    % force and run only on the uniformized kernel
    hood_tables(M, CT, KDeg, Hood), rd_stage(bonds_hood),
    (   Hood == none -> HoodOpts = []
    ;   OwnClocks \== none -> rd_error(hood_rules_with_clocks, 'update_hood/6 runs on the uniformized kernel (for now)')
    ;   HoodOpts = [hood(Hood)],
        Hood = hood(_, HRows, _, _, HNS), length(HRows, NHR), HAll is HNS ** (KDeg + 1),
        format(user_error, "warning: update_hood/6 is tabulated by brute force over every neighborhood (~D of ~D rows have outcomes) and runs only on the uniformized kernel; it is not optimized~n", [NHR, HAll]) ),
    (   HoodOpts \== [] -> ForceClk = false, KOpts = []
    % (site reactions with declared clocks: the clocked kernel, as for any
    % model with declared clocks; it runs them too)
    ;   Async == true, OwnClocks \== none -> ForceClk = false, KOpts = []
    ;   Async == true, ( Kernel == uniformized ; uniformized_only(Opts) ; Thinned == true ) -> ForceClk = false, KOpts = []
    ;   Async == true -> ForceClk = true, KOpts = [kernel(auto)]
    ;   Kernel == clocked -> ForceClk = true, KOpts = []
    ;   Kernel == auto, Timed == false, OwnClocks == none, \+ uniformized_only(Opts)
    ->  ForceClk = true, KOpts = [kernel(auto)]
    ;   ForceClk = false, KOpts = [] ),
    compile_dirs(M, CT, DirSpec), compile_clocks(M, CT, [force(ForceClk)], ClockSpec), rd_stage(dirs_clocks),
    ( model_dir_rclauses(M, _) -> DirBits = [dir_bits(true)] ; DirBits = [] ),
    append([[dirs(DirSpec), clocks(ClockSpec), world(World), sites(Site), bonds(BondSpec)], HoodOpts, DirBits, COpts0], COpts),
    append(COpts, KOpts, COpts2),
    ( BondSpec == none -> LiveReport = [] ; rd_progress(bonds), live_report(M, CT, IR, LiveReport) ), rd_stage(live_report),
    ( model_directional(M) -> Dirl = true ; Dirl = false ),
    mf_class_ir(Dirl, ClockSpec, IR, SiteTimed, MF0), rd_stage(mean_field),
    % (the IR is not used after the tables unless an option asks for it: it
    % is then garbage while the module and the game metadata are made)
    ( ir_kept(Opts) -> nb_setval(rd_kept_ir, IR) ; true ),
    rd_progress(tables), ir_wasm(IR, COpts2, Bytes, Meta0), rd_stage(ir_wasm_rest).

finish_compile(M, Opts, Out, CT, MB, Meta0, Site, Async, Spike, LiveReport, MF0, LogS, Colors, Init, Tools, Game, Icons, BondStyles) :-
    ( model_directional(M) -> Dirl = true ; Dirl = false ),
    % (the mean-field closures read the pair generator; site reactions are not in them yet)
    (   Site == none -> MF = MF0
    ;   Spike \== none
    ->  format(string(Sum), "mean field: ~w for the asynchronous reactions; synchronous spikes are not in it", [MF0.mean_field]),
        MF = MF0.put(_{pair: none, summary: Sum})
    ;   format(string(Sum), "mean field: ~w; site reactions by binomial counts; pair approximation: not for site reactions", [MF0.mean_field]),
        MF = MF0.put(_{pair: none, summary: Sum}) ),
    % key and idle indicators: each key's code and latch time (rd_game)
    (   get_dict(indicators, Meta0, Ind0), is_dict(Ind0)
    ->  findall(KA, ( member(KS, Ind0.keys), atom_string(KA, KS) ), KAs), indicator_keys(M, KAs, KInfo),
        Meta0b = Meta0.put(indicators, Ind0.put(info, KInfo))
    ;   Meta0b = Meta0 ),
    % the game's keys: those rates read, in the kernel's order (agents press them)
    (   Game == null -> Game1 = null
    ;   get_dict(indicators, Meta0b, I1), is_dict(I1) -> Game1 = Game.put(keys, I1.info)
    ;   Game1 = Game.put(keys, []) ),
    % where movers go in open space (lib/rd_drift.pl), for the viewer's camera
    (   Game1 == null -> GameJ = null
    ;   ( get_dict(indicators, Meta0b, I2), is_dict(I2) -> findall(DK, ( member(DKS, I2.keys), atom_string(DK, DKS) ), DKs) ; DKs = [] ),
        % (kept in the compile cache by a hash of what it reads,
        % lib/rd_drift.pl drift_key/4: an edit to a reaction no mover
        % initiates keeps it)
        drift_key(M, CT, DKs, DHash),
        cached(drift(DHash), compile_drift(M, CT, DKs, Drift), Drift), rd_stage(drift),
        ( Drift == null -> GameJ = Game1 ; GameJ = Game1.put(drift, Drift) ) ),
    Meta = Meta0b.put(_{ source: MB, unfolding: LogS, colors: Colors, init: Init, tools: Tools, game: GameJ, icons: Icons, bond_styles: BondStyles, directional: Dirl,
                        mean_field: MF }),
    directory_file_path(Out, 'model.json', JF),
    setup_call_cleanup(open(JF, write, J), json_write_compact(J, Meta, 100), close(J)),
    rd_stage(json), rd_progress(agents), compile_agents(M, CT, Game1, Agents), rd_stage(agents),
    cache_end, cache_stats(CHits, CMiss), ( getenv('RDC_STAGES', _) -> format(user_error, "%%rdc-cache ~w hits, ~w misses~n", [CHits, CMiss]) ; true ),
    (   Agents == null -> true
    ;   directory_file_path(Out, 'agent.json', AF),
        setup_call_cleanup(open(AF, write, AS), json_write_compact(AS, Agents, 100), close(AS)) ),
    ( memberchk(summary(true), Opts) -> nb_getval(rd_kept_ir, IR1), print_ir_summary(IR1), forall(member(L, LogS), format("  ~s~n", [L])) ; true ),
    Cert = Meta.certificate,
    Plan = Meta.plan,
    format("compiled ~w: ~D states in ~w bits, ~w cases -> ~w units in ~w groups (~w dispatch), ~D table bytes, M = ~4g, worst case ~w instrs/attempt~n",
           [MB, Meta.states, Meta.state_bits, Meta.cases, Plan.units, Plan.groups, Plan.dispatch,
            Meta.table_bytes, Meta.bound, Cert.total_worst_case_per_attempt]),
    ( Async == false -> print_kernel(Meta.kernel) ; print_site_kernel(Meta.kernel) ),
    ( Spike = spike(SP, _, _) -> format("  spikes: site reactions on a spike basis act on every cell at once, every ~w time units~n", [SP]) ; true ),
    format("  ~s~n", [MF.summary]),
    % clauses whose ports are checked when they fire: how often they can
    % (lib/rd_bond.pl live_report; one that never can was an error above)
    forall(member(clause(_, CLine, _, CLive, CIn), LiveReport),
           ( CIn > 0, P is 100 * CLive / CIn,
             format("  bonds: the clause at line ~w can happen for ~1f% of the legal states it matches (~D of ~D)~n", [CLine, P, CLive, CIn]) )),
    ( Agents == null -> true ; print_agents(Agents) ),
    ( memberchk(check(true), Opts) -> nb_getval(rd_kept_ir, IR2), self_check(M, IR2) ; true ),
    ( memberchk(vectors(V), Opts) -> nb_getval(rd_kept_ir, IR3), write_vectors(M, IR3, CT, V, Out) ; true ),
    ( memberchk(vectors_from(F), Opts) -> nb_getval(rd_kept_ir, IR4), vectors_from(M, IR4, CT, F, Out) ; true ),
    ( nb_current(rd_kept_ir, _) -> nb_delete(rd_kept_ir) ; true ).

% choose_layout(+Mode, +Model, +Opts, +CT, -built(CT1, Built)): the cell
% layout and the module built under it. A type of at most 64 bits keeps
% the packed layout (one word either way, and the same instructions: the
% aligned layout's byte loads help only past word 0, which the kernels
% hold in a local), and so does a forced one. A wider type is built under
% each layout and the one the cost model rates cheapest is kept, packed on
% a tie (layout_cost/3).
choose_layout(Mode, M, Opts, CT0, built(CT, Built)) :-
    (   ( Mode \== auto ; ct_words(CT0, 1) )   % (default: packed, no choice)
    ->  CT = CT0, build_module(M, CT, Opts, Built),
        nb_getval(rd_typical_attempt, T), layout_cost(CT, T, C),
        nb_getval(rd_layout, L), nb_setval(rd_layout_choice, choice(Mode, L, [L-C]))
    ;   findall(L-C-Prio, ( member(L, [packed, aligned]),
                            nb_setval(rd_layout, L), nb_setval(rd_layout_priority, []),
                            nb_setval(rd_inferences, 0),
                            catch(once(( infer_cell_type(M, C0), word0_fields(M, C0, C1), build_module(M, C1, Opts, _),
                                    nb_getval(rd_typical_attempt, T), layout_cost(C1, T, C) )), rd(_, _), fail),
                            nb_getval(rd_layout_priority, Prio) ), Cands),
        ( Cands == [] -> nb_setval(rd_layout, packed), nb_setval(rd_layout_priority, []), infer_cell_type(M, CTP), word0_fields(M, CTP, _) ; true ),
        % (the cheapest, the packed layout unless another is cheaper by 3%)
        (   memberchk(packed-CP-PP, Cands), \+ ( member(_-C2-_, Cands), C2 < 0.97 * CP )
        ->  Best = packed, BP = PP
        ;   Cands = [_|_] -> findall(C2-L2-P2, member(L2-C2-P2, Cands), Ks), msort(Ks, [_-Best-BP|_])
        ;   Best = packed, BP = [] ),
        % (built again under the one kept: the compile's globals are then its)
        nb_setval(rd_layout, Best), nb_setval(rd_layout_priority, BP), nb_setval(rd_inferences, 0),
        infer_cell_type(M, CT), build_module(M, CT, Opts, Built),
        findall(L-C, member(L-C-_, Cands), LCs),
        nb_setval(rd_layout_choice, choice(auto, Best, LCs)) ).

% The cost model of a layout: the estimated time of a typical attempt, in
% units of one instruction, from the instructions of its common path
% (rd_codegen typical_attempt/4, which counts the extra words' loads, stores
% and checks) and a cost per word past the first (memory: each is another
% plane of the grid, so another cache line per cell read or written).
layout_cost(CT, Instrs, Cost) :-
    ct_words(CT, K), layout_word_cost(B),
    Cost is Instrs + B * (K - 1).
layout_word_cost(16).

% For a state of several words, a warning: its width, its words and why
% this layout; where the compiler chose a layout other than packed, the
% estimated speedup.
layout_report(CT) :-
    ct_words(CT, K), ct_width(CT, W),
    nb_getval(rd_layout_choice, choice(Mode, L, LCs)),
    (   \+ memberchk(Mode, [auto, default]) -> memberchk(L-C, LCs), nb_getval(rd_typical_attempt, T),
        format("  layout ~w (forced): ~w bits in ~w word(s), a typical attempt ~1f instructions, cost ~1f~n", [L, W, K, T, C])
    ;   true ),
    (   K =:= 1 -> true
    ;   (   Mode == default -> Why = "the packed layout, the default (--layout=auto lets the cost model choose)"
        ;   Mode \== auto -> format(string(Why), "chosen by --layout=~w", [L])
        ;   L == packed, LCs = [_] -> Why = "the packed layout; no other could be built"
        ;   L == packed -> findall(S, ( member(L2-C2, LCs), L2 \== packed, memberchk(packed-CP, LCs),
                                        format(string(S), "~w ~2f", [L2, C2 / CP]) ), Ss),
                           atomic_list_concat(Ss, ', ', SA),
                           format(string(Why), "the fewest words; the cost model rates the others no cheaper (relative cost: ~w)", [SA])
        ;   memberchk(packed-CP, LCs), memberchk(L-CL, LCs), Sp is CP / CL,
            format(string(Why), "the cost model rates it ~2fx as fast as the packed layout (~1f against ~1f instruction units an attempt)", [Sp, CL, CP]) ),
        format(user_error, "warning: the state takes ~w bits in ~w words of 64 (layout ~w): ~s~n", [W, K, L, Why]) ).

% A state of several words: the per-cell tables (declared clocks' classes,
% dir/3's classes) read word 0 alone (rd_codegen, "Wide cells"), so the
% fields they read are placed there (rd_type, rd_layout_priority), the
% layout made again until it holds them all; ports are placed there
% already. A field that cannot be is an error.
word0_fields(M, CT0, CT) :-
    (   ct_words(CT0, 1) -> CT = CT0
    ;   compile_clocks(M, CT0, [], Cl), compile_dirs(M, CT0, Di),
        findall(AI-O-W, ( Cl = clocks(As, _, _), nth0(AI, As, alt(Cs, _)), member(k(a, O, W, _, _), Cs), O + W > 64 ), P1),
        findall(AI-O-W, ( Di = dirs(Ts), member(topo(_, spec(As, _)), Ts), nth0(AI, As, alt(Cs, _)), member(k(a, O, W, _, _), Cs), O + W > 64 ), P2),
        analysis_setup(M, [wide(true)], _, _),        % (the globals site tabulation reads; the width was checked by the caller)
        site_tables(M, CT0, Si),
        findall(AI-O-W, ( Si = site(_, _, incs(IAs, _), _, _, _, _, _, classes(CAs, _), _),
                          ( member(ca(AI, Cs, _, _), CAs) ; member(ca(AI, Cs, _, _), IAs) ),
                          member(k(_, O, W, _, _), Cs), O + W > 64 ), P4),
        append([P1, P2, P4], P3),
        CT0 = ct(_, TagW, Alts),
        findall(AI-FI, ( member(AI-O-_, P3), nth0(AI, Alts, alt(_, Fs, _)), nth0(FI, Fs, fld(_, FOff, FT)),
                         field_type_width(FT, FW), Abs is TagW + FOff, O >= Abs, O < Abs + FW ), New0),
        sort(New0, New),
        nb_getval(rd_layout_priority, Old),
        (   P3 == [] -> CT = CT0
        ;   subtract(New, Old, Add), Add \== []
        ->  append(Old, Add, Prio), nb_setval(rd_layout_priority, Prio),
            infer_cell_type(M, CT1), word0_fields(M, CT1, CT)
        ;   rd_error(word_0_cannot_hold_the_fields_per_cell_tables_read, P3) ) ).

% options that read the IR after the module is made
ir_kept(Opts) :- ( memberchk(summary(true), Opts) ; memberchk(check(true), Opts) ; memberchk(vectors(_), Opts) ; memberchk(vectors_from(_), Opts) ), !.

% one line per policy: its input, parameters and memory
print_agents(Agents) :-
    forall(member(P, Agents.policies),
           ( In = P.input, Mem = P.memory, [H, W, C] = In.cells,
             MB is (Mem.weights + Mem.gradients + Mem.adam + Mem.activations) / 1048576,
             format("  agent ~w: cells ~wx~wx~w, side ~w, ~D parameters, ~1f MiB to train, signature ~w~n",
                    [P.policy, H, W, C, In.side, P.parameters, MB, P.signature]) )).

% What mean field and the pair approximation give for this model (rd_mf):
% time-dependent outcomes (pair or site), clock shapes, dir/3.
mf_class_ir(Dir, ClockSpec, IR, SiteTimed, MF) :-
    mf_timed(IR, Timed0), ( SiteTimed == true -> Timed = true ; Timed = Timed0 ),
    ( ClockSpec = clocks(_, Classes, _) -> findall(Sh, ( member(cl(Sh, Mn, _), Classes), Mn \== default ), Shapes) ; Shapes = [] ),
    mf_class(Dir, Shapes, Timed, MF).

% (a unit of code whose rates read key or idle indicators counts too: such
% rates are thinned, never left to the direct kernel)
mf_timed(ir(_, _, Cases, _, _), Timed) :-
    (   member(case(_,_,_,_,_,Rows,_,_), Cases), member(_-Os, Rows), member(o(x(_,_),_,_,_), Os) -> Timed = true
    ;   member(case(_,_,_,_,_,code(cspec(_, Arms, _, _), _),_,_), Cases), member(_-arm(Ps, _), Arms),
        member(p(_, _, _, RE, _, _, _, _), Ps), sub_term(X, RE), compound(X), X = ind(_) -> Timed = true
    ;   Timed = false ).

print_kernel(K) :-
    (   K.kind == "switching"
    ->  ( K.direct_worst_case == null -> D = "none" ; format(string(D), "~w per event", [K.direct_worst_case]) ),
        format("  kernels (the runtime chooses): uniformized ~w instrs/attempt, clocked ~w, sum tree ~w, direct ~w~n",
               [K.uniformized_worst_case, K.clocked_worst_case, K.sum_tree_worst_case, D])
    ;   format("  kernel: ~w~n", [K.kind]) ).

print_site_kernel(K) :-
    (   K.kind == "switching"
    ->  format("  kernels (the runtime chooses; site reactions): uniformized ~w instrs/attempt, direct ~w per event~n",
               [K.uniformized_worst_case, K.direct_worst_case])
    ;   format("  kernel: ~w (site reactions)~n", [K.kind]) ).

% Options that only concern the uniformized kernel keep auto on it: the
% epoch modes (gaps between board-level attempts) and per-attempt profiles.
uniformized_only(Opts) :-
    ( memberchk(exact_epochs(true), Opts) ; memberchk(epoch_batch(_), Opts) ; memberchk(profile(true), Opts) ), !.

kernel_option(Opts, K) :-
    (   memberchk(kernel(K0), Opts) -> K = K0
    ;   memberchk(clocked(true), Opts) -> K = clocked
    ;   K = auto ),
    ( memberchk(K, [auto, uniformized, clocked]) -> true
    ; format(user_error, "unknown kernel ~w (auto, uniformized, clocked)~n", [K]), halt(2) ).

% Reference channels for pairs harvested from simulations (JSON [[a,b],...] of
% decimal code strings); written to OUTDIR/vectors-harvest.json.
vectors_from(M, IR, CT, File, Out) :-
    setup_call_cleanup(open(File, read, S), json_read(S, L), close(S)),
    findall(A-B, ( member([As, Bs], L), atom_number(As, Ac), atom_number(Bs, Bc),
                   decode(CT, Ac, A), decode(CT, Bc, B) ), Pairs),
    write_vector_file(M, IR, CT, Pairs, Out, 'vectors-harvest.json').

self_check(_, IR) :-
    IR = ir(_, _, Cases, _, _), aggregate_all(count, member(case(_,_,_,_,_,code(_, _),_,_), Cases), NC), NC > 0, !,
    format("IR vs reference: not run (~D cases lowered to code, lib/rd_lower.pl: the module's enumerate against the reference, --vectors and tests/test_wasm.mjs)~n", [NC]).
self_check(M, IR) :-
    IR = ir(CT, _, _, _, _), ct_count(CT, N),
    (   N =< 400
    ->  check_ir_exhaustive(M, IR, report(P, Bad))
    ;   check_ir_sampled(M, IR, 2000, report(P, Bad)) ),
    length(Bad, NB),
    format("IR vs reference: ~D pairs, ~w mismatches~n", [P, NB]),
    ( NB > 0 -> Bad = [X|_], format("  first mismatch: ~q~n", [X]), halt(1) ; true ).

% Test vectors for the WASM backend: reference channels with encoded states.
write_vectors(M, IR, CT, V, Out) :-
    (   V == all
    ->  ref_cells(M, Cells), findall(A-B, (member(A,Cells), member(B,Cells)), Pairs)
    ;   atom(V) -> atom_number(V, N), sample_pairs(CT, N, Pairs)
    ;   sample_pairs(CT, V, Pairs) ),
    write_vector_file(M, IR, CT, Pairs, Out, 'vectors.json').

write_vector_file(M, IR, CT, Pairs, Out, Name) :-
    IR = ir(_, _, _, Bound, _),
    % time-dependent models: channels at several times as well (key "at")
    IR = ir(_, _, Cases, _, _),
    ( member(case(_,_,_,_,_,Rows,_,_), Cases), member(_-Os, Rows), member(o(x(_,_),_,_,_), Os) -> Times = [0.0, 0.7, 2.5, 9.1] ; Times = [] ),
    findall(T-TV, ( member(T, Times), nb_setval(rd_time, T),
                    findall(_{a:As, b:Bs, ch:Chs},
                            ( member(A-B, Pairs), dir_variant(M, Md, Bits), ref_channels(Md, A, B, Ch),
                              encode(CT, A, Ac), encode(CT, B, Bc0), Bc is Bc0 \/ Bits,
                              format(string(As), '~w', [Ac]), format(string(Bs), '~w', [Bc]),
                              findall([Cs,Ds,R], ( member((C-D)-R, Ch), encode(CT, C, Cc), encode(CT, D, Dc),
                                                   format(string(Cs),'~w',[Cc]), format(string(Ds),'~w',[Dc]) ), Chs) ),
                            TV) ), AtTimes0),
    nb_setval(rd_time, 0.0),
    findall(_{t:T, pairs:TV}, member(T-TV, AtTimes0), AtTimes),
    findall(_{a:As, b:Bs, ch:Chs},
            ( member(A-B, Pairs), dir_variant(M, Md, Bits), ref_channels(Md, A, B, Ch),
              encode(CT, A, Ac), encode(CT, B, Bc0), Bc is Bc0 \/ Bits,
              format(string(As), '~w', [Ac]), format(string(Bs), '~w', [Bc]),
              findall([Cs,Ds,R], ( member((C-D)-R, Ch), encode(CT, C, Cc), encode(CT, D, Dc),
                                   format(string(Cs),'~w',[Cc]), format(string(Ds),'~w',[Dc]) ), Chs) ),
            Vs),
    exact_or_none(M, CT, Exact),
    findall(A, member(A-_, Pairs), As0), sort(As0, As1),
    findall(_{a:Cs, shape:Sh, mean:MJ}, ( member(A, As1), ref_clock(M, A, clock(Sh, Mn)),
                                          ( ( Mn == default ; Mn == auto ) -> MJ = null ; MJ = Mn ),
                                          encode(CT, A, Ac), format(string(Cs), '~w', [Ac]) ), ClkVs),
    directory_file_path(Out, Name, F),
    setup_call_cleanup(open(F, write, S), json_write_dict(S, _{bound:Bound, exact_bound:Exact, pairs:Vs, clocks:ClkVs, at:AtTimes}, [width(0)]), close(S)),
    length(Vs, NV), format("wrote ~D test vectors~n", [NV]).

exact_or_none(M, CT, E) :- ct_count(CT, N), ( N =< 400 -> exact_bound(M, E) ; E = null ).

sample_pairs(CT, N, Pairs) :-
    findall(A-B, (between(1, N, _), rd_check:random_cell(CT, A), rd_check:random_cell(CT, B)), Pairs).
