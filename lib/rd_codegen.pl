:- module(rd_codegen, [ ir_wasm/3,        % +IR, -Bytes, -Meta
                        ir_wasm/4,        % +IR, +Opts, -Bytes, -Meta
                        ct_json/2         % +CT, -Dict
                      ]).

/** <module> Lower the residual IR to a self-contained WebAssembly module.

Memory layout (bytes):
    0..15     attempt() output: C at 0, D at 8 (i64)
    64..255   neighbour offsets: 3 topologies x 8 directions x (dx,dy) i32
    256..     per unit (see rd_units): row index (u32 x (Size+1), absolute
              addresses), row totals (f64 x Size), outcomes (f64 rate, i64 C,
              i64 D, and an i64 copy-program index if the unit has several)
    Profile   (profiling builds) 4096 u32 histogram bins, u64 sum, u32 max
    Grid      one i64 per site, at an 8-aligned offset after the tables

Exports
    attempt(a,b,u) -> fired     u in [0,M); writes C,D at 0 and 8
    enumerate(a,b,out) -> n     all outcomes for (a,b), 24 bytes each
    run(n) -> events            n uniformized attempts on the grid
    configure(w,h,topology)     topology 0 = von Neumann (4), 1 = hex (6), 2 = Moore (8)
    seed(s), grid_ptr(), bound(), state_bits(), prof_ptr(), memory

Sampling: two splitmix64 draws per attempt. x and y come from the two halves
of the first by multiply-shift; the second gives the direction (low half) and
u = M * (r >> 11) * 2^-53. A br_table on the top-level tags selects a group of
units; within it u is decremented by each row's total (or, inside the one row
that can fire, by each outcome's rate) and the first outcome that takes u below
zero fires. This is the rejection-uniformization scheme of the report, with M
bounding the total outgoing hazard of every (A,B).
*/

:- use_module(rd_wasm).
:- use_module(rd_load, [rd_stage/1]).
:- use_module(rd_cache, [cached/3]).
:- use_module(rd_type).
:- use_module(rd_units).
:- use_module(rd_ir).
:- use_module(rd_clock).
:- use_module(rd_texpr).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(aggregate)).
:- use_module(library(pairs)).
:- use_module(library(assoc)).

tables_base(256).
dirs_base(64).
prof_bins(4096).

%!  ir_wasm(+IR, -Bytes, -Meta) is det.
%!  ir_wasm(+IR, +Opts, -Bytes, -Meta) is det.
%   Opts: profile(true) adds per-attempt instruction counting (a histogram of
%   exact executed-instruction counts); merge(false), max_merge(N).
ir_wasm(IR, Bytes, Meta) :- ir_wasm(IR, [], Bytes, Meta).

ir_wasm(IR, Opts, Bytes, Meta) :-
    IR = ir(CT, W, Cases, _, _),
    % cells of several words (see "Wide cells")
    ct_words(CT, NWords), nb_setval(rd_words, NWords),
    (   NWords > 1
    ->  ( memberchk(hood(_), Opts) -> rd_error(wide_state_with_neighborhood_rules, bits(W)) ; true ),
        ( memberchk(sites(site(_, _, _, _, _, _, spike(_, _, _), _, _, _)), Opts) -> rd_error(wide_state_with_spike_basis, bits(W)) ; true )
    ;   true ),
    % (the cases' metadata now: the cases are garbage once the units are planned)
    length(Cases, NCases),
    maplist(case_meta, Cases, CaseMeta),
    ( memberchk(dir_bits(true), Opts) -> nb_setval(rd_dir_bits, true) ; nb_setval(rd_dir_bits, false) ),
    % harmonic mode is decided first: it lets plan_units bound M by the peak
    % of each row's summed (A, B, C) vector
    findall(E, ( member(case(_,_,_,_,_,CRows,_,_), Cases),
                 ( member(_-COs, CRows), member(o(x(_, E),_,_,_), COs) ; code_texpr(CRows, E) ) ), CEsP),
    % site reactions with time-dependent rates (lib/rd_site.pl, site_rate):
    % thinned, so the exact modes (harmonic, piecewise linear, basis) are off
    ( memberchk(sites(site(_, _, _, SRowsT, _, _, _, _, _, _)), Opts) -> true ; SRowsT = [] ),
    findall(E, ( member(row(_, _, SOs), SRowsT), member(_-x(_, E), SOs) ), SiteEs0),
    list_to_set(SiteEs0, SiteEs), nb_setval(rd_site_texprs, SiteEs),
    % (likewise any time-dependent rate alongside site reactions: the site
    % attempts' share of the bound is constant)
    ( ( SiteEs \== [] ; SRowsT \== [], CEsP \== [] ) -> SiteTimed = true ; SiteTimed = false ),
    append(CEsP, SiteEs, CEs0),
    % Gaps between board-level attempts (see epoch_gap/2): batches of B
    % attempts with Gamma(B) durations; B = 1 is Exp(1) gaps, B = 0 the mean.
    % Constant-rate models default to mean steps, which keep the tighter
    % certificate; time-varying rates default to batches of 64, which keep
    % the board-wide fluctuations
    ( memberchk(exact_epochs(true), Opts) -> EpB = 1
    ; memberchk(epoch_batch(EpB0), Opts) -> EpB = EpB0
    ; CEs0 == [] -> EpB = 0
    ; EpB = 64 ),
    must_be(nonneg, EpB),
    ( EpB =:= 0 -> Epochs = mean ; EpB =:= 1 -> Epochs = exact ; Epochs = batch(EpB) ),
    % key and idle indicators in rates (key/2, idle/1): the keys, in order,
    % index the bits of each site's indicator mask
    ( memberchk(sites(site(_, _, _, _, _, _, _, SIs, _, _)), Opts) -> true ; SIs = [] ),
    findall(K, ( member(E, CEs0), sub_term(X, E), compound(X), X = '$key'(K) ; member(K, SIs), K \== '$idle' ), Ks0), sort(Ks0, KeyNames),
    length(KeyNames, NKeys), ( NKeys =< 15 -> true ; rd_error(too_many_keys_in_rates, KeyNames) ),
    nb_setval(rd_key_names, KeyNames),
    (   ( KeyNames \== [] ; SIs \== [] ; member(E, CEs0), sub_term(X, E), X == '$idle' ) -> Ind = true ; Ind = false ),
    nb_setval(rd_indicators, Ind),
    % key/2's meaning (keys(latest), the default, or keys(independent)):
    % under latest a cursor's key state is one value L, so every bound that
    % reads indicators is taken per value of L (NV of them; texpr_key_ub/3)
    ( memberchk(keys(KMode), Opts) -> true ; KMode = latest ), nb_setval(rd_keys_mode, KMode),
    rd_texpr:texpr_key_reset, nb_setval(rd_kv, none), retractall(kv_unit(_, _, _, _)),
    key_value_count(NV), nb_setval(rd_nv, NV),
    % (a rate that can act only with two keys held at once, a chord, never
    % acts with latest-held keys: said, with the way back)
    % (each distinct rate tested once: CEs0 holds a rate for every outcome
    % that has one, Pipeline's a quarter of a million; the warning is said
    % for each, as before)
    list_to_set(CEs0, CEs),
    findall(E, ( NV > 1, member(E, CEs), has_indicator(E), texpr_bounds(E, _, Hi), Hi \== inf, Hi > 0,
                 NV1c is NV - 1, \+ ( between(0, NV1c, V), texpr_key_ub(E, V, U), U > 0 ) ), Chords),
    forall(( Chords \== [], member(E, CEs0), memberchk(E, Chords) ),
           format(user_error, "warning: the rate ~q acts only with keys held together (a chord), which latest-held keys never have; compile_option(keys(independent)) keeps every key an indicator of its own~n", [E])),
    nb_setval(rd_epochs, Epochs),
    % --basis puts basis mode first (for comparisons)
    ( ( memberchk(basis(true), Opts) ; SiteTimed == true ) -> HMode = none ; harmonic_mode(CEs, Opts, HMode) ), nb_setval(rd_harmonic, HMode),
    ( HMode == none, \+ memberchk(basis(true), Opts), SiteTimed == false -> pl_mode(CEs, Opts, PMode) ; PMode = none ), nb_setval(rd_pl, PMode),
    nb_setval(rd_basis_chans, []),
    (   HMode == none, PMode == none, CEs \== [], \+ memberchk(basis(false), Opts), Ind == false, SiteTimed == false,
        ( memberchk(clocks(BCS), Opts) -> BCS == none ; true ),
        basis_mode(CEs, BM0),
        basis_plan(IR, Opts, BM0, Chans, PlanStats0), basis_mean_rate(Chans, BMR),
        % chosen when its mean proposal rate is at most half the thinning
        % bound (a basis proposal costs about twice a thinned one)
        IR = ir(_, _, _, IRBound, _),
        ( memberchk(basis(true), Opts) -> true ; BMR =< 0.5 * IRBound )
    ->  BMode = BM0, PlanStats = PlanStats0,
        Chans = [ch(_, _, _, Dispatch, _, Bound0)|_],
        findall(G, ( member(ch(_, _, _, _, Gs, _), Chans), member(G, Gs) ), Groups)
    ;   BMode = none, plan_units(IR, Opts, plan(Dispatch, Groups0, BoundP), PlanStats),
        % (units of code with key indicators: their bound for each key value,
        % a leaf table their skip reads)
        % (a unit of code recurs in every dispatch group it can run in:
        % its bounds are found once, kept by a hash of its arms and leaves)
        ( NV > 1 -> retractall(ckb_memo(_, _)), maplist(maplist(code_key_bounds(NV)), Groups0, Groups), retractall(ckb_memo(_, _)) ; Groups = Groups0 ) ), rd_stage(plan_units),
    % (the units' tables placed, and the pair program built over them, lib/rd_ir.pl)
    tables_base(TB), layout_groups(Groups, TB, Placed, End0), rd_stage(layout_groups),
    % units of code (lib/rd_lower.pl): registers for their largest arm,
    % locals from 32 in the pair functions
    (   findall(NI-NF-NP, ( member(G, Placed), member(pu(u(_, _, _, code(cspec(_, Arms, _, _), _), _, _), _, _, _, _, _), G),
                            member(_-arm(Ps, n(NI, NF)), Arms), length(Ps, NP) ), NNs), NNs \== []
    ->  findall(X, member(X-_-_, NNs), NIs), findall(X, member(_-X-_, NNs), NFs), findall(X, member(_-_-X, NNs), NPs),
        max_list(NIs, MaxI), max_list(NFs, MaxF), max_list(NPs, MaxP), MaxL is 2 * MaxP,
        nb_setval(rd_code_regs, regs(MaxI, MaxF, MaxL))
    ;   nb_setval(rd_code_regs, none) ),
    rd_ir:ir_bounds_reset,
    % M by interval analysis over the pair program (the largest row total of
    % each unit, summed over a group, the largest over the groups), capped
    % by the analyser's bound; the planner's group bound is the same floats
    (   BMode == none
    ->  rd_ir:ir_dispatch(attempt, Dispatch, Placed, c(i32, 0), BoundProg),
        % (the analysis walks the program once, into a tree of its sums
        % and maxima, then evaluated with the rows of each key value)
        rd_ir:ir_hazard_tree(BoundProg, w(0, 0), w(0, 0), peak, BoundTree),
        rd_ir:eval_hazard(BoundTree, IRGB0),
        % (latest-held keys: the largest over the key values, each bound with
        % its own value's rates)
        ( NV > 1 -> key_max(NV, rd_ir:eval_hazard(BoundTree), IRGB) ; IRGB = IRGB0 ),
        IR = ir(_, _, _, IRBound0, _), Bound0 is float(min(IRBound0, IRGB)),
        % (units of code: the analysis sees which exclude each other, and
        % is the tighter; so are bounds per key value)
        ( Bound0 =:= BoundP -> true ; ( nb_getval(rd_code_regs, regs(_, _, _)) ; NV > 1 ), Bound0 =< BoundP -> true
        ; rd_error(ir_bound_differs_from_plan, Bound0-BoundP) )
    ;   true ),
    % harmonic and piecewise-linear modes: the attempt rate follows the day
    % (envelope/3, pl_envelope/3); Bound is then its daily mean, used for
    % reporting and for the u scale's units
    (   HMode = harmonic(_)
    ->  envelope(Groups, Bound0, Env), nb_setval(rd_envelope, Env), Env = env(Bound, _, _)
    ;   PMode = pl(_, _)
    ->  pl_envelope(Groups, Ms, Bound), nb_setval(rd_pl_env, Ms)
    ;   BMode \== none
    ->  basis_mean_rate(Chans, Bound)
    ;   Bound1 = Bound0 ),
    ( var(Bound1) -> Bound1 = Bound ; true ),
    % site reactions (lib/rd_site.pl): each bond's attempts also carry its
    % site's, at Ms / k, so the uniformized bound grows by that much; an
    % attempt whose draw falls past the pair bound is a site attempt
    % (rates on a spike basis act at the spikes, in sweep/2: not in the bound)
    (   memberchk(sites(Site), Opts), Site = site(_, _, _, [], _, _, _, _, _, _)
    ->  nb_setval(rd_site, Site-Bound1), SiteAdd = 0
    ;   memberchk(sites(Site), Opts), Site = site(_, SK, _, _, _, SMs, _, _, _, _)
    ->  nb_setval(rd_site, Site-Bound1), SiteAdd is SMs / SK
    ;   nb_setval(rd_site, none), SiteAdd = 0 ),
    % neighborhood rules (update_hood/6, lib/rd_hood.pl) likewise: Mh / k of
    % each bond's attempts, past the site's (uniformized kernel only)
    (   memberchk(hood(Hood), Opts), Hood = hood(_, _, _, HMh, _), memberchk(world(world(_, HK, _, _)), Opts)
    ->  nb_setval(rd_hood, Hood-Bound1), HoodAdd is HMh / HK
    ;   nb_setval(rd_hood, none), HoodAdd = 0 ),
    (   SiteAdd + HoodAdd =:= 0 -> ( var(Bound) -> Bound = Bound1 ; true )
    ;   Bound is Bound1 + SiteAdd + HoodAdd ),
    ( memberchk(profile(true), Opts) -> Profile = true ; Profile = false ),
    % (the dispatch's arms are encoded to bytes as they are lowered, but in
    % a profiled build, whose instrumentation reads the instructions)
    ( Profile == true -> nb_setval(rd_encode_arms, false) ; nb_setval(rd_encode_arms, true) ),
    % time-dependent rates: distinct expressions get indices 1.. (0 = constant)
    findall(E, ( member(G, Groups), member(u(_,_,_,Rows,_,_), G),
                 ( member(_-Os, Rows), member(o(x(_, E),_,_,_), Os) ; code_texpr(Rows, E) ) ), Es0),
    list_to_set(Es0, TExprsP), nb_getval(rd_site_texprs, SiteEs1),
    findall(E, ( member(E, SiteEs1), \+ ( member(E1, TExprsP), E1 == E ) ), SiteEs2),
    append(TExprsP, SiteEs2, TExprs0), nb_setval(rd_texprs, TExprs0),
    % basis mode: the kernel evaluates the thinned channels' c * phi; the
    % model's rates are reported
    ( BMode \== none -> TExprs = CEs ; TExprs = TExprs0 ),
    ( memberchk(dirs(DirSpec), Opts) -> true ; DirSpec = none ),
    DirOff is (End0 + 7) // 8 * 8,
    dir_layout(DirSpec, DirOff, DirPlaced, DirEnd, DirBytes0),
    ( memberchk(clocks(ClockSpec), Opts) -> true ; ClockSpec = none ),
    CT = ct(_, CTTagW, CTAlts), length(CTAlts, NAlts),
    group_hazard_bounds(Groups, Placed, NV, GBVs),
    findall(GB, member([GB|_], GBVs), GBs0),
    alt_bounds(Dispatch, GBs0, Bound, NAlts, AltBounds),
    % (latest-held keys: each alternative's bound for each key value)
    (   NV > 1
    ->  NV1b is NV - 1,
        findall(AB, ( between(0, NV1b, V), V1 is V + 2, findall(GB, ( member(GBV, GBVs), nth1(V1, GBV, GB) ), GBsV),
                      alt_bounds(Dispatch, GBsV, Bound, NAlts, AB) ), PerV),
        transpose_lists(PerV, AltBoundsV), nb_setval(rd_alt_bounds_v, AltBoundsV)
    ;   nb_setval(rd_alt_bounds_v, none) ),
    ClockOff is (DirEnd + 7) // 8 * 8,
    nb_setval(rd_dir_tagw, CTTagW),
    ( memberchk(world(world(_, KDeg, _, _)), Opts) -> true ; KDeg = 4 ),
    nb_setval(rd_clock_degree, KDeg),
    refine_clocks(ClockSpec, Dispatch, Groups, CTTagW, NAlts, AltBounds, ClockSpec1), rd_stage(refine_clocks),
    % --ir-check: the clock and direction bounds against the interval
    % analysis of the pair program, key by key (lib/rd_ir.pl)
    (   memberchk(ir_check(true), Opts), BMode == none
    ->  rd_ir:ir_check_bounds(BoundProg, CTTagW, ClockSpec1, AltBounds, Bound)
    ;   true ),
    % kernel(auto): both kernels in one module (see "Kernel switching")
    ( memberchk(kernel(auto), Opts), ClockSpec1 \== none -> Switch = true ; Switch = false ),
    ( NV > 1, Switch == true -> rd_error(switching_kernel_with_key_values, NV) ; true ),
    clock_layout(ClockSpec1, AltBounds, ClockOff, ClockPlaced, ClockEnd, ClockBytes), rd_stage(clock_layout),
    % log table (for the division-free ln): 128 x (1/c_j, ln c_j), c_j = 1 + j/128
    MathOff is (ClockEnd + 7) // 8 * 8, nb_setval(rd_ln_table, MathOff),
    findall(B, ( between(0, 127, J), C is 1 + J/128, R is 1/C, L is log(C),
                 member(V, [R, L]), f64_bytes(V, Bs), member(B, Bs) ), MathBytes),
    SegOff is MathOff + 128*16, nb_setval(rd_seg_off, SegOff),
    nb_setval(rd_harm_off, SegOff),
    (   PMode = pl(_, _) -> pl_seg_table(SegBytes)
    ;   HMode = harmonic(_), nb_getval(rd_harmonics, HK), HK >= 2
    ->  NHB is 16*(HK - 1), length(SegBytes, NHB), maplist(=(0), SegBytes)
    ;   BMode \== none -> basis_layout(Chans, SegOff, Placed, SegBytes, BChans), nb_setval(rd_basis_chans, BChans)
    ;   SegBytes = [] ),
    length(SegBytes, NSegBytes),
    ZigOff is (SegOff + NSegBytes + 7) // 8 * 8, nb_setval(rd_zig_off, ZigOff),
    zig_table_bytes(ZigBytes), length(ZigBytes, NZig), ZigEnd0 is ZigOff + NZig,
    % latest-held keys: each time-dependent rate's bound for each key value
    % (texpr_key_ub/3), NV f64 per expression index (row 0 unused), which the
    % walk of a unit with key indicators draws instead of the rate's bound
    (   NV > 1
    ->  VMOff is (ZigEnd0 + 7) // 8 * 8, nb_setval(rd_vmass_off, VMOff), NV1 is NV - 1,
        findall(B, ( ( between(0, NV1, _), X = 0.0 ; member(E, TExprs0), between(0, NV1, V), texpr_key_ub(E, V, X) ),
                     f64_bytes(X, Bs), member(B, Bs) ), VMBytes),
        length(VMBytes, NVM), ZigEnd is VMOff + NVM, VMData = [data(VMOff, VMBytes)]
    ;   ZigEnd = ZigEnd0, VMData = [] ),
    % Reaction effects, messages to terminals: gain(M, N) (to the terminal
    % whose cursor is at A), all_gain(M, N) (to every terminal), swap,
    % remove(source), remove(target). The meters they name, in order: meter k.
    % all_gain counters: an f64 per meter at GainOff. With cursor effects
    % (gain/2, swap, remove/1): per terminal slot an f64 per meter, a site per
    % slot (-1 none, -2 removed), and the address of the per-site cursor map
    % (slot + 1 at each site, 0 none), which the runtime places.
    findall(Me, ( member(G, Placed), member(PU, G), arg(1, PU, u(_,_,_,_,Progs,_)),
                  member(P, Progs), ( member(gain(Me, _), P) ; member(all_gain(Me, _), P) ) ), Ms0),
    sort(Ms0, GainMeters), nb_setval(rd_gain_meters, GainMeters),
    length(GainMeters, NGain), GainOff is (ZigEnd + 7) // 8 * 8, nb_setval(rd_gain_off, GainOff),
    (   \+ \+ ( member(G, Placed), member(PU, G), arg(1, PU, u(_,_,_,_,Progs,_)), member(P, Progs),
                ( member(gain(_, _), P) ; memberchk(swap, P) ; member(remove(_), P) ) )   % (binding nothing)
    ->  CursorFx = true, cursor_slots(NSlots),
        TGainOff is GainOff + 8 * NGain, PosOff is TGainOff + 8 * NGain * NSlots,
        CurSlot is (PosOff + 4 * NSlots + 7) // 8 * 8, End1a is CurSlot + 8
    ;   CursorFx = false, TGainOff = 0, PosOff = 0, CurSlot = 0, End1a is GainOff + 8 * NGain ),
    nb_setval(rd_cursor_fx, CursorFx), nb_setval(rd_tgain_off, TGainOff), nb_setval(rd_pos_off, PosOff), nb_setval(rd_cur_slot, CurSlot),
    % key and idle indicators: an i32 slot holding the address of the
    % per-site indicator masks (the runtime places them and writes it)
    (   Ind == true -> KSlot is (End1a + 7) // 8 * 8, End1 is KSlot + 8
    ;   KSlot = 0, End1 = End1a ),
    nb_setval(rd_kappa_slot, KSlot),
    % clocks declared (rd_clock): entering such a state starts a gamma
    % delay, and the cell is armed when it ends; a byte per cell (0 waiting,
    % 1 armed) the runtime places, its address in an i32 slot
    (   ClockSpec1 = clocks(_, DelCls, _), member(cl(_, DelM, _), DelCls), DelM \== default
    ->  ASlot is (End1 + 7) // 8 * 8, SwapFlag is ASlot + 4, ResetFlag is ASlot + 8, End1r0 is ASlot + 16, nb_setval(rd_delay, true),
        nb_setval(rd_swap_flag, SwapFlag), nb_setval(rd_reset_flag, ResetFlag)
    ;   ASlot = 0, End1r0 = End1, nb_setval(rd_delay, false), nb_setval(rd_swap_flag, none), nb_setval(rd_reset_flag, none) ),
    % latest-held keys under the clocked kernel: a word that remove(target)
    % sets, so that the event kernel reschedules the target's cell, whose key
    % value changed with its mask (event_run_body0)
    (   NV > 1, ClockSpec1 \== none
    ->  RKF is (End1r0 + 7) // 8 * 8, End1r is RKF + 8, nb_setval(rd_rekey_flag, RKF)
    ;   End1r = End1r0, nb_setval(rd_rekey_flag, none) ),
    nb_setval(rd_armed_slot, ASlot),
    % bonds: the back-port table and the port descriptors (lib/rd_bond.pl),
    % read by the partner fix-up of an outcome that carries a bond
    ( memberchk(bonds(BondSpec), Opts) -> true ; BondSpec = none ),
    ( memberchk(world(world(_, BondK, BondOffs, _)), Opts) -> true ; BondK = 4, BondOffs = [d(1,0),d(0,1),d(-1,0),d(0,-1)] ),
    nb_setval(rd_bond_offs, BondOffs),
    (   BondSpec = bonds(layout(BTagW, BMaxP, BAlt, BDesc, BNDesc, BCompat, BLegal, BNames), BKinds, BPairs),
        (   \+ \+ ( member(G, Placed), member(PU, G), arg(1, PU, u(_,_,_,_,Progs,_)), member(P, Progs), bond_prog(P) )
        ;   nb_current(rd_site_progs, SPs0), SPs0 \== [] )     % (or a site reaction's bond fix-ups, rd_site)
    ->  BondFx = true,
        BondA is (End1r + 7) // 8 * 8, length(BAlt, N1), BondD is (BondA + N1 + 7) // 8 * 8,
        length(BDesc, N2), BondC is BondD + N2, length(BCompat, N3), BondL is BondC + N3,
        BLegal = legal(BLegalBytes, LRec, LSlots, LMap), LMapOff is BondL + LMap,
        length(BLegalBytes, NLegal), BondN is BondL + NLegal, length(BNames, NNames),
        BondDirty is (BondN + NNames + 7) // 8 * 8, End1b is BondDirty + 4 + 4 * 16,
        nb_setval(rd_dirty_off, BondDirty),
        BondData = [data(BondA, BAlt), data(BondD, BDesc), data(BondC, BCompat), data(BondL, BLegalBytes), data(BondN, BNames)],
        nb_setval(rd_bond_names, bn(BondN, BPairs)),
        length(BKinds, BNK), BKindOff is BondD + (BNDesc + 1) * (BondK + 2) * 8,
        nb_setval(rd_bond_layout, bl(BondK, BTagW, BMaxP, BondA, BondD, BKindOff, BondC, BNK, BKinds, BondL, lg(LRec, LSlots, LMapOff)))
    ;   BondFx = false, End1b = End1r, BondData = [], nb_setval(rd_dirty_off, none) ),
    nb_setval(rd_bond_fx, BondFx),
    % latest-held keys: the attempt function computes the key value of a's
    % site once, into the local after its own (rd_ir, keyv)
    ( BondFx == true -> KVL = 22 ; KVL = 9 ), nb_setval(rd_keyv_local, KVL),
    % wide cells: globals after the others (and after 37, 38 when present):
    % the addresses of A's and B's word 1, the stride from one word to the
    % next there, and the grid's (a plane of cells * 8 bytes per word)
    ( CursorFx == false, Ind == false, BondFx == false -> GW0 = 37 ; GW0 = 39 ),
    (   NWords > 1
    ->  GW1 is GW0 + 1, GW2 is GW0 + 2, GW3 is GW0 + 3, nb_setval(rd_wide_globals, wg(GW0, GW1, GW2, GW3)),
        WideGlobals = [ global(i32, true, i32_const(0)), global(i32, true, i32_const(0)),
                        global(i32, true, i32_const(0)), global(i32, true, i32_const(0)) ]
    ;   nb_setval(rd_wide_globals, none), WideGlobals = [] ),
    % site reactions: an i32 per neighbour class (its increment of a row
    % index: rd_site), then rows of Omax (f64 rate, i64 outcome word) per
    % (site class, counts) and, for coefficients on a spike basis, rows of
    % them likewise (sweep/2)
    (   nb_getval(rd_site, site(SPats, SK1, incs(SIncAlts, SIncs), SRows, SOmax, _, SSpike, SInds, classes(SClsAlts, SNCl), SCopies)-_)
    ->  length(SPats, SNP), SK2 is (SK1 + 1) ** SNP,
        length(SInds, SNI), SNC is 1 << SNI, nb_setval(rd_site_inds, SInds),
        length(SIncs, NInc),
        SiteBits is (End1b + 7) // 8 * 8, SiteRows is (SiteBits + 4 * NInc + 7) // 8 * 8,
        nb_setval(rd_site_classes, sc(SClsAlts, SIncAlts, SiteBits, SCopies, CT)),
        findall(B, ( member(Inc, SIncs), u32_le(Inc, Bs4), member(B, Bs4) ), SBitBytes),
        % (with time-dependent site rates an outcome is 24 bytes: its
        % bound, its word and its expression index, 0 for a constant rate)
        % (a state of more than 32 bits, a long entry: its bound, its program
        % bits apart, its expression index if any, then the new state's
        % words: site_long_write)
        ( member(row(_, _, TOs), SRows), member(_-x(_, _), TOs) -> STimed = true ; STimed = false ), nb_setval(rd_site_timed, STimed),
        CT = ct(CTW, _, _),
        (   CTW > 32
        ->  ( SSpike == none -> true ; rd_error(spike_basis_with_more_than_32_state_bits, bits(CTW)) ),
            ( STimed == true -> SWO = 24 ; SWO = 16 ), SES is SWO + 8 * NWords, nb_setval(rd_site_long, SWO)
        ;   ( STimed == true -> SES = 24 ; SES = 16 ), nb_setval(rd_site_long, false) ),
        nb_setval(rd_site_es, SES),
        site_rows_bytes(SNCl, SK1, SNP, SNC, SRows, SOmax, SRowBytes), length(SRowBytes, NR1),
        SpikeRows is (SiteRows + NR1 + 7) // 8 * 8,
        (   SSpike = spike(_, PRows, POmax) -> nb_setval(rd_site_es, 16), site_rows_bytes(SNCl, SK1, SNP, SNC, PRows, POmax, PRowBytes), nb_setval(rd_site_es, SES)
        ;   PRowBytes = [] ),
        length(PRowBytes, NR2), End0s is SpikeRows + NR2,
        ( NR1 + NR2 =< 8 << 20 -> true ; rd_error(site_table_over_budget, NR1 + NR2) ),
        ( SRows == [] -> nb_setval(rd_site_layout, none) ; nb_setval(rd_site_layout, sl(SiteBits, SiteRows, SK2, SOmax)) ),
        ( SSpike = spike(_, _, POmax1) -> nb_setval(rd_sweep_layout, sl(SiteBits, SpikeRows, SK2, POmax1)) ; nb_setval(rd_sweep_layout, none) ),
        SiteData = [data(SiteBits, SBitBytes), data(SiteRows, SRowBytes), data(SpikeRows, PRowBytes)]
    ;   End0s = End1b, SiteData = [], nb_setval(rd_site_layout, none), nb_setval(rd_site_es, 16), nb_setval(rd_sweep_layout, none), nb_setval(rd_site_inds, []),
        nb_setval(rd_site_timed, false), nb_setval(rd_site_long, false),
        ( nb_current(rd_site_classes, _) -> nb_delete(rd_site_classes) ; true ) ),
    % neighborhood rules: a u16 per state code (its dense index, 65535 for
    % none), a u32 per row (the address of its block of outcomes, 0 for none),
    % then the blocks: u32 count, u32 pad, and per outcome f64 rate, i64 new
    % state of the cell and of each neighbour
    (   nb_getval(rd_hood, hood(HIndex, HRows, _, _, HNS)-_)
    ->  memberchk(world(world(_, HK1, _, _)), Opts),
        HIdx is (End0s + 7) // 8 * 8, length(HIndex, NHI),
        findall(B, ( member(X, HIndex), B0 is X /\ 255, B1 is X >> 8, member(B, [B0, B1]) ), HIdxBytes),
        HRowOff is (HIdx + 2 * NHI + 7) // 8 * 8, HNRows is HNS ** (HK1 + 1),
        HBlocks is HRowOff + 4 * HNRows,
        foldl([row(RI, Os), A0-Ps0-Bs0, A1-[RI-A0|Ps0]-Bs1]>>(
                  length(Os, NO), u32_le(NO, C4), append(C4, [0,0,0,0], Hd),
                  findall(EB, ( member(Cc-Dcs-R, Os), RF is float(R), f64_bytes(RF, RB), u64_bytes(Cc, CB),
                                findall(DB, ( member(Dc, Dcs), u64_bytes(Dc, DB0), member(DB, DB0) ), DBs),
                                append([RB, CB, DBs], EB) ), EBs),
                  append([Hd|EBs], Blk), length(Blk, LB), A1 is A0 + LB, append(Bs0, Blk, Bs1) ),
              HRows, HBlocks-[]-[], HEnd-HPos-HBlockBytes),
        list_to_assoc(HPos, HPosA),
        findall(B, ( between(1, HNRows, RI1), RI is RI1 - 1, ( get_assoc(RI, HPosA, Ad) -> true ; Ad = 0 ), u32_le(Ad, B4), member(B, B4) ), HRowBytes),
        ( HEnd - HIdx =< 32 << 20 -> true ; rd_error(hood_table_over_budget, bytes(HEnd - HIdx)) ),
        nb_setval(rd_hood_layout, hl(HIdx, HRowOff, HNS, HK1, HNRows)),
        EndH = HEnd, HoodData = [data(HIdx, HIdxBytes), data(HRowOff, HRowBytes), data(HBlocks, HBlockBytes)]
    ;   nb_setval(rd_hood_layout, none), EndH = End0s, HoodData = [] ),
    % site reactions under the clocked kernel: per clock class (and key
    % value) four f64s, which the runtime fills (clock_meta: site_prob_ptr):
    % the chance that a cell's attempt is a site attempt, M_s / (its bonds'
    % total bound + M_s), M_s the class's site bound (clock_meta:
    % site_bounds); the scale of u for a pair attempt (the class's pair
    % bound); M_s, the scale of u for a site attempt; and one unused
    (   nb_getval(rd_site_layout, sl(_, _, _, _)), ClockPlaced = cp(_, _, SPCls, _, _)
    ->  length(SPCls, SPN), SPOff is (EndH + 7) // 8 * 8, End is SPOff + 32 * SPN * NV, nb_setval(rd_site_prob, SPOff)
    ;   End = EndH, nb_setval(rd_site_prob, none) ),
    % wide cells: the outcome's words past the first (C's, then D's), and two
    % cells of input for calls from JavaScript (A's words, then B's)
    (   NWords > 1
    ->  XOff is (End + 7) // 8 * 8, XD is XOff + 8 * (NWords - 1), XIn is XD + 8 * (NWords - 1),
        EndX is XIn + 16 * NWords, nb_setval(rd_wide, wide(XOff, XD, XIn))
    ;   EndX = End, nb_setval(rd_wide, none) ),
    (   Profile == true
    ->  ProfOff is (EndX + 7) // 8 * 8, prof_bins(NBins),
        GridOff0 is ProfOff + 4*NBins + 32
    ;   ProfOff = 0, GridOff0 = EndX ),
    GridOff is (GridOff0 + 7) // 8 * 8, nb_setval(rd_grid_off, GridOff),
    Pages is GridOff // 65536 + 1,
    % (the units' bytes as one open list, each unit's appended in turn and
    % the list spliced into the module without a copy: rd_wasm, data/3)
    placed_bytes(Placed, TableStrs, []), rd_stage(table_bytes),
    (   memberchk(world(world(WName, K, Offs, facts(_, _, Bnd))), Opts) -> true
    ;   WName = vn, K = 4, Offs = [d(1,0),d(0,1),d(-1,0),d(0,-1)], Bnd = periodic ),
    ( Bnd = sheared(ShearN) -> nb_setval(rd_world_shear, ShearN) ; ShearN = 0, nb_setval(rd_world_shear, none) ),
    dirs_bytes(Offs, DirBytes), dirs_base(DB),
    (   BMode \== none
    ->  basis_attempt_body(BChans, AttemptBody0), basis_enum_body(BChans, EnumBody)
    ;   dispatch_code(attempt, Dispatch, Placed, [i32_const(0)], AttemptBody000),
        % (the dispatch's instructions as bytes now, but for a profiled
        % build, which instruments them)
        ( memberchk(profile(true), Opts) -> AttemptBody00 = AttemptBody000 ; encode_body(AttemptBody000, AttemptBody00) ),
        site_fix_entry(SiteFix0),
        ( NV > 1 -> keyv_instrs(37, KVI), nb_getval(rd_keyv_local, KVL1), append([KVI, [local_set(KVL1)], SiteFix0], SiteFix) ; SiteFix = SiteFix0 ),
        append(SiteFix, AttemptBody00, AttemptBody0),
        dispatch_code(enumerate, Dispatch, Placed, [local_get(6)], EnumBody0), encode_body(EnumBody0, EnumBody) ),
    nb_setval(rd_dir_tagw, CTTagW), nb_setval(rd_world_degree, K),
    dir_pick_body(DirPlaced, DirPick0),
    ( DirSpec == none -> DirMode = none ; DirMode = directional ),
    clock_funcs(ClockPlaced, GridOff, CTTagW, ClockFns0),
    (   ClockPlaced == none
    ->  run_body(GridOff, Bound, Profile, ProfOff, DirMode, RunBody, StepPlain), Clocked = false
    ;   event_run_body(GridOff, Profile, ProfOff, DirMode, ClockPlaced, RunBody, StepPlain), Clocked = true ),
    run_locals(RunLocals),
    (   Switch == true
    ->  run_body(GridOff, Bound, Profile, ProfOff, DirMode, UniBody, UniStep),
        class_load_body(GridOff, ClockPlaced, LoadBody),
        sum_run_body(GridOff, Profile, ProfOff, DirMode, ClockPlaced, SumBody, SumStep),
        sum_next_body(SumNext), sum_update_body(SumUpd), sum_init_body(GridOff, ClockPlaced, SumInit),
        SwitchFns = [ fn(3, RunLocals, UniBody), fn(7, [i32, f64], LoadBody),
                      fn(3, RunLocals, SumBody), fn(16, [i32, i32, f64, f64, f64, i32], SumNext),
                      fn(12, [i32, i32], SumUpd), fn(13, [i32, i32, i32], SumInit) | DirectFns1 ],
        append(DirectFns, [fn(15, [], [local_get(0), global_set(35)]), fn(11, [], ClockAt)], DirectFns1),
        SwitchExports0 = [ export(run_uniform, func, 31), export(class_load, func, 32),
                           export(run_sum, func, 33), export(sum_init, func, 36) ],
        % the direct kernel: isotropic models (dir/3 would weight the bonds)
        (   DirMode == none
        ->  dispatch_code(total, Dispatch, Placed, [local_get(6)], PairTotal),
            nbr_body(NbrBody), leaf_sum_body(CellRate), refresh_body(GridOff, Refresh),
            direct_run_body(GridOff, DirRun, DirStep), direct_init_body(GridOff, DirInit),
            code_locals([f64, i32, i32, i32, f64, i32, i32], 2, PTLocals),
            DirectFns0 = [ fn(17, PTLocals, PairTotal),
                          fn(18, [i32,i32,i32,i32,i32,i32,i32,i32,i32,i32,i32,i32], NbrBody),
                          fn(11, [i32, f64], CellRate), fn(12, [i32, i32, i32], Refresh),
                          fn(3, RunLocals, DirRun), fn(13, [i32, i32, i32, i32, i32], DirInit) ],
            % site reactions: site_row(c) (function 43), site_store(c) (44)
            (   site_direct_fns(GridOff, SiteFns) -> append(DirectFns0, SiteFns, DirectFns)
            ;   DirectFns = DirectFns0 ),
            SwitchExports1 = [ export(pair_total, func, 37), export(run_direct, func, 41),
                               export(direct_init, func, 42) | SwitchExports0 ]
        ;   DirectFns = [], SwitchExports1 = SwitchExports0 ),
        % set_stop(t) (global 35) and clock_at(i) follow the others
        length(DirectFns, NDF), StopIdx is 37 + NDF, AtIdx is StopIdx + 1,
        SwitchExports = [ export(set_stop, func, StopIdx), export(clock_at, func, AtIdx) | SwitchExports1 ]
    ;   Clocked == true                  % clock/2,3: the event kernel stops at global 35 too
    ->  SwitchFns = [ fn(15, [], [local_get(0), global_set(35)]), fn(11, [], ClockAt) ],
        SwitchExports = [ export(set_stop, func, 31), export(clock_at, func, 32) ]
    ;   SwitchFns = [], SwitchExports = [] ),
    % clock_at(i): the time of site i's next clock event (the event tree's leaf)
    taddr(0, ClockAtA), append(ClockAtA, [f64_load(0)], ClockAt),
    (   Profile == true -> instrument(DirPick0, DirPick),
                           maplist([fn(T,L,B), fn(T,L,B1)]>>instrument(B, B1), ClockFns0, ClockFns)
    ;   DirPick = DirPick0, ClockFns = ClockFns0 ),
    (   Profile == true -> instrument(AttemptBody0, AttemptBody) ; AttemptBody = AttemptBody0 ),
    epoch_batch_body(EpochBatch0),
    (   Profile == true -> instrument(EpochBatch0, EpochBatch) ; EpochBatch = EpochBatch0 ),
    Types0 = [ func([], [i64]), func([i64,i64,f64],[i32]), func([i64,i64,i32],[i32]),
              func([i32],[i32]), func([i32,i32,i32],[]), func([i64],[]),
              func([],[i32]), func([],[f64]), func([i64,i32],[i32]),
              func([f64],[f64]), func([i64],[i32]), func([i32],[f64]), func([i32],[]), func([],[]),
              func([i32,f64],[f64]), func([f64],[]), func([f64],[i32]),
              func([i64,i64],[f64]), func([i32,i32],[i32]), func([i64,i64],[i64]) ],
    % (long site entries with copies: site_copyl, type 20)
    ( \+ nb_getval(rd_site_long, false), nb_current(rd_site_classes, sc(_, _, _, [_|_], _)) -> append(Types0, [func([i32,i32,i32],[i64])], Types) ; Types = Types0 ),
    next_instrs(NextBody),
    % (the partner fix-up's locals follow the attempt's own: 9 site, 10
    % direction, 11 partner, 12 shear, 13 x, 14 y, 15 dbase, 16 scratch, 17
    % the partner's state, 18 its port's descriptor, 19 its new state (and
    % a computed copy's value), 20 the direction the partner points back,
    % 21 the one it will point)
    (   BondFx == true -> AttemptLocals0 = [i32,i32,i32,f64,i32,f64, i32,i32,i32,i32,i32,i32,i32,i32, i64, i32, i64, i32, i32]
    ;   AttemptLocals0 = [i32,i32,i32,f64,i32,f64] ),
    ( NV > 1 -> append(AttemptLocals0, [i32], AttemptLocals) ; AttemptLocals = AttemptLocals0 ),
    % (enumerate: a computed copy uses local 19 there too, and an outcome
    % that cannot happen ends the enumeration)
    (   BondFx == true -> EnumLocals = [i32,i32,i32,i32,i32,i32,i32,f64, i32,i32,i32,i32,i32,i32,i32,i32, i64]
    ;   EnumLocals = [i32,i32,i32,i32,i32,i32,i32,f64] ),
    code_locals(AttemptLocals, 3, AttemptLocals1), code_locals(EnumLocals, 3, EnumLocals1),
    Funcs = [ fn(0, [i64], NextBody),
              fn(1, AttemptLocals1, AttemptBody),
              fn(2, EnumLocals1, EnumBody),
              fn(3, RunLocals, RunBody),
              % configure(w, h, topology); also lays out the clock event tree
              % after the grid (see tree_layout_instrs)
              fn(4, [i32,i32,i32,i32], ConfigureBody),
              fn(5, [], [ local_get(0), global_set(0), i32_const(0), global_set(33) | SeedBasis ]),
              fn(6, [], [ i32_const(GridOff) ]),
              fn(7, [], [ f64_const(Bound) ]),
              fn(6, [], [ i32_const(W) ]),
              fn(6, [], [ i32_const(ProfOff) ]),
              fn(8, [i64,i32,i32], DirPick) | MoreFns ],
    % sheared boundary: global 11 = (H/N) mod W, global 12 = (W - global 11) mod W
    (   ShearN > 0
    ->  ShearCfg = [ local_get(1), i32_const(ShearN), i32_div_u, local_get(0), i32_rem_u, global_set(11),
                     local_get(0), global_get(11), i32_sub, local_get(0), i32_rem_u, global_set(12) ]
    ;   ShearCfg = [] ),
    ( ClockPlaced == none -> TreeCfg = [] ; tree_layout_instrs(GridOff, TreeCfg) ),
    % (wide cells: the strides of the grid's planes, cells * 8)
    (   nb_getval(rd_wide_globals, wg(_, _, WGS0, WGP0))
    ->  WideCfg = [ global_get(10), i32_const(3), i32_shl, global_set(WGS0),
                    global_get(10), i32_const(3), i32_shl, global_set(WGP0) ]
    ;   WideCfg = [] ),
    ( Bound > 0 -> DtNum is 1.0 / (K * Bound) ; DtNum = 0.0 ),
    (   nb_getval(rd_harmonic, harmonic(_))
    ->  % global 18 = cells * deg (attempt rate per unit of m(t))
        GCfg = [ local_get(0), local_get(1), i32_mul, f64_convert_i32_u, f64_const(K), f64_mul, global_set(18),
                 f64_const(1.0), global_get(18), f64_div, global_set(20) ],
        harmonic_set_instrs([global_get(9)], NowSC), append(GCfg, NowSC, HarmCfg),
        append([local_get(0), global_set(9)], NowSC, SetNowBody)
    ;   PMode = pl(_, _)
    ->  HarmCfg = [ local_get(0), local_get(1), i32_mul, f64_convert_i32_u, f64_const(K), f64_mul, global_set(18),
                    f64_const(1.0), global_get(18), f64_div, global_set(20),
                    f64_const(0.0), call(25) ],
        SetNowBody = [local_get(0), call(25)]
    ;   BMode \== none
    ->  HarmCfg = [ local_get(0), local_get(1), i32_mul, f64_convert_i32_u, f64_const(K), f64_mul, global_set(18),
                    f64_const(1.0), global_get(18), f64_div, global_set(20),
                    f64_const(0.0), global_set(9), f64_const(0.0), call(30) ],
        SetNowBody = [local_get(0), global_set(9), local_get(0), call(30)]
    ;   HarmCfg = [], SetNowBody = [local_get(0), global_set(9)] ),
    (   BMode \== none
    ->  chan_advance_body(BChans, ChanAdv0), chan_init_body(BChans, ChanInit), basis_seed(BChans, SeedBasis)
    ;   ChanAdv0 = [], ChanInit = [], SeedBasis = [] ),
    ( Profile == true -> instrument(ChanAdv0, ChanAdv) ; ChanAdv = ChanAdv0 ),
    pl_set_body(PlSetBody),
    append([ [ local_get(0), global_set(1), local_get(1), global_set(2),
               i32_const(0), global_set(4), i32_const(K), global_set(3),
               local_get(0), local_get(1), i32_mul, global_set(10) ],
             WideCfg, TreeCfg, [ f64_const(0.0), global_set(9),
                        f64_const(1.0), local_get(0), f64_convert_i32_u, f64_div, global_set(14),
                        % dt per uniformized attempt: 1 / (cells * deg * M) (0 if M = 0)
                        f64_const(DtNum), local_get(0), local_get(1), i32_mul, f64_convert_i32_u, f64_div,
                        global_set(15) | HarmCfg ],
             ShearCfg ], ConfigureBody),
    math_funcs(MathFns),
    eval_body(EvalBody),
    append([ClockFns, MathFns, [ fn(14, [], EvalBody), fn(15, [], SetNowBody), fn(15, [i32, f64, i64, f64, f64], PlSetBody),
                                        fn(14, [f64], ZigSlow), fn(7, [i64, i32, f64], Exp1Body),
                                        fn(13, [f64, f64, i32], EpochBatch),
                                        % basis mode: chan_advance(k), chan_init(t)
                                        fn(12, [i64, i32, f64, f64, f64, i32], ChanAdv),
                                        fn(15, [i32, f64, f64], ChanInit) ], SwitchFns, SweepFns], MoreFns),
    % sweep(scratch, weight) (synchronous site reactions), after the others
    (   sweep_body(GridOff, SweepBody)
    ->  SweepFns = [fn(14, [i32, i32, i32, i32, i32, i32, f64, f64, i32, i32, i32, i32, i64], SweepBody)],
        length(SwitchFns, NSF), SweepIdx is 31 + NSF, SweepExports = [export(sweep, func, SweepIdx)]
    ;   SweepFns = [], SweepExports = [] ),
    zig_slow_body(ZigSlow), exp1_body(Exp1Body),
    Globals = [ global(i64, true, i64_const(0x853C49E6748FEA9B)),
                global(i32, true, i32_const(0)), global(i32, true, i32_const(0)),
                global(i32, true, i32_const(4)), global(i32, true, i32_const(0)),
                global(i32, true, i32_const(0)),
                global(i32, true, i32_const(0)), global(i32, true, i32_const(0)),
                global(i32, true, i32_const(0)), global(f64, true, f64_const(0.0)),
                global(i32, true, i32_const(0)),
                global(i32, true, i32_const(0)), global(i32, true, i32_const(0)),
                global(i32, true, i32_const(0)), global(f64, true, f64_const(0.0)),
                global(f64, true, f64_const(0.0)),
                % 16, 17: sin, cos of W now; 18: cells * deg; 19: m(t) 2^-53 (harmonic mode)
                global(f64, true, f64_const(0.0)), global(f64, true, f64_const(1.0)),
                global(f64, true, f64_const(1.0)), global(f64, true, f64_const(0.0)),
                % 20: 1 / (cells * deg) (harmonic and piecewise-linear modes)
                global(f64, true, f64_const(0.0)),
                % piecewise-linear mode (16 is then tau, the time since the
                % segment's start): 21 16 * segment index, 22 Lambda (int m
                % since the segment's start), 23 period count, 24 alpha,
                % 25 beta (m = alpha + beta tau), 26 int m over the segment,
                % 27 the segment's start time
                global(i32, true, i32_const(0)),
                global(f64, true, f64_const(0.0)), global(f64, true, f64_const(0.0)),
                global(f64, true, f64_const(0.0)), global(f64, true, f64_const(0.0)),
                global(f64, true, f64_const(1.0)), global(f64, true, f64_const(0.0)),
                % 28..31: the next attempt's 16 * segment, tau, u scale, time
                global(i32, true, i32_const(0)), global(f64, true, f64_const(0.0)),
                global(f64, true, f64_const(0.0)), global(f64, true, f64_const(0.0)),
                % 32: gap between attempts in the current batch, 33: attempts
                % left in it (epoch_batch_body)
                global(f64, true, f64_const(1.0)), global(i32, true, i32_const(0)),
                % 34: the current channel (basis mode)
                global(i32, true, i32_const(0)),
                % 35: stop time of the event-driven kernels (set_stop)
                global(f64, true, f64_const(inf)),
                % 36: base of the direct kernel's bond totals
                global(i32, true, i32_const(0)) | MoveGlobals1 ],
    % 37, 38: the sites of the attempt being fired (only with move/1)
    ( CursorFx == false, Ind == false, BondFx == false -> MoveGlobals = [] ; MoveGlobals = [global(i32, true, i32_const(0)), global(i32, true, i32_const(0))] ),
    append(MoveGlobals, WideGlobals, MoveGlobals1),
    Exports = [ export(memory, memory, 0), export(attempt, func, 1), export(enumerate, func, 2),
                export(run, func, 3), export(configure, func, 4), export(seed, func, 5),
                export(grid_ptr, func, 6), export(bound, func, 7), export(state_bits, func, 8),
                export(prof_ptr, func, 9), export(dir_pick, func, 10),
                export(ln, func, 11), export(clock_class, func, 12), export(clock_sample, func, 13),
                export(clock_init, func, 16), export(touch, func, 17), export(now, func, 18),
                export(clock_params_ptr, func, 19), export(exp, func, 20), export(sin, func, 21),
                export(cos, func, 22), export(eval_rate, func, 23), export(set_now, func, 24),
                export(exp1, func, 27), export(epoch_batch, func, 28) | SwitchExports1x ],
    append(SwitchExports, SweepExports, SwitchExports1x),
    Data0 = [ data(DB, DirBytes), data(TB, strs(TableStrs)) ],
    ( DirBytes0 == [] -> Data1 = Data0 ; append(Data0, [data(DirOff, DirBytes0)], Data1) ),
    ( ClockBytes == [] -> Data2 = Data1 ; append(Data1, [data(ClockOff, ClockBytes)], Data2) ),
    append(Data2, [data(MathOff, MathBytes)], Data3),
    ( SegBytes == [] -> Data4 = Data3 ; append(Data3, [data(SegOff, SegBytes)], Data4) ),
    append([Data4, [data(ZigOff, ZigBytes)], VMData, SiteData, HoodData, BondData], Data),
    % the site class functions after the others, and the calls to them numbered
    with_site_fns(Funcs, Funcs1), rd_stage(code),
    % wide cells: the grid's planes (configure), and set_cells(a, b, stride)
    % for calls from JavaScript, after every other function
    (   nb_getval(rd_wide_globals, wg(WGA, WGB, WGS, _))
    ->  length(Funcs1, NF1), append(Funcs1, [fn(4, [], [local_get(0), global_set(WGA), local_get(1), global_set(WGB), local_get(2), global_set(WGS)])], Funcs2),
        append(Exports, [export(set_cells, func, NF1)], Exports2)
    ;   Funcs2 = Funcs1, Exports2 = Exports ),
    % latest-held keys under the clocked kernel: rekey(i), after the cell at
    % site i has a new key value (its mask changed between slices), after
    % every other function
    (   NV > 1, ClockPlaced = cp(RKBase, _, _, _, _)
    ->  rekey_instrs(0, GridOff, RKBase, RKBody), length(Funcs2, NF2),
        append(Funcs2, [fn(12, [], RKBody)], Funcs3a), append(Exports2, [export(rekey, func, NF2)], Exports3a)
    ;   Funcs3a = Funcs2, Exports3a = Exports2 ),
    % latest-held keys: set_site(i), the site whose mask the rates read
    % (global 37) in a call of enumerate from JavaScript (the game layer
    % asks whether a tap can act: Simulation.bondOutcomes)
    (   NV > 1
    ->  length(Funcs3a, NF3), append(Funcs3a, [fn(12, [], [local_get(0), global_set(37)])], Funcs3),
        append(Exports3a, [export(set_site, func, NF3)], Exports3b)
    ;   Funcs3 = Funcs3a, Exports3b = Exports3a ),
    % site reactions under the clocked kernel: site_class(code), the site
    % class of a state, whose rows (clock_meta: site_rows) tests read
    (   nb_current(rd_site_prob, SPx), SPx \== none
    ->  site_class_fns(SFs), nth0(SCI, SFs, site_fn(class)-_), length(Funcs, NF0), SCIdx is NF0 + SCI,
        append(Exports3b, [export(site_class, func, SCIdx)], Exports3)
    ;   Exports3 = Exports3b ),
    wasm_module_bytes(module(Types, Funcs3, mem(Pages), Globals, Exports3, Data), Bytes), rd_stage(wasm_bytes),
    ( DirMode == none -> DirCost = 0 ; dir_pick_cost(DirPlaced, DirCost) ),
    (   Clocked == true -> clock_cost(ClockPlaced, ClockFns0, ClockCost0),
        clock_cost_parts(ClockFns0, CFixed, CPerLevel),
        ClockCost = ClockCost0,
        ClockCert = _{ fixed: CFixed, per_tree_level: CPerLevel, tree_levels_assumed: 8 }
    ;   ClockCost = 0, ClockCert = null ),
    certificate(Dispatch, Placed, StepPlain, DirCost + ClockCost, Cert),
    (   Switch == true
    ->  certificate(Dispatch, Placed, UniStep, DirCost, CertU),
        sum_cost(ClockFns0, SumCost),
        certificate(Dispatch, Placed, SumStep, DirCost + SumCost, CertS),
        (   DirMode == none
        ->  direct_cost(ClockFns0, PairTotal, NbrBody, CellRate, Refresh, DirCostX),
            certificate(Dispatch, Placed, DirStep, DirCostX, CertD), DirW = CertD.total_worst_case_per_attempt
        ;   DirW = null ),
        KernelJ = _{ kind: "switching", uniformized_worst_case: CertU.total_worst_case_per_attempt,
                     clocked_worst_case: Cert.total_worst_case_per_attempt,
                     sum_tree_worst_case: CertS.total_worst_case_per_attempt,
                     direct_worst_case: DirW,
                     hysteresis: 1.5 }
    ;   Clocked == true -> KernelJ = _{ kind: "clocked" }
    ;   KernelJ = _{ kind: "uniformized" } ),
    % a switching module reports the uniformized kernel's certificate (the
    % others are in kernel)
    ( Switch == true -> CertMain = CertU ; CertMain = Cert ), rd_stage(certificates),
    % (the typical attempt under the main certificate's kernel: rdc.pl, layout_cost)
    typical_attempt(Dispatch, Placed, CertMain.per_attempt_overhead, Typical), nb_setval(rd_typical_attempt, Typical),
    string_length(Bytes, CodeBytes),
    TableBytesN is End - TB,
    ct_json(CT, TypeJson),
    ct_count(CT, NStates),
    findall(GM, (member(G, Placed), group_meta(G, GM)), GroupMeta),
    prof_bins(NB),
    dir_meta(DirSpec, DirMeta),
    findall(J, ( member(E, TExprs), format(string(J), '~w', [E]) ), TExprsJ),
    clock_meta(ClockPlaced, ClockMeta),
    (   TExprs == [] -> TMode = null
    ;   nb_getval(rd_harmonic, harmonic(HW1)) -> nb_getval(rd_envelope, env(EA, EB, EC)),
        nb_getval(rd_harmonics, HKm),
        TMode = _{ kind: "harmonic", omega: HW1, harmonics: HKm, attempt_rate: [EA, EB, EC], constant_bound: Bound0 }
    ;   BMode \== none -> basis_meta(BChans, Bound, TMode)
    ;   PMode = pl(PP, PXs) -> nb_getval(rd_pl_env, PMs),
        TMode = _{ kind: "piecewise", period: PP, knots: PXs, attempt_rate: PMs, constant_bound: Bound0 }
    ;   TMode = _{ kind: "thinning" } ),
    nb_getval(rd_indicators, IndJ0), nb_getval(rd_key_names, KNs), nb_getval(rd_kappa_slot, KSl),
    findall(S, ( member(N, KNs), atom_string(N, S) ), KNsJ),
    ( IndJ0 == true -> nb_getval(rd_keys_mode, KMJ), IndicatorsJ0 = _{ slot: KSl, keys: KNsJ, mode: KMJ } ; IndicatorsJ0 = null ),
    % (latest-held keys: site_keys when a site reaction's rate reads a key,
    % whose taps the game layer cannot see enumerated: Game.tapUsable)
    (   IndJ0 == true, NV > 1, nb_current(rd_site_inds, SIndsJ), member(SI, SIndsJ), SI \== '$idle'
    ->  IndicatorsJ = IndicatorsJ0.put(site_keys, true)
    ;   IndicatorsJ = IndicatorsJ0 ),
    findall(S, ( member(N, GainMeters), atom_string(N, S) ), GainMetersJ),
    ( CursorFx == true -> cursor_slots(NSl), CursorsJ = _{ slots: NSl, pos: PosOff, cur_slot: CurSlot, term_gains: TGainOff } ; CursorsJ = null ),
    ( nb_getval(rd_site_layout, none) -> SiteJ = false ; SiteJ = true ),
    ( nb_getval(rd_site, site(_, _, _, _, _, _, spike(SwP, _, _), _, _, _)-_) -> SweepJ = _{ period: SwP } ; SweepJ = null ),
    format(string(WNameS), '~w', [WName]),
    findall([X,Y], member(d(X,Y), Offs), OffsJ),
    ( nb_getval(rd_epochs, batch(_)) -> EpochsJ = batch ; nb_getval(rd_epochs, EpochsJ) ),
    Meta1 = _{ format: "rd-wasm-v3", world: _{name: WNameS, degree: K, neighbours: OffsJ, shear: ShearN},
              state_bits: W, states: NStates, bound: Bound,
              grid_offset: GridOff, initial_pages: Pages, cases: NCases,
              module_bytes: CodeBytes, table_bytes: TableBytesN,
              profile: Profile, profile_offset: ProfOff, profile_bins: NB,
              plan: PlanStats, groups: GroupMeta, directions: DirMeta, time_rates: TExprsJ,
              time_mode: TMode, indicators: IndicatorsJ, gains: _{ offset: GainOff, meters: GainMetersJ }, cursors: CursorsJ, site_reactions: SiteJ, sweep: SweepJ, epochs: EpochsJ, epoch_batch: EpB, exp_sampler: _{ kind: "ziggurat", layers: 256, table_offset: ZigOff },
              clocks: ClockMeta, clock_cost: ClockCert, alt_bounds: AltBounds, kernel: KernelJ,
              certificate: CertMain, cell_type: TypeJson, case_info: CaseMeta },
    % wide cells: the words, and the scratch addresses of calls from JavaScript
    (   nb_getval(rd_wide, wide(MXC, MXD, MXIn))
    ->  Meta = Meta1.put(_{ cell_words: NWords, wide: _{ out_c: MXC, out_d: MXD, cells_in: MXIn } })
    ;   Meta = Meta1 ).

% a pair function's locals (the first at index First), padded to index 32
% and followed by the registers of units of code, when there are any
code_locals(Ls, First, Ls1) :-
    (   nb_getval(rd_code_regs, regs(NI, NF, NL))
    ->  length(Ls, N), Pad is 32 - First - N, length(P, Pad), maplist(=(i32), P),
        length(Is, NI), maplist(=(i32), Is), length(Fs, NF), maplist(=(f64), Fs), length(Js, NL), maplist(=(i64), Js),
        append([Ls, P, Is, Fs, Js], Ls1)
    ;   Ls1 = Ls ).

%% ---------------------------------------------------------------------------
%% Table layout. Per unit: row index (u32 x Size+1, absolute addresses), row
%% totals (f64 x Size), outcomes (Stride bytes: f64 rate, i64 C, i64 D, and an
%% i32 copy-program index when the unit has several programs).

% pu(Unit, RowBase, TotBase, OutBase, Stride, MaxRow)
layout_groups(Groups, Off0, Placed, End) :- foldl(layout_group, Groups, Placed, Off0, End).
layout_group(Units, PUs, Off0, Off) :- foldl(layout_unit, Units, PUs, Off0, Off).

% Per unit: class maps (one byte or u16 per raw value, 2^W entries so any
% masked value is in range), then the row index, totals and outcomes.
% (a unit of code, lib/rd_lower.pl: its leaf tables, i32 or f64 entries,
% at least 8 bytes so that its address is its own)
layout_unit(u(T, [], 1, code(cspec(SC, Arms, Leaves, B), St), Progs, Os),
            pu(u(T, [], 1, code(cspec(SC, Arms, PLeaves, B), St), Progs, Os), RB, RB, RB, 0, MaxRow), Off0, Off) :- !,
    RB is (Off0 + 7) // 8 * 8,
    foldl(place_leaf, Leaves, PLeaves, RB, Off1),
    Off is max(RB + 8, (Off1 + 7) // 8 * 8),
    ( aggregate_all(max(N), ( member(_-arm(Ps, _), Arms), length(Ps, N) ), MaxRow0) -> MaxRow = MaxRow0 ; MaxRow = 0 ).
% (latest-held keys: a unit whose rates read indicators keeps a row total
% for each class of key values that its rows tell apart, kv_classes/4, and
% a byte per key value, its class, after its maps: kv_unit/4, by RB)
:- dynamic kv_unit/4.
layout_unit(U, pu(U1, RB, TB, OB, Stride, MaxRow), Off0, Off) :-
    U = u(T, Comps, Size, Rows, Progs, Origins),
    foldl(place_map, Comps, Comps1, Off0, Off1),
    U1 = u(T, Comps1, Size, Rows, Progs, Origins),
    (   keyed_unit(U)
    ->  nb_getval(rd_nv, NV), kv_classes(Rows, NV, NU, VMap),
        RB is (Off1 + NV + 3) // 4 * 4, assertz(kv_unit(RB, NU, Off1, VMap))
    ;   RB is (Off1 + 3) // 4 * 4 ),
    TB is (RB + 4*(Size+1) + 7) // 8 * 8,
    ( harmonic_unit(U) -> nb_getval(rd_harmonics, HK), TotW is 8*(2*HK + 1), Stride0 is 32 + 16*HK
    ; pl_unit(U) -> nb_getval(rd_pl, pl(_, Xs)), length(Xs, NK), TotW is 16*NK, Stride0 is 32 + 16*NK
    ; kv_unit(RB, NU1, _, _) -> TotW is 8 * NU1, Stride0 = 32
    ; TotW = 8, ( Progs = [_], \+ unit_timed(U) -> Stride0 = 24 ; Stride0 = 32 ) ),
    % (wide cells: each outcome's words of C and D past the first, last)
    nb_getval(rd_words, NW), Stride is Stride0 + 16 * (NW - 1),
    OB is TB + TotW*Size,
    aggregate_all(sum(L), (member(_-Os, Rows), length(Os, L)), NOut),
    ( aggregate_all(max(L), (member(_-Os, Rows), length(Os, L)), MaxRow0) -> MaxRow = MaxRow0 ; MaxRow = 0 ),
    Off is OB + Stride*NOut.

% (a leaf table is padded with zeros to a power of two entries, and its
% index masked to it, so that any code, even an illegal state's, reads
% inside it)
place_leaf(leaf(Id, i32, Vs0), leaf(Id, i32, Vs, Base), O0, O) :- !, pad_pow2(Vs0, 0, Vs), Base is (O0 + 3) // 4 * 4, length(Vs, N), O is Base + 4 * N.
place_leaf(leaf(Id, f64, Vs0), leaf(Id, f64, Vs, Base), O0, O) :- pad_pow2(Vs0, 0.0, Vs), Base is (O0 + 7) // 8 * 8, length(Vs, N), O is Base + 8 * N.
pad_pow2(Vs0, Z, Vs) :-
    length(Vs0, N0), ( N0 =< 1 -> P = 1 ; P is 1 << (msb(N0 - 1) + 1) ),
    K is P - N0, length(Pad, K), maplist(=(Z), Pad), append(Vs0, Pad, Vs).
place_map(k(S,O,W,R,St,id), k(S,O,W,R,St,id), Off, Off) :- !.
place_map(k(S,O,W,R,St,map(Cls,N)), k(S,O,W,R,St,map(Cls,N,Base,Bytes)), Off0, Off) :- !,
    ( N =< 256 -> Bytes = 1 ; Bytes = 2 ),
    Base is (Off0 + 1) // 2 * 2,
    Off is Base + Bytes * (1 << W).
% a derived key (lib/rd_derived.pl): an i32 table of 2^W entries per field,
% then the class map over its sums (Box entries)
place_map(dk(Ts,R,St,M), dk(PTs,R,St,PM), Off0, Off) :-
    foldl(place_dterm, Ts, PTs, Off0, Off1),
    (   M = map(Cls, N)
    ->  ( N =< 256 -> Bytes = 1 ; Bytes = 2 ),
        Base is (Off1 + 1) // 2 * 2, Off is Base + Bytes * R, PM = map(Cls, N, Base, Bytes)
    ;   PM = id, Off = Off1 ).
place_dterm(t(S,O,W,Vs), t(S,O,W,Vs,Base), Off0, Off) :-
    Base is (Off0 + 3) // 4 * 4, Off is Base + 4 * (1 << W).

% the largest key a unit's components can form, plus one: with no bounds
% check needed when it is at most the table's size
comps_span(Comps, Span) :- foldl(comp_span, Comps, 1, Span).
comp_span(k(_,_,W,_,_,M), P0, P1) :- ( M = map(_,N,_,_) -> P1 is P0*N ; P1 is P0 << W ).
comp_span(dk(_,R,_,M), P0, P1) :- ( M = map(_,N,_,_) -> P1 is P0*N ; P1 is P0*R ).

% A unit's bytes start where the previous unit ended (units end 8-aligned):
% maps first (if any), padding, then the row index, totals and outcomes.
unit_timed(u(_,_,_,Rows,_,_)) :- member(_-Os, Rows), member(o(x(_,_),_,_,_), Os), !.

% a rate with key or idle indicators of a path of a unit of code
% (lib/rd_lower.pl), as a rate expression of the kernel's with each value
% the path computes at its bound: what decides the kernel's time mode and
% the keys' places in the indicator mask (the path evaluates its own rate)
code_texpr(code(cspec(_, Arms, _, _), _), E) :-
    member(_-arm(Ps, _), Arms), member(p(_, _, _, RE, RH, _, _, _), Ps),
    sub_term(X, RE), compound(X), X = ind(_), !,
    code_texpr_bounded(RE, RH, E).
code_texpr_bounded(ind(I), _, I) :- !.
code_texpr_bounded(fr(_, Hi, _), _, Hi) :- !.
code_texpr_bounded(c(f64, V), _, V) :- !.
code_texpr_bounded(op(Op, [A, B]), RH, E) :- memberchk(Op-F, [f64_add-(+), f64_sub-(-), f64_mul-(*)]), !,
    code_texpr_bounded(A, RH, EA), code_texpr_bounded(B, RH, EB), E =.. [F, EA, EB].
code_texpr_bounded(_, RH, RH).

% The largest of Goal's results (call(Goal, X)) over the key values 0 ..
% NV - 1, each computed with rd_kv set to its value (rd_analyze rate_mass:
% each rate with indicators at its bound for that value)
key_max(NV, Goal, Max) :- key_values(NV, Goal, Xs), max_list(Xs, Max).
key_values(NV, Goal, Xs) :-
    NV1 is NV - 1,
    findall(X, ( between(0, NV1, V),
                 setup_call_cleanup(nb_setval(rd_kv, V), call(Goal, X), nb_setval(rd_kv, none)) ), Xs).

% a unit of code whose paths' rates read indicators gets its bound for each
% key value as a leaf table, bv (lib/rd_lower.pl code_key_bounds/4): its
% skip offers that value's bound (rd_ir, code_unit_body)
:- dynamic ckb_memo/2.
code_key_bounds(NV, U0, U) :-
    (   U0 = u(T, [], 1, code(cspec(SC, Arms, Leaves, B), St), Progs, Os),
        \+ memberchk(leaf(bv, _, _), Leaves),
        member(_-arm(Ps, _), Arms), member(p(_, _, _, RE, _, _, _, _), Ps), sub_term(X, RE), compound(X), X = ind(_)
    ->  variant_sha1(Leaves-Arms, H),
        % (and in the compile cache, by the keys' names, which set the
        % indicators of each key value)
        nb_getval(rd_key_names, KNs),
        ( ckb_memo(H, Bs) -> true ; cached(ckb(KNs, NV, H), rd_lower:code_key_bounds(Leaves, Arms, NV, Bs), Bs), assertz(ckb_memo(H, Bs)) ),
        append(Leaves, [leaf(bv, f64, Bs)], Leaves1),
        U = u(T, [], 1, code(cspec(SC, Arms, Leaves1, B), St), Progs, Os)
    ;   U = U0 ).

% Harmonic mode: every time-dependent rate is A + B sin(W t) + C cos(W t)
% with one W, and there are no per-cell clocks. Timed units then store each
% outcome's rate as the vector (A, B, C) and each row total as a vector sum;
% the kernel keeps s = sin(W t), c = cos(W t) in globals 16, 17 and scores a
% rate as A + B s + C c, so selection needs no thinning and no sin or cos.
% Frequencies may be integer multiples m = 1..K (K =< 8) of a base W0 (the
% largest that fits, W0 = Wmin / j for j = 1..8); global rd_harmonics = K.
harmonic_mode(TExprs, Opts, Mode) :-
    (   TExprs \== [], \+ memberchk(harmonic(false), Opts),
        ( memberchk(clocks(CS), Opts) -> CS == none ; true ),
        maplist([E, Ws]>>texpr_freqs(E, Ws), TExprs, Wss), append(Wss, Ws0), sort(Ws0, Ws), Ws = [Wmin|_],
        between(1, 8, J), W0 is Wmin / J,
        maplist({W0}/[W, M]>>( M is round(W / W0), M >= 1, M =< 8, abs(W - M*W0) =< 1e-9 * W ), Ws, Ms)
    ->  Mode = harmonic(W0), max_list(Ms, K), nb_setval(rd_harmonics, K)
    ;   Mode = none, nb_setval(rd_harmonics, 1) ).

harmonic_unit(U) :- nb_current(rd_harmonic, harmonic(_)), unit_timed(U).

% Piecewise-linear mode: every time-dependent rate is periodic with one
% period P and linear between knots (texpr_pl/3); the knots of all rates
% together cut the period into segments. Timed units store, per outcome and
% per row total, the value at each segment's start and the slope within it;
% the kernel keeps the segment (global 21) and the time since its start
% (global 16), and scores a rate as v + s tau.
pl_mode(TExprs, Opts, Mode) :-
    (   TExprs \== [], \+ memberchk(harmonic(false), Opts),
        ( memberchk(clocks(CS), Opts) -> CS == none ; true ),
        maplist([E, P-Ks]>>texpr_pl(E, P, Ks), TExprs, [P0-K0|PKs]),
        forall(member(P1-_, PKs), abs(P1 - P0) =< 1e-12 * P0),
        findall(Ks, member(_-Ks, [P0-K0|PKs]), Kss),
        knot_union(P0, Kss, Xs), length(Xs, NK), NK =< 32
    ->  Mode = pl(P0, Xs)
    ;   Mode = none ).

pl_unit(U) :- nb_current(rd_pl, pl(_, _)), unit_timed(U).
vector_unit(U) :- ( harmonic_unit(U) -> true ; pl_unit(U) ).

% a rate's values at the knots Xs, then (value, slope) per segment
rate_knots(R, Vs) :-
    nb_getval(rd_pl, pl(_, Xs)),
    (   number(R) -> V is float(R), maplist(=(V), Xs, Vs)
    ;   R = x(_, E), maplist([X, V]>>texpr_eval(E, X, V), Xs, Vs0),
        % values within rounding of zero are zero (a pulse is off outside its window)
        max_list(Vs0, Pk), Tol is 1e-12 * Pk,
        maplist({Tol}/[V0, V]>>( V0 =< Tol -> V = 0.0 ; V = V0 ), Vs0, Vs) ).
seg_pairs(Vs, Pairs) :-
    nb_getval(rd_pl, pl(P, Xs)),
    Xs = [X0|_], Vs = [V0|_], append(Xs, [X0 + P], XsW), append(Vs, [V0], VsW),
    seg_pairs1(XsW, VsW, Pairs).
seg_pairs1([_], [_], []) :- !.
seg_pairs1([X0, X1|Xs], [V0, V1|Vs], [V0, S|Ps]) :-
    S is (V1 - V0) / (X1 - X0), seg_pairs1([X1|Xs], [V1|Vs], Ps).

% harmonic mode: [A, B1, C1, .., BK, CK], the rate A + sum_m (B_m sin + C_m cos)(m W t)
rate_vec(R, [A|Z]) :- number(R), !, A is float(R),
    nb_getval(rd_harmonics, K), N is 2*K, length(Z, N), maplist(=(0.0), Z).
rate_vec(x(_, E), V) :- nb_getval(rd_harmonic, harmonic(W0)), nb_getval(rd_harmonics, K), texpr_trig(E, W0, K, V).

vec_add(V1, V2, V) :- maplist([X, Y, Z]>>(Z is X + Y), V1, V2, V).
outcomes_vec(Os, V) :-
    nb_getval(rd_harmonics, K), N is 2*K + 1, length(Z, N), maplist(=(0.0), Z),
    foldl([o(R,_,_,_), V0, V1]>>( rate_vec(R, X), vec_add(V0, X, V1) ), Os, Z, V).
% amplitudes of the harmonics above the first
upper_amplitude([_, _, _|BCs], S) :- upper_amp(BCs, 0.0, S).
upper_amp([], S, S).
upper_amp([B, C|T], S0, S) :- S1 is S0 + sqrt(B*B + C*C), upper_amp(T, S1, S).
% a row's peak: A + sum of all amplitudes
harmonic_row_peak(Os, T) :-
    outcomes_vec(Os, [A, B, C|Rest]), upper_amp(Rest, 0.0, U), T is A + sqrt(B*B + C*C) + U.

% outcome slot at offset 24 (32-byte strides): low half copy-program index,
% high half time-expression index (0 = constant rate)
outcome_slot(P, R, Slot) :-
    (   R = x(_, E) -> nb_getval(rd_texprs, Es), nth1(EI, Es, E0), E0 == E, ! ; EI = 0 ),
    Slot is P \/ (EI << 32).

% (each unit's bytes as a string: the tables of Pipeline as a list of
% byte codes were the compile's largest term, 45 MB)
placed_bytes([], T, T).
placed_bytes([G|Gs], L, T) :- group_bytes(G, L, T1), placed_bytes(Gs, T1, T).
group_bytes([], T, T).
group_bytes([PU|PUs], [S|L], T) :- unit_data(PU, Bs), string_codes(S, Bs), group_bytes(PUs, L, T).

unit_data(pu(u(_, [], 1, code(cspec(_, _, Leaves, _), _), _, _), RB, _, _, _, _), Bytes) :- !,
    leaves_bytes(Leaves, RB, End, Segs),
    End8 is max(RB + 8, (End + 7) // 8 * 8), Tail is End8 - End, length(TL, Tail), maplist(=(0), TL),
    append(Segs, Bytes0), append(Bytes0, TL, Bytes).
unit_data(pu(U0, RB, TB, OB, Stride, _), Bytes) :-
    U0 = u(_,Comps,Size,Rows,_,_),
    nb_getval(rd_words, NW), NW1 is NW - 1,
    maps_bytes(Comps, RB, MapBytes, MapEnd),
    (   kv_unit(RB, _, VMB, VMap)
    ->  % (the key values' classes after the maps, which end where it starts;
        % with no maps the unit starts there)
        length(VMap, NVM), PadR is RB - (VMB + NVM), length(PadRB, PadR), maplist(=(0), PadRB),
        append(VMap, PadRB, PadMB)
    ;   PadM is RB - MapEnd, length(PadMB, PadM), maplist(=(0), PadMB) ),
    row_index(0, Size, Rows, OB, Stride, Index),
    maplist(u32_bytes, Index, IB0), append(IB0, IB),
    Pad is TB - (RB + 4*(Size+1)), length(PadBytes, Pad), maplist(=(0), PadBytes),
    (   harmonic_unit(U0) -> row_totals_vec(0, Size, Rows, Totals)
    ;   pl_unit(U0) -> row_totals_pl(0, Size, Rows, Totals)
    ;   kv_unit(RB, _, _, VMap) -> kv_reps(VMap, Reps), row_totals_kv(0, Size, Rows, Reps, Totals)
    ;   row_totals(0, Size, Rows, Totals) ),
    maplist(f64_bytes, Totals, TB0), append(TB0, TotBytes),
    findall(Bs, ( member(_-Os, Rows), member(o(R,Cb,Db,P), Os),
                  (   harmonic_unit(U0) -> rate_vec(R, [RU|TailV]), maplist(f64_bytes, TailV, TailBs), append(TailBs, Tail)
                  ;   pl_unit(U0) -> rd_analyze:rate_ub(R, RU), rate_knots(R, Vs), seg_pairs(Vs, SPs),
                                     maplist(f64_bytes, SPs, SPBs), append(SPBs, Tail)
                  ;   rd_analyze:rate_ub(R, RU), Tail = [] ),
                  f64_bytes(RU, RBs), word_bytes(Cb, 0, CBs), word_bytes(Db, 0, DBs),
                  ( Stride - 16 * (NW - 1) >= 32 -> outcome_slot(P, R, Slot), u64_bytes(Slot, PBs) ; PBs = [] ),
                  findall(XBy, ( member(X, [Cb, Db]), between(1, NW1, Wd), word_bytes(X, Wd, XBs), member(XBy, XBs) ), XWBs),
                  append([RBs, CBs, DBs, PBs, Tail, XWBs], Bs) ), OBs0),
    append(OBs0, OBytes),
    append([MapBytes, PadMB, IB, PadBytes, TotBytes, OBytes], Bytes).

% (each leaf's padding and bytes as segments, joined once: an
% accumulator appended to at each leaf, in a lambda that copied it, was
% quadratic in the unit's leaf tables)
leaves_bytes([], O, O, []).
leaves_bytes([leaf(_, T, Vs, Base)|Ls], O0, End, [PL, VB|Segs]) :-
    Pad is Base - O0, length(PL, Pad), maplist(=(0), PL),
    (   T == i32 -> findall(X, ( member(V, Vs), U is V /\ 0xFFFFFFFF, u32_le(U, B4), member(X, B4) ), VB)
    ;   findall(X, ( member(V, Vs), F is float(V), f64_bytes(F, B8), member(X, B8) ), VB) ),
    length(VB, NB), O1 is Base + NB,
    leaves_bytes(Ls, O1, End, Segs).

% word Wd of a code (or of a stored outcome, which relative outcomes may
% make negative), 8 bytes
word_bytes(X, Wd, Bs) :- V is (X >> (64 * Wd)) /\ 0xFFFFFFFFFFFFFFFF, u64_bytes(V, Bs).

maps_bytes(Comps, RB, Bytes, End) :-
    findall(B, ( member(C, Comps), comp_blob(C, B) ), Bls),
    (   Bls == [] -> Bytes = [], End = RB
    ;   Bls = [blob(B0, _)|_],
        foldl(blob_bytes, Bls, []-B0, Bytes-End) ).

% the placed tables of a component: blob(Base, Bytes), in placement order
comp_blob(k(_,_,W,_,_,map(Cls,_,Base,Sz)), blob(Base, Vals)) :- map_vals(Cls, 1 << W, Sz, Vals).
comp_blob(dk(Ts,_,_,_), blob(Base, Bs)) :-
    member(t(_,_,_,Vs,Base), Ts), findall(B, ( member(V, Vs), U is V /\ 0xFFFFFFFF, u32_le(U, B4), member(B, B4) ), Bs).
comp_blob(dk(_,R,_,map(Cls,_,Base,Sz)), blob(Base, Vals)) :- map_vals(Cls, R, Sz, Vals).
blob_bytes(blob(Base, Vals), Acc-Off, Acc2-End) :-
    Pad is Base - Off, length(PadL, Pad), maplist(=(0), PadL),
    append([Acc, PadL, Vals], Acc2),
    length(Vals, L), End is Base + L.
map_vals(Cls, N, Sz, Vals) :-
    length(Cls, L), Extra is N - L, length(Ex, Extra), maplist(=(0), Ex),
    append(Cls, Ex, All),
    (   Sz =:= 1 -> Vals = All
    ;   findall(B, (member(V, All), B0 is V /\ 255, B1 is V >> 8, member(B, [B0,B1])), Vals) ).

% Total hazard of each row, summed in scan order (so the skip test u >= total
% agrees with scanning the row).
row_totals(K, Size, _, []) :- K >= Size, !.
row_totals(K, Size, Rows, [T|Ts]) :-
    ( Rows = [K-Os|Rows1] -> ub_sum(Os, 0.0, T) ; T = 0.0, Rows1 = Rows ),
    K1 is K+1, row_totals(K1, Size, Rows1, Ts).

% Units with key indicators (latest-held keys): per row, its total for each
% class of key values (Reps, a key value of each), each outcome at the mass
% the walk draws for that value (a rate with time or indicators at
% texpr_key_ub/3, from the expression alone, as the table of rd_vmass_off
% holds it)
row_totals_kv(K, Size, _, _, []) :- K >= Size, !.
row_totals_kv(K, Size, Rows, Reps, Ts) :-
    (   Rows = [K-Os|Rows1]
    ->  findall(T, ( member(V, Reps), row_mass(Os, V, T) ), T1)
    ;   findall(0.0, member(_, Reps), T1), Rows1 = Rows ),
    K1 is K+1, row_totals_kv(K1, Size, Rows1, Reps, Ts1), append(T1, Ts1, Ts).
row_mass(Os, V, T) :- row_mass(Os, V, 0.0, T).
% (plain loops: these run for every row of every unit)
row_mass([], _, T, T).
row_mass([o(R,_,_,_)|Os], V, A0, T) :- key_mass(R, V, U), A1 is A0 + U, row_mass(Os, V, A1, T).
ub_sum([], T, T).
ub_sum([o(R,_,_,_)|Os], A0, T) :- rd_analyze:rate_ub(R, U), A1 is A0 + U, ub_sum(Os, A1, T).
key_mass(x(_, E), V, U) :- !, texpr_key_ub(E, V, U).
key_mass(R, _, U) :- U is float(R).

% The classes of key values a unit's rows tell apart: values whose row
% totals agree on every row share a class (most units read one key and
% idle: three classes, not NV). VMap gives each value's class, numbered in
% order of first occurrence.
kv_classes(Rows, NV, NU, VMap) :-
    NV1 is NV - 1,
    findall(H, ( between(0, NV1, V), findall(T, ( member(_-Os, Rows), row_mass(Os, V, T) ), Ts), variant_sha1(Ts, H) ), Hs),
    kv_number(Hs, [], VMap), max_list([-1|VMap], Mx), NU is Mx + 1.
kv_number([], _, []).
kv_number([H|Hs], Seen, [C|Cs]) :-
    (   nth0(C0, Seen, H) -> C = C0, Seen1 = Seen
    ;   length(Seen, C), append(Seen, [H], Seen1) ),
    kv_number(Hs, Seen1, Cs).
% a key value of each class, in class order
kv_reps(VMap, Reps) :- max_list([-1|VMap], Mx), findall(V, ( between(0, Mx, C), once(nth0(V, VMap, C)) ), Reps).

% a table unit whose outcomes' rates read key or idle indicators, under the
% latest-held-key semantics (rd_nv > 1)
keyed_unit(u(_,_,_,Rows,_,_)) :-
    nb_current(rd_nv, NV), NV > 1, is_list(Rows),
    member(_-Os, Rows), member(o(x(_, E),_,_,_), Os), has_indicator(E), !.

% the key value of the site in global G, from its indicator mask: 0 no
% cursor, 1 a cursor and no key, k + 2 key k latest (bit k + 1)
keyv_instrs(G, Is) :-
    nb_getval(rd_kappa_slot, S),
    M = [i32_const(S), i32_load(0), global_get(G), i32_const(2), i32_shl, i32_add, i32_load(0)],
    append([M, [i32_const(0xFFFE), i32_and, i32_ctz, i32_const(1), i32_add], M, [i32_const(1), i32_and],
            M, [i32_const(0xFFFE), i32_and, select]], Is).
% the same for the site in local L
keyv_local_instrs(L, Is) :-
    nb_getval(rd_kappa_slot, S),
    M = [i32_const(S), i32_load(0), local_get(L), i32_const(2), i32_shl, i32_add, i32_load(0)],
    append([M, [i32_const(0xFFFE), i32_and, i32_ctz, i32_const(1), i32_add], M, [i32_const(1), i32_and],
            M, [i32_const(0xFFFE), i32_and, select]], Is).

% Harmonic units: the summed vector per row, flattened.
row_totals_vec(K, Size, _, []) :- K >= Size, !.
row_totals_vec(K, Size, Rows, Ts) :-
    (   Rows = [K-Os|Rows1] -> outcomes_vec(Os, V)
    ;   outcomes_vec([], V), Rows1 = Rows ),
    K1 is K+1, row_totals_vec(K1, Size, Rows1, Ts1), append(V, Ts1, Ts).

% Piecewise-linear units: (value, slope) per segment per row, summed in scan order.
row_totals_pl(K, Size, _, []) :- K >= Size, !.
row_totals_pl(K, Size, Rows, Ts) :-
    nb_getval(rd_pl, pl(_, Xs)), length(Xs, NK), NK2 is 2*NK,
    (   Rows = [K-Os|Rows1]
    ->  length(Z, NK2), maplist(=(0.0), Z),
        foldl([o(R,_,_,_), S0, S1]>>( rate_knots(R, Vs), seg_pairs(Vs, SP), maplist([A,B,C]>>(C is A+B), S0, SP, S1) ),
              Os, Z, T)
    ;   length(T, NK2), maplist(=(0.0), T), Rows1 = Rows ),
    K1 is K+1, row_totals_pl(K1, Size, Rows1, Ts1), append(T, Ts1, Ts).

row_index(K, Size, Rows, Addr, Stride, [Addr|Rest]) :-
    K =< Size,
    (   K =:= Size -> Rest = []
    ;   ( Rows = [K-Os|Rows1] -> length(Os, L) ; L = 0, Rows1 = Rows ),
        Addr1 is Addr + Stride*L, K1 is K+1,
        row_index(K1, Size, Rows1, Addr1, Stride, Rest) ).

% Neighbour table: the world's offsets, in its direction order, as (dx, dy)
% i32 pairs at dirs_base (room for 16). The kernel indexes it by direction.
dirs_bytes(Offs, Bytes) :-
    findall(B, ( member(d(X,Y), Offs), member(V, [X,Y]),
                 V32 is V /\ 0xFFFFFFFF, u32_bytes(V32, B4), member(B, B4) ), Bytes).

%% ---------------------------------------------------------------------------
%% Dispatch on the top-level tags (A, or A and B): one br_table selects the
%% group; an illegal tag combination takes the default branch and fires nothing.

dispatch_code(Mode, D, Placed, Tail, Body) :-
    tail_expr(Tail, TE),
    rd_ir:ir_dispatch(Mode, D, Placed, TE, Prog), rd_ir:ir_lower(Prog, Body).
tail_expr([i32_const(V)], c(i32, V)).
tail_expr([local_get(R)], reg(R)).

% dirb(+Local, -Instrs): in a model with r/6, the direction in Local, put into
% b's top bits (rd_analyze, dir_shift/1) before b is passed to the dispatch;
% nothing otherwise
dirb(L, Is) :-
    (   nb_current(rd_dir_bits, true)
    ->  rd_analyze:dir_shift(Sh), Is = [ local_get(L), i64_extend_i32_u, i64_const(Sh), i64_shl, i64_or ]
    ;   Is = [] ).

% switch(+Selector, +Bodies, -Instrs): Selector leaves an index on the stack
% and ends in a br_table over 0..n-1 (n = default); each body runs, then
% falls out to the end of the switch.
switch(Selector, Bodies, [block(Out)]) :-
    length(Bodies, N),
    foldl({N}/[B, I-In, I1-[block(In)|B1]]>>( Depth is N - 1 - I, append(B, [br(Depth)], B1), I1 is I+1 ),
          Bodies, 0-Selector, _-Out).

% The units' code (tests, key, row skip, the walk of a row and the fire of
% an outcome) is the pair program of lib/rd_ir.pl, lowered there; the
% effects of firing an outcome on the kernel's state follow.

% bondfix(From, D0, End, Back, New, Kind): a carried bond's partner, the
% neighbour of From's site (home: global 37, neighbour: 38) in direction D0,
% has its port of end End that points Back (toward From) rewritten to point
% New (toward the cell that now holds the bond). Its state is read and its
% alternative's ports (from the tag) are tried in turn for one of end End
% whose field holds Back; none: the partner does not point back, and is
% left alone. First every fix-up is checked, before any effect: the port's
% kind must meet Kind, and the partner's new state must be legal, else the
% outcome does not happen (the attempt returns 0 and writes nothing). Then,
% after the other effects, each is written.
% bondsym(From, Src, Off, FieldCT, End, To, M, Kind): the same, with D0 the
% value of an input field (a port passed through, rd_analyze): read when the
% outcome fires (null: nothing to do), and Back and New found from it.
bondfix_instrs(Copies, _, []) :- \+ bond_prog(Copies), !.
bondfix_instrs(Copies, Pass, Is) :-
    nb_getval(rd_bond_layout, bl(K, _, _, _, _, _, _, _, _, _, _)),
    findall(I, ( member(bondfix(From, D0, End, Back, New, Kind), Copies),
                 ( New == null -> NI = K ; NI = New ),          % (index K of the encodings is null)
                 Dirs = [i32_const(D0), local_set(10), i32_const(Back), local_set(20), i32_const(NI), local_set(21)],
                 % (New null: a release, best effort, bond_partner)
                 ( New == null -> Rel = true ; Rel = false ),
                 bond_partner(Pass, From, End, Kind, Rel, P), append(Dirs, P, I) ), Iss),
    findall([block(B)], ( member(bondsym(From, Src, Off, FCT, End, To, M, Kind), Copies),
                          bondsym_dirs(From, Src, Off, FCT, To, M, Dirs),
                          bond_partner(Pass, From, End, Kind, false, P), append(Dirs, P, B) ), Jss),
    append(Iss, Is0), append(Jss, Js0), append(Is0, Js0, Is).

% the directions of a carried port whose direction is an input field: D0
% (local 10) decoded from the field's code, Back its opposite (20), New the
% opposite of the carried direction (21); a null field leaves the block
bondsym_dirs(From, Src, Off, FCT, To, M, Dirs) :-
    nb_getval(rd_bond_layout, bl(K, _, _, _, _, _, _, _, _, _, _)),
    nb_getval(rd_bond_offs, Offs),
    ct_width(FCT, W), word0(Off, W), Mask is (1 << W) - 1, src_local(Src, L),
    NC is 1 << W, NC1 is NC - 1,
    findall(E, ( between(0, NC1, C), ( catch(decode(FCT, C, V), _, fail), integer(V) -> E = V ; E = 15 ) ), Dec),
    K1 is K - 1,
    findall(E, ( between(0, K1, D), opposite_dir(Offs, D, E) ), Opp),
    findall(E, ( between(0, K1, D), ( carried_dir(Offs, From, To, M, D, D1), opposite_dir(Offs, D1, E0) -> E = E0 ; E = 15 ) ), New),
    nibbles(Dec, PDec), nibbles(Opp, POpp), nibbles(New, PNew),
    ( Off =:= 0 -> Sh = [] ; Sh = [i64_const(Off), i64_shr_u] ),
    append([ [local_get(L)], Sh,
             [ i64_const(Mask), i64_and, i32_wrap_i64, i32_const(2), i32_shl, local_set(16),
               i64_const(PDec), local_get(16), i64_extend_i32_u, i64_shr_u, i32_wrap_i64, i32_const(15), i32_and, local_tee(10),
               i32_const(15), i32_eq, br_if(0),
               i64_const(POpp), local_get(10), i32_const(2), i32_shl, i64_extend_i32_u, i64_shr_u, i32_wrap_i64, i32_const(15), i32_and, local_set(20),
               i64_const(PNew), local_get(10), i32_const(2), i32_shl, i64_extend_i32_u, i64_shr_u, i32_wrap_i64, i32_const(15), i32_and, local_tee(21),
               i32_const(15), i32_eq, br_if(0) ] ], Dirs).
opposite_dir(Offs, D, E) :- nth0(D, Offs, d(X, Y)), X1 is -X, Y1 is -Y, nth0(E, Offs, d(X1, Y1)), !.
carried_dir(Offs, From, To, M, D0, D1) :-
    nth0(D0, Offs, d(OX, OY)), nth0(M, Offs, d(MX, MY)),
    ( From == home -> FX = 0, FY = 0 ; FX = MX, FY = MY ), ( To == home -> TX = 0, TY = 0 ; TX = MX, TY = MY ),
    PX is FX + OX, PY is FY + OY, \+ ( PX =:= 0, PY =:= 0 ), \+ ( PX =:= MX, PY =:= MY ),
    VX is PX - TX, VY is PY - TY, nth0(D1, Offs, d(VX, VY)), !.
nibbles(Es, P) :- foldl([E, I-P0, I1-P1]>>(P1 is P0 \/ (E << (4 * I)), I1 is I + 1), Es, 0-0, _-P0), signed64(P0, P).

% one partner fix-up, its directions already in locals 10 (D0), 20 (Back)
% and 21 (New; K for null). A release (Rel true) is best effort: nothing is
% checked before the event, and when it is written the partner keeps its
% port if its new state is not legal or it is the pair's other cell (global
% 38 for a fix-up from home, 37 from the neighbour; -1 in a site attempt),
% whose new state the outcome gives.
bond_partner(check, _, _, _, true, []) :- !.
bond_partner(Pass, From, End, rep(Kind, ToS, P1), Rel, Is) :-
    nb_getval(rd_bond_layout, bl(K, TagW, MaxP, AOff, DOff, KindOff, COff, NK, Kinds, _, _)), nb_getval(rd_grid_off, GridOff),
    legal_test(Legal),
    ( From == home -> G = 37 ; G = 38 ),
    ( End == in -> E = 0 ; E = 1 ),
    TagMask is (1 << TagW) - 1, Slot2 is 2 * MaxP, Stride is (K + 2) * 8, Enc0 is DOff + 8,
    ( nth0(KI, Kinds, Kind) -> true ; KI = -1 ),
    neighbour_code(Nb0), map_locals(Nb0, [3-10, 4-11, 5-12, 10-13, 11-14, 12-15, 13-16], Nb),
    MaxP1 is MaxP - 1,
    findall(SlotIs, ( between(0, MaxP1, J), A1 is AOff + 2 * J, A2 is A1 + 1,
                      SlotIs = [ local_get(16), i32_load8_u(A1), local_tee(18),
                                 if([ local_get(16), i32_load8_u(A2), i32_const(E), i32_eq,
                                      if([ local_get(17), local_get(18), i32_const(Stride), i32_mul, i64_load(DOff), i64_and,
                                           local_get(18), i32_const(Stride), i32_mul, local_get(20), i32_const(3), i32_shl, i32_add,
                                           i64_load(Enc0), i64_eq,
                                           br_if(2) ]) ]) ] ), SlotIss),
    append(SlotIss, Slots),
    % (the new state: the field replaced)
    NewCode = [ local_get(17), local_get(18), i32_const(Stride), i32_mul, i64_load(DOff), i64_const(-1), i64_xor, i64_and,
                local_get(18), i32_const(Stride), i32_mul, local_get(21), i32_const(3), i32_shl, i32_add, i64_load(Enc0),
                i64_or, local_set(19) ],
    (   Pass == check
    ->  ( KI < 0 -> KindCheck = [i32_const(0), return]
        ;   KindCheck = [ local_get(18), i32_load8_u(KindOff), i32_const(NK), i32_mul, i32_const(KI), i32_add,
                          i32_load8_u(COff), i32_eqz, if([i32_const(0), return]) ] ),
        append([ KindCheck, NewCode, Legal, [ i32_eqz, if([i32_const(0), return]) ] ], Act)
    ;   nb_getval(rd_dirty_off, YOff), YOff4 is YOff + 4,
        Write = [ local_get(11), i32_const(3), i32_shl, local_get(19), i64_store(GridOff),
                  % the partner's site, for the kernels that keep per-cell rates (at most 16)
                  i32_const(YOff), i32_load(0), local_tee(16), i32_const(16), i32_lt_u,
                  if([ local_get(16), i32_const(2), i32_shl, local_get(11), i32_store(YOff4),
                       i32_const(YOff), local_get(16), i32_const(1), i32_add, i32_store(0) ]) ],
        (   Rel == true
        ->  ( From == home -> GO = 38 ; GO = 37 ),
            append([ NewCode, Legal, [ local_get(11), global_get(GO), i32_ne, i32_and, if(Write) ] ], Act)
        ;   append(NewCode, Write, Act) ) ),
    append(Slots, [i32_const(0), local_set(18)], Slots1),
    % no port points back: no bond, so the port the outcome gave the To cell
    % (scratch 0 home, 8 neighbour) is reset to null, checked before any
    % write, and the outcome stays legal or does not happen
    (   Pass == check
    ->  nb_getval(rd_bond_names, bn(NOff, Pairs)), length(Pairs, NPairs), nth0(PI, Pairs, P1),
        ( ToS == home -> Sc = 0 ; Sc = 8 ), ( End == in -> EO = 1 ; EO = 0 ),   % (the carried end: End's opposite)
        PE is 2 * PI + EO, Row is 2 * NPairs, EncNull is Enc0 + K * 8,
        Repair = [ i32_const(0), i64_load(Sc), local_tee(19), i32_wrap_i64, i32_const(TagMask), i32_and,
                   i32_const(Row), i32_mul, i32_const(PE), i32_add, i32_load8_u(NOff), local_tee(18),
                   if([ local_get(19), local_get(18), i32_const(Stride), i32_mul, i64_load(DOff), i64_const(-1), i64_xor, i64_and,
                        local_get(18), i32_const(Stride), i32_mul, i64_load(EncNull), i64_or, local_set(19) | RepairTail ]) ],
        append(Legal, [ i32_eqz, if([i32_const(0), return]), i32_const(0), local_get(19), i64_store(Sc) ], RepairTail),
        Then = [ local_get(18), if(Act, Repair) ]
    ;   Then = [ local_get(18), if(Act) ] ),
    append([ [ global_get(G), local_tee(9), global_get(1), i32_rem_u, local_set(13),
               local_get(9), global_get(1), i32_div_u, local_set(14) ],
             Nb,
             [ local_get(11), i32_const(3), i32_shl, i64_load(GridOff), local_tee(17),
               i32_wrap_i64, i32_const(TagMask), i32_and, i32_const(Slot2), i32_mul, local_set(16),
               block(Slots1) ],
             Then ], Is).

% the outputs (scratch 0 and 8) of an outcome with computed copies must be
% legal states (cell/1 rules on ports, which tabulation could not check)
legal_outputs_check(Is) :-
    legal_test(Legal),
    findall(I, ( member(A, [0, 8]),
                 append([ [i32_const(0), i64_load(A), local_set(19)], Legal, [i32_eqz, if([i32_const(0), return])] ], I) ), Iss),
    append(Iss, Is).

% legal_test(-Is): 1 if the state code in local 19 is legal (cell/1), else
% 0 (lib/rd_bond.pl, legal_tables): the record of its tag (address in
% local 16) gives the bits that must be 0 and, for each piece, a shift, a
% mask and the base of the piece's byte map
legal_test(Is) :-
    nb_getval(rd_bond_layout, bl(_, TagW, _, _, _, _, _, _, _, LOff, lg(RecSize, NSlots, MOff))),
    TagMask is (1 << TagW) - 1,
    NS1 is NSlots - 1,
    findall(SIs, ( between(0, NS1, J), O1 is LOff + 8 + 20 * J, O2 is O1 + 8, O3 is O1 + 16,
                   SIs = [ local_get(19), local_get(16), i64_load(O1), i64_shr_u, local_get(16), i64_load(O2), i64_and, i32_wrap_i64,
                           local_get(16), i32_load(O3), i32_add, i32_load8_u(MOff), i32_and ] ), Slots),
    append([ [ local_get(19), i32_wrap_i64, i32_const(TagMask), i32_and, i32_const(RecSize), i32_mul, local_set(16),
               local_get(19), local_get(16), i64_load(LOff), i64_and, i64_eqz ] | Slots ], Is).

% renumber the locals of an instruction list
map_locals([], _, []).
map_locals([I|Is], Map, [J|Js]) :- map_local(I, Map, J), map_locals(Is, Map, Js).
map_local(local_get(N), Map, local_get(M)) :- !, ( memberchk(N-M, Map) -> true ; M = N ).
map_local(local_set(N), Map, local_set(M)) :- !, ( memberchk(N-M, Map) -> true ; M = N ).
map_local(local_tee(N), Map, local_tee(M)) :- !, ( memberchk(N-M, Map) -> true ; M = N ).
map_local(if(T), Map, if(T1)) :- !, map_locals(T, Map, T1).
map_local(if(T, E), Map, if(T1, E1)) :- !, map_locals(T, Map, T1), map_locals(E, Map, E1).
map_local(block(B), Map, block(B1)) :- !, map_locals(B, Map, B1).
map_local(block(T, B), Map, block(T, B1)) :- !, map_locals(B, Map, B1).
map_local(loop(B), Map, loop(B1)) :- !, map_locals(B, Map, B1).
map_local(I, _, I).

bond_effects(Placed, Opts) :-
    memberchk(bonds(bonds(_, _)), Opts),
    \+ \+ ( member(G, Placed), member(PU, G), arg(1, PU, u(_,_,_,_,Progs,_)), member(P, Progs), bond_prog(P) ).

% a program that carries bonds: fix-ups, or computed copies of ports
bond_prog(P) :- ( member(bondfix(_,_,_,_,_,_), P) ; member(bondsym(_,_,_,_,_,_,_,_), P) ; member(mp(_,_,_,_,_,_,_), P) ), !.   % (gains to A's terminal before the cursors move)

% unlatch: an outcome whose rate read a key fired at the source site, which
% has processed its keys: its latched taps (mask bits 16 and up) are released
unlatch_instrs(Copies, Is) :-
    (   memberchk(unlatch, Copies)
    ->  kappa_addr(37, A), unlatch_store(A, Is)
    ;   Is = [] ).

% Releasing the latches of the mask at address A (instructions leaving it).
% Independent keys: bits 16 and up (each key latched) clear. Latest-held
% keys: bits 1 to 15 hold the latest key L and bits 16 to 30 the key that is
% latest once the latches are released (the latest held, or none); with
% latches pending (bit 31) the latter moves down into the place of L and
% the upper half clears.
unlatch_store(A, Is) :-
    (   nb_current(rd_keys_mode, latest)
    ->  append([A, A, [i32_load(0), i32_const(1), i32_and], A, [i32_load(0), i32_const(15), i32_shr_u, i32_const(0xFFFE), i32_and, i32_or],
                A, [i32_load(0)], A, [i32_load(0), i32_const(0), i32_lt_s, select, i32_store(0)]], Is)
    ;   append([A, A, [i32_load(0), i32_const(0xFFFF), i32_and, i32_store(0)]], Is) ).

% the address of the indicator mask of the site in global G
kappa_addr(G, [i32_const(S), i32_load(0), global_get(G), i32_const(2), i32_shl, i32_add]) :-
    nb_getval(rd_kappa_slot, S).

% Site reactions (lib/rd_site.pl): u past the pair bound P is a site attempt
% at site i (local 2, state in local 6): count the neighbours whose state
% matches (the increment table), and walk the row for (state, counts) with
% u' = (u - P) k, writing the new state at i if one is chosen. Locals: 3 the
% direction, 4 the neighbour, 14 the count, 12 the row, 30 u.
% rows of Omax (f64 rate, i64 new state) per (code, counts), padded
% (with key and idle indicators, NC corners per (code, counts), the corner
% innermost: a row's counts then end with its corner)
site_rows_bytes(NCl, K, NP, NC, Rows, Omax, Bytes) :-
    nb_getval(rd_site_es, ES),
    NC1 is NC - 1,
    findall((C0-Ns)-Os, member(row(C0, Ns, Os), Rows), KVs), list_to_assoc(KVs, RowA),
    findall(Bs, ( between(1, NCl, C1), C0 is C1 - 1, length(Ns0, NP),
                  maplist({K}/[N]>>between(0, K, N), Ns0),
                  between(0, NC1, Cn), ( NC > 1 -> append(Ns0, [Cn], NsC) ; NsC = Ns0 ),
                  ( get_assoc(C0-NsC, RowA, Os) -> true ; Os = [] ),
                  length(Os, NO), Pad is Omax - NO,
                  findall(EB, ( member(Cc-R0, Os), site_entry_rate(R0, R, EI), ( float(R), R > 1.0e308 -> RF = inf ; RF is float(R) ), f64_bytes(RF, RB),
                                ( nb_getval(rd_site_timed, true) -> u64_bytes(EI, IB) ; IB = [] ),
                                (   Cc = sw(Code, Mt)
                                ->  word_bytes(Mt, 0, MB), nb_getval(rd_words, NW), NW1 is NW - 1,
                                    findall(B, ( between(0, NW1, Wd), word_bytes(Code, Wd, WB), member(B, WB) ), CBs),
                                    append([RB, MB, IB, CBs], EB)
                                ;   u64_bytes(Cc, CB), append([RB, CB, IB], EB) ) ), EBs),
                  length(Zs, Pad), maplist({ES}/[Z]>>( length(Z, ES), maplist(=(0), Z) ), Zs),
                  append(EBs, Zs, EBs1), append(EBs1, Bs) ), Bss),
    append(Bss, Bytes).

% a site outcome's stored rate and expression index (rd_texprs, 1..; 0
% for a constant rate)
site_entry_rate(x(U, E), U, EI) :- !, nb_getval(rd_texprs, Es), nth1(EI, Es, E0), E0 == E, !.
site_entry_rate(R, R, 0).

u32_le(X, [B0, B1, B2, B3]) :- B0 is X /\ 255, B1 is (X >> 8) /\ 255, B2 is (X >> 16) /\ 255, B3 is (X >> 24) /\ 255.

% A site reaction's bond fix-ups (release/1, carry(home:P, home:Q): rd_site
% gives each distinct list an index, stored in bits 32..47 of the outcome's
% new state). attempt(a, prog, u) with u < 0 runs program prog for the site
% in global 37, whose new state (a, without the program bits or bit 63) is
% at scratch 0: the check pass (a partner's kind and new state legal, else
% 0: the event does not happen) and the write pass, leaving the state at
% scratch 0, repaired where a partner did not point back; 1 if it went
% ahead. Nothing when the model has no such fix-ups.
site_fix_entry(Is) :-
    (   nb_current(rd_site_progs, Ps), Ps \== [], nb_current(rd_bond_layout, bl(_,_,_,_,_,_,_,_,_,_,_))
    ->  findall(B, ( member(P, Ps), bondfix_instrs(P, check, C), bondfix_instrs(P, write, W),
                     append([C, W, [i32_const(1), return]], B) ), Bodies),
        length(Ps, NP), numlist(1, NP, Ls),
        switch([local_get(1), i32_wrap_i64, br_table([NP|Ls], NP)], [[i32_const(1), return]|Bodies], Sw),
        (   nb_getval(rd_dirty_off, DO), DO \== none -> Reset = [i32_const(DO), i32_const(0), i32_store(0)] ; Reset = [] ),
        append([Reset, Sw, [i32_const(1), return]], Fix),
        Is = [local_get(2), f64_const(0.0), f64_lt, if(Fix)]
    ;   Is = [] ).

% site_checked(Load, Write, Is): a site outcome's new state, Load (an i64,
% maybe with program bits 32..47 and bit 63), written by Write (given the
% instructions that load the state to write) at the site in local 2: with
% no program, as it is; with one, through its fix-ups (site_fix_entry),
% written only if they go ahead. Local 9 is scratch (an i64), and the event
% count (local 8) is the caller's.
site_checked(Load, Write, Is) :-
    (   nb_current(rd_site_progs, Ps), Ps \== []
    ->  call(Write, [local_get(9), i64_const(-281470681743361), i64_and], Plain),     % (the program bits cleared)
        call(Write, [i32_const(0), i64_load(0), local_get(9), i64_const(-9223372036854775808), i64_and, i64_or], Fixed),
        append([ Load, [ local_set(9), local_get(9), i64_const(32), i64_shr_u, i64_const(65535), i64_and, i64_eqz,
                         if(Plain, [ i32_const(0), local_get(9), i64_const(4294967295), i64_and, i64_store(0),
                                     local_get(2), global_set(37), i32_const(-1), global_set(38),   % (no other cell: a release skips none)
                                     local_get(9), i64_const(4294967295), i64_and,
                                     local_get(9), i64_const(32), i64_shr_u, i64_const(65535), i64_and,
                                     f64_const(-1.0), call(site_fn(attempt)), if(Fixed) ]) ] ], Is)   % (call(1), not wrapped by fire_calls: the globals are set here)
    ;   call(Write, Load, Is) ).

site_fire(GridOff, Scale, NbIs, PairFire, Fire) :-
    nb_getval(rd_site_layout, SL), nb_getval(rd_hood_layout, HL),
    (   ( SL \== none ; HL \== none )
    ->  (   nb_getval(rd_site, site(_, _, _, _, _, SMs0, _, _, _, _)-P)
        ->  ( SL == none -> SMs = 0 ; SMs = SMs0 )
        ;   nb_getval(rd_hood, _-P), SMs = 0 ),
        PF is float(P), SMsF is float(SMs),
        ( SL == none -> SiteBody = [] ; site_body(GridOff, NbIs, SL, SiteBody) ),
        ( HL == none -> HoodBody = [] ; hood_body(GridOff, NbIs, HL, HoodBody) ),
        % u' = (u - P) k: past the pair bound, the site's share (Ms), then the
        % neighborhood rules' (Mh)
        U = [ local_get(30), f64_const(PF), f64_sub, global_get(3), f64_convert_i32_u, f64_mul, local_set(30) ],
        (   SL == none -> append(U, HoodBody, Site)
        ;   HL == none -> append(U, SiteBody, Site)
        ;   append(U, [ local_get(30), f64_const(SMsF), f64_lt,
                        if(SiteBody, [ local_get(30), f64_const(SMsF), f64_sub, local_set(30) | HoodBody ]) ], Site) ),
        % PairFire is a, b (and with r/6 the direction bits, dirb/2), the six
        % instructions of u, then the call: reuse it with u in local 30
        dirb(3, DB3), length(DB3, NDB), NSkip is 8 + NDB, length(Skip, NSkip), append(Skip, PairCall, PairFire),
        append([[local_get(6), local_get(7)], DB3, [local_get(30) | PairCall]], SiteCall),
        Fire = [ local_get(9), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(Scale), f64_mul,
                 local_tee(30), f64_const(PF), f64_lt,
                 if(SiteCall, Site) ]
    ;   Fire = PairFire ).

% a site attempt with u' (in local 30) below Ms: count the neighbours, find
% the row and walk it
site_body(GridOff, NbIs, sl(_, RowsOff, K1, Omax), Site) :-
    nb_getval(rd_site_es, ES),
    O16 is Omax * ES,
    % (unrolled over the k directions, so the certificate's static count is exact)
    nb_getval(rd_world_degree, Deg), Deg1 is Deg - 1,
    findall(Is, ( between(0, Deg1, D),
                  append([ [ i32_const(D), local_set(3) ], NbIs,
                           [ local_get(14), local_get(4), i32_const(3), i32_shl, i64_load(GridOff),
                             call(site_fn(inc)), i32_add, local_set(14) ] ], Is) ), Iss),
    append(Iss, Count),
    findall(E, ( between(1, Omax, E1), O is RowsOff + ES * (E1 - 1), O8 is O + 8,
                 (   nb_getval(rd_site_long, false)
                 ->  site_word(O8, GridOff, Word),
                     site_checked(Word,
                                  [L, W]>>( site_write(2, GridOff, L, W0), append(W0, [local_get(8), i32_const(1), i32_add, local_set(8)], W) ),
                                  Write)
                 ;   site_long_write(O, 2, [local_get(8), i32_const(1), i32_add, local_set(8)], Write) ),
                 ( nb_getval(rd_site_timed, true) -> site_thin(O, Thin) ; Thin = [] ),
                 append([Thin, Write, [br(1)]], Then),
                 E = [ local_get(30), local_get(12), f64_load(O), f64_sub, local_tee(30), f64_const(0.0), f64_lt,
                       if(Then) ] ), Walks),
    append(Walks, Walk),
    site_corner(2, Corner),
    append([ [ i32_const(0), local_set(14) ], Count, [
               local_get(6), call(site_fn(class)), i32_const(K1), i32_mul, local_get(14), i32_add ], Corner, [
               i32_const(O16), i32_mul, local_set(12),
               block(Walk) ] ], Site).

% A time-dependent site outcome (with time-dependent site rates, its
% expression index at +16, 0 for a constant rate) is thinned when chosen: it
% happens with probability r(now) / U, U the stored bound (as a pair
% outcome's, timed_pieces/3); otherwise nothing happens (the branch leaves
% the walk's block). (Decided by rd_site_timed, not the entry size: a long
% entry of a state wider than 32 bits holds the new state's words at +16
% when no site rate depends on time, and reading them as an index thinned
% every site outcome away.)
site_thin(O, [ local_get(12), i32_load(O16), if([ local_get(12), i32_load(O16), global_get(9), call(23),
                                                      call(0), i64_const(11), i64_shr_u, f64_convert_i64_u,
                                                      f64_const(1.1102230246251565e-16), f64_mul,
                                                      local_get(12), f64_load(O), f64_mul,
                                                      f64_le, br_if(2) ]) ]) :-
    O16 is O + 16.

% A neighborhood rule's attempt (update_hood/6, lib/rd_hood.pl) with u' (in
% local 30) below Mh: the row of the cell (local 2, state in local 6) and its
% k neighbours, idx(a) NS^k + sum_d idx(b_d) NS^d, from the dense index of
% each code; then its block of outcomes, each (f64 rate, i64 new state of the
% cell, i64 new state of each neighbour in direction order), walked until u'
% falls below 0, when the cell and every neighbour are written. Locals: 3 the
% direction, 4 the neighbour, 32 the row (then the outcome), 33 the outcomes
% left. Not unrolled over outcomes: the certificate counts the walk once.
hood_body(GridOff, NbIs, hl(IdxOff, RowOff, NS, K, NRows), Is) :-
    K1 is K - 1, NSK is NS ** K, OutSize is 16 + 8 * K,
    findall(I, ( between(0, K1, D), Mul is NS ** D,
                 append([ [ i32_const(D), local_set(3) ], NbIs,
                          [ local_get(32), local_get(4), i32_const(3), i32_shl, i64_load(GridOff), i32_wrap_i64,
                            i32_const(1), i32_shl, i32_load16_u(IdxOff), i32_const(Mul), i32_mul, i32_add, local_set(32) ] ], I) ), Iss),
    append(Iss, Row),
    findall(W, ( between(0, K1, D), DO is 16 + 8 * D,
                 append([ [ i32_const(D), local_set(3) ], NbIs,
                          [ local_get(4), i32_const(3), i32_shl, local_get(32), i64_load(DO), i64_store(GridOff) ] ], W) ), Ws),
    append(Ws, WriteNbs),
    append([ [ local_get(2), i32_const(3), i32_shl, local_get(32), i64_load(8), i64_store(GridOff) ], WriteNbs,
             [ local_get(8), i32_const(1), i32_add, local_set(8), br(2) ] ], Write),
    Walk = [ local_get(33), i32_eqz, br_if(1),
             local_get(30), local_get(32), f64_load(0), f64_sub, local_tee(30), f64_const(0.0), f64_lt, if(Write),
             local_get(32), i32_const(OutSize), i32_add, local_set(32),
             local_get(33), i32_const(1), i32_sub, local_set(33), br(0) ],
    append([ [ local_get(6), i32_wrap_i64, i32_const(1), i32_shl, i32_load16_u(IdxOff), i32_const(NSK), i32_mul, local_set(32) ], Row,
             [ local_get(32), i32_const(NRows), i32_lt_u,
               if([ local_get(32), i32_const(2), i32_shl, i32_load(RowOff), local_tee(32),
                    if([ local_get(32), i32_load(0), local_set(33),
                         local_get(32), i32_const(8), i32_add, local_set(32),
                         block([loop(Walk)]) ]) ]) ] ], Is).

% With key and idle indicators in site rates: the row index (code K1 + counts)
% becomes that times the corners plus the site's corner, from its mask (local
% 13 holds it): bit j, indicator j of rd_site_inds
site_corner(SiteLocal, Is) :-
    (   nb_current(rd_site_inds, Inds), Inds \== []
    ->  length(Inds, NI), NC is 1 << NI,
        nb_getval(rd_kappa_slot, S), nb_getval(rd_key_names, Ks),
        findall(B, ( nth0(J, Inds, I),
                     (   I == '$idle' -> B0 = [i32_const(1), local_get(13), i32_const(1), i32_and, i32_sub]
                     ;   nb_current(rd_keys_mode, latest)
                     ->  nth0(G, Ks, I), H is G + 1,
                         B0 = [local_get(13), i32_const(H), i32_shr_u, i32_const(1), i32_and]
                     ;   nth0(G, Ks, I), H is G + 1, L is G + 16,
                         B0 = [local_get(13), i32_const(H), i32_shr_u, local_get(13), i32_const(L), i32_shr_u, i32_or, i32_const(1), i32_and] ),
                     ( J =:= 0 -> B = B0 ; append(B0, [i32_const(J), i32_shl, i32_or], B) ) ), Bs),
        append(Bs, Bits),
        append([ [ i32_const(NC), i32_mul,
                   i32_const(S), i32_load(0), local_get(SiteLocal), i32_const(2), i32_shl, i32_add, i32_load(0), local_set(13) ],
                 Bits, [ i32_add ] ], Is)
    ;   Is = [] ).

% Write a site outcome's new state (Load leaves it, an i64) at the site in
% SiteLocal; with key indicators in site rates, bit 63 marks an outcome that
% processed a key: it is cleared, and the site's latched taps released
site_write(SiteLocal, GridOff, Load, Is) :-
    (   nb_current(rd_site_inds, Inds), member(I, Inds), I \== '$idle'
    ->  nb_getval(rd_kappa_slot, S),
        A = [i32_const(S), i32_load(0), local_get(SiteLocal), i32_const(2), i32_shl, i32_add],
        append([ [local_get(SiteLocal), i32_const(3), i32_shl], Load, [i64_const(0x7FFFFFFFFFFFFFFF), i64_and, i64_store(GridOff)],
                 Load, [i64_const(0), i64_lt_s, if(Rel)] ], Is),
        unlatch_store(A, Rel)
    ;   append([[local_get(SiteLocal), i32_const(3), i32_shl], Load, [i64_store(GridOff)]], Is) ).

% With cursor effects or key and idle indicators, each kernel's call of the
% attempt function (call(1)) first records the two sites in globals 37 and 38,
% where the fired program and the indicators find them; without them the
% kernels are unchanged.
fire_calls(Is0, Is) :-
    (   \+ nb_getval(rd_cursor_fx, true), \+ nb_getval(rd_indicators, true), \+ nb_getval(rd_bond_fx, true),
        nb_getval(rd_words, 1) -> Is = Is0
    ;   maplist(fire_call, Is0, Iss), append(Iss, Is) ).
fire_call(call(1), Is) :- !,
    (   \+ nb_getval(rd_cursor_fx, true), \+ nb_getval(rd_indicators, true), \+ nb_getval(rd_bond_fx, true) -> M = []
    ;   M = [local_get(2), global_set(37), local_get(4), global_set(38)] ),
    wide_cells_at(2, 4, X),
    append([M, X, [call(1)]], Is).
fire_call(block(B), [block(B1)]) :- !, fire_calls(B, B1).
fire_call(block(T, B), [block(T, B1)]) :- !, fire_calls(B, B1).
fire_call(loop(B), [loop(B1)]) :- !, fire_calls(B, B1).
fire_call(if(T), [if(T1)]) :- !, fire_calls(T, T1).
fire_call(if(T, E), [if(T1, E1)]) :- !, fire_calls(T, T1), fire_calls(E, E1).
fire_call(I, [I]).

% Terminal slots: the most terminals a game has at once.
cursor_slots(32).

% the address of the cursor-map entry of the site in global G
cur_addr(G, [i32_const(S), i32_load(0), global_get(G), i32_const(2), i32_shl, i32_add]) :- nb_getval(rd_cur_slot, S).

% gain(M, N): to the terminal whose cursor is at A (global 37), if any:
% term_gains[(slot) * NGain + k] += N. Local 3 holds the slot + 1.
gain_instrs(Copies, Is) :-
    findall(I, ( member(gain(Me, N), Copies), nb_getval(rd_gain_meters, Ms), nth0(K, Ms, Me), length(Ms, NG),
                 nb_getval(rd_tgain_off, Off), A is Off + 8 * K - 8 * NG, Stride is 8 * NG, F is float(N),
                 cur_addr(37, CA),
                 Addr = [local_get(3), i32_const(Stride), i32_mul, i32_const(A), i32_add],
                 append([CA, [i32_load(0), local_tee(3), if(Body)]], I),
                 append([Addr, Addr, [f64_load(0), f64_const(F), f64_add, f64_store(0)]], Body) ), Iss),
    append(Iss, Is).

% all_gain(M, N): counter[k] += N, read by the game layer for every terminal
all_gain_instrs(Copies, Is) :-
    findall(I, ( member(all_gain(Me, N), Copies), nb_getval(rd_gain_meters, Ms), nth0(K, Ms, Me),
                 nb_getval(rd_gain_off, Off), A is Off + 8 * K, F is float(N),
                 I = [i32_const(A), i32_const(A), f64_load(0), f64_const(F), f64_add, f64_store(0)] ), Iss),
    append(Iss, Is).

% remove(source), remove(target): the cursor at A (global 37) or B (38) is
% removed: its slot's site becomes -2, the map and its indicator mask clear
remove_instrs(Copies, Is) :-
    findall(I, ( member(remove(W), Copies), ( W == source -> G = 37 ; G = 38 ),
                 cur_addr(G, CA), nb_getval(rd_pos_off, PO), PO4 is PO - 4,
                 ( nb_current(rd_indicators, true) -> kappa_addr(G, KA), append(KA, [i32_const(0), i32_store(0)], KC) ; KC = [] ),
                 ( W == target, nb_current(rd_rekey_flag, RKF), RKF \== none -> RK = [i32_const(RKF), i32_const(1), i32_store(0)] ; RK = [] ),
                 append([ [local_get(3), i32_const(4), i32_mul, i32_const(-2), i32_store(PO4)], CA, [i32_const(0), i32_store(0)], KC, RK ], Then),
                 append([CA, [i32_load(0), local_tee(3), if(Then)]], I) ), Iss),
    append(Iss, Is).

% reset_clock(home), reset_clock(neighbour): bits 1 and 2 of the reset flag
% word, which the clocked kernel reads after the event (event_run_body0):
% that cell's clock restarts as if its state had changed
reset_instrs(Copies, Is) :-
    findall(B, ( member(reset_clock(W), Copies), ( W == home -> B = 1 ; B = 2 ) ), Bs0), sort(Bs0, Bs),
    (   Bs \== [], nb_current(rd_reset_flag, F), F \== none
    ->  sum_list(Bs, Bits), Is = [i32_const(F), i32_const(F), i32_load(0), i32_const(Bits), i32_or, i32_store(0)]
    ;   Is = [] ).

% swap: the cursors at A and B change places (each slot's site follows, and
% each cursor's indicator mask). Locals 3 and 5 hold the two slots + 1.
swap_instrs(Copies, Is) :-
    (   memberchk(swap, Copies)
    ->  % (declared clocks: the flag word tells the event kernel to move the
        % clocks too, event_run_body0)
        ( nb_current(rd_swap_flag, F), F \== none -> SF = [i32_const(F), i32_const(1), i32_store(0)] ; SF = [] ),
        cur_addr(37, CA), cur_addr(38, CB), nb_getval(rd_pos_off, PO), PO4 is PO - 4,
        (   nb_current(rd_indicators, true)
        ->  kappa_addr(37, KA), kappa_addr(38, KB),
            append([KA, [i32_load(0), local_set(3)], KA, KB, [i32_load(0), i32_store(0)], KB, [local_get(3), i32_store(0)]], KS)
        ;   KS = [] ),
        append([ CA, [i32_load(0), local_set(3)], CB, [i32_load(0), local_set(5)],
                 CA, [local_get(5), i32_store(0)], CB, [local_get(3), i32_store(0)],
                 [ local_get(3), if([local_get(3), i32_const(4), i32_mul, global_get(38), i32_store(PO4)]),
                   local_get(5), if([local_get(5), i32_const(4), i32_mul, global_get(37), i32_store(PO4)]) ],
                 KS, SF ], Is)
    ;   Is = [] ).

% the bytes of an outcome in enumerate's output: its rate, C's words and
% D's words
enum_entry(ES) :- nb_getval(rd_words, K), ES is 8 + 16 * K.

% mask tests on A (local 0) or B (local 1): one per word the mask reaches
test_instrs(_, 0, _, []) :- !.
test_instrs(L, M, V, Is) :-
    nb_getval(rd_words, K),
    (   K =:= 1 -> Is = [local_get(L), i64_const(M), i64_and, i64_const(V), i64_ne, br_if(0)]
    ;   src_local(Src, L), K1 is K - 1,
        findall(I, ( between(0, K1, Wd), Mw is (M >> (64 * Wd)) /\ 0xFFFFFFFFFFFFFFFF, Mw =\= 0,
                     Vw is (V >> (64 * Wd)) /\ 0xFFFFFFFFFFFFFFFF, src_word(Src, Wd, SW),
                     append(SW, [i64_const(Mw), i64_and, i64_const(Vw), i64_ne, br_if(0)], I) ), Iss),
        append(Iss, Is) ).

src_local(a, 0).
src_local(b, 1).

%% ---------------------------------------------------------------------------
%% Wide cells. A state of more than 64 bits (rd_type ct_words/2) takes K
%% words. The grid holds them in planes: word 0 of every cell as before,
%% then word 1 of every cell (a plane of cells * 8 bytes, global GPL), and
%% so on. The kernels pass word 0 of A and B to attempt in locals as ever;
%% the others it reads from memory, at the address of A's word 1 (global
%% GXA) or B's (GXB), word w + 1 a stride (GST) after word w. Each kernel
%% sets GXA and GXB before it calls attempt (fire_calls) and stores the
%% outcome's words past the first, from scratch, when it fires; a call from
%% JavaScript points them at two cells of scratch with a stride of 8
%% (set_cells). The layout keeps every field within a word (rd_type,
%% relayout), so a key, a test or a copy reads one word; a key component
%% that merging made straddle two words is put together from both. Word 0
%% holds everything the per-cell tables read (ports, legality pieces with
%% them, clock, direction and site classes).

% wide_cells_at(+LA, +LB, -Is): GXA and GXB at the cells of the sites in
% locals LA and LB (nothing for a state of one word)
wide_cells_at(LA, LB, Is) :-
    (   nb_getval(rd_wide_globals, wg(GA, GB, _, GP))
    ->  nb_getval(rd_grid_off, GridOff),
        Is = [ local_get(LA), i32_const(3), i32_shl, global_get(GP), i32_add, i32_const(GridOff), i32_add, global_set(GA),
               local_get(LB), i32_const(3), i32_shl, global_get(GP), i32_add, i32_const(GridOff), i32_add, global_set(GB) ]
    ;   Is = [] ).

% the grid address (less GridOff) of word Wd >= 1 of the site in local L
plane_addr(L, Wd, Is) :-
    nb_getval(rd_wide_globals, wg(_, _, _, GP)),
    ( Wd =:= 1 -> P = [global_get(GP)] ; P = [global_get(GP), i32_const(Wd), i32_mul] ),
    append([[local_get(L), i32_const(3), i32_shl], P, [i32_add]], Is).

% wide_store(+L, +Out, -Is): the fired outcome's words past the first of C
% (Out c) or D (d), from scratch, to the site in local L
wide_store(L, Out, Is) :-
    nb_getval(rd_words, K),
    (   K =:= 1 -> Is = []
    ;   nb_getval(rd_wide, wide(XC, XD, _)), nb_getval(rd_grid_off, GridOff), K1 is K - 1,
        ( Out == c -> X = XC ; X = XD ),
        findall(I, ( between(1, K1, Wd), plane_addr(L, Wd, PA), XO is X + 8 * (Wd - 1),
                     append(PA, [i32_const(0), i64_load(XO), i64_store(GridOff)], I) ), Iss),
        append(Iss, Is) ).

% wide_differs(+L, +Out, +Op, -Is): 1 if some word past the first of the
% site in local L differs (Op i64_ne) from C's or D's in scratch, or all
% are equal (Op i64_eq, and the results anded); 0 (or 1) for one word
wide_differs(L, Out, Op, Is) :-
    nb_getval(rd_words, K),
    ( Op == i64_ne -> Comb = i32_or, None = 0 ; Comb = i32_and, None = 1 ),
    (   K =:= 1 -> Is = [i32_const(None)]
    ;   nb_getval(rd_wide, wide(XC, XD, _)), nb_getval(rd_grid_off, GridOff), K1 is K - 1,
        ( Out == c -> X = XC ; X = XD ),
        findall(I, ( between(1, K1, Wd), plane_addr(L, Wd, PA), XO is X + 8 * (Wd - 1),
                     ( Wd =:= 1 -> C = [] ; C = [Comb] ),
                     append([PA, [i64_load(GridOff), i32_const(0), i64_load(XO), Op], C], I) ), Iss),
        append(Iss, Is) ).

% The event kernels' flags (run locals 34, 35, 36: i's words past the first
% change, j's do, C's are j's old ones), the stores of those words, and
% j's flag ored into its change (the stack holds word 0's)
wide_flags(Flags, Store, WJ) :-
    (   nb_getval(rd_words, 1) -> Flags = [], Store = [], WJ = []
    ;   wide_differs(2, c, i64_ne, F1), wide_differs(4, d, i64_ne, F2), wide_differs(4, c, i64_eq, F3),
        append([F1, [local_set(34)], F2, [local_set(35)], F3, [local_set(36)]], Flags),
        wide_store(2, c, S1), wide_store(4, d, S2), append(S1, S2, Store),
        WJ = [local_get(35), i32_or] ).
wide_or(L, Is) :- ( nb_getval(rd_words, 1) -> Is = [] ; Is = [local_get(L), i32_or] ).
wide_and(L, Is) :- ( nb_getval(rd_words, 1) -> Is = [] ; Is = [local_get(L), i32_and] ).
wide_reset(L, Is) :- ( nb_getval(rd_words, 1) -> Is = [] ; Is = [i32_const(0), local_set(L)] ).
% the run functions' locals: three more for wide cells
run_locals(Ls) :-
    Ls0 = [i32,i32,i32,i32,i32,i64,i64,i32,i64,i32,i32,i32,i32,i32,f64,f64,f64,f64,f64,f64,f64,f64,f64,f64,f64,f64,f64,f64,f64,f64,i32,i32,i32],
    ( nb_getval(rd_words, 1) -> Ls = Ls0 ; append(Ls0, [i32, i32, i32], Ls) ).

% a field a per-cell table reads lies in word 0 (rdc.pl word0_fields puts
% it there)
word0(O, W) :- ( O + W =< 64 -> true ; rd_error(per_cell_table_reads_past_word_0, bits(O, W)) ).

% word Wd of A (Src a) or B (b) on the stack, an i64
src_word(Src, 0, [local_get(L)]) :- !, src_local(Src, L).
src_word(Src, Wd, Is) :- word_addr(Src, Wd, A), append(A, [i64_load(0)], Is).

% the address of word Wd >= 1 of A or B
word_addr(Src, Wd, Is) :-
    nb_getval(rd_wide_globals, wg(GA, GB, GS, _)),
    ( Src == a -> G = GA ; G = GB ),
    (   Wd =:= 1 -> Is = [global_get(G)]
    ;   Wd =:= 2 -> Is = [global_get(G), global_get(GS), i32_add]
    ;   W1 is Wd - 1, Is = [global_get(G), global_get(GS), i32_const(W1), i32_mul, i32_add] ).

% field_i64(+Src, +Off, +W, -Is): bits Off .. Off + W - 1 of A or B, an i64
field_i64(Src, Off, W, Is) :-
    Wd is Off // 64, S is Off mod 64, Mask is (1 << W) - 1,
    (   S + W =< 64
    ->  src_word(Src, Wd, SW),
        ( S =:= 0 -> Sh = [] ; Sh = [i64_const(S), i64_shr_u] ),
        append([SW, Sh, [i64_const(Mask), i64_and]], Is)
    ;   % (straddling two words: a key component merging made)
        src_word(Src, Wd, SW0), Wd1 is Wd + 1, src_word(Src, Wd1, SW1),
        Lo is 64 - S, MaskHi is (1 << (W - Lo)) - 1,
        append([SW0, [i64_const(S), i64_shr_u], SW1, [i64_const(MaskHi), i64_and, i64_const(Lo), i64_shl, i64_or]], Is) ).

% field_i32(+Src, +Off, +W, -Is): the same as an i32 (W =< 32); in a word
% past the first, within an aligned byte, half or whole i32 of it, by one
% narrow load
field_i32(Src, Off, W, Is) :-
    Wd is Off // 64, S is Off mod 64,
    (   Wd > 0, S + W =< 64, member(Z-Op, [8-i32_load8_u, 16-i32_load16_u, 32-i32_load]),
        Start is S // Z * Z, S + W =< Start + Z
    ->  word_addr(Src, Wd, A), B is Start // 8, Load =.. [Op, B],
        Sh is S - Start,
        ( Sh =:= 0 -> Shr = [] ; Shr = [i32_const(Sh), i32_shr_u] ),
        ( Sh + W =:= Z -> Msk = [] ; Mask is (1 << W) - 1, Msk = [i32_const(Mask), i32_and] ),
        append([A, [Load], Shr, Msk], Is)
    ;   field_i64(Src, Off, W, F), append(F, [i32_wrap_i64], Is) ).

% copy_segment(+SO, +W, +DO, -S, -SW, -D): the pieces of a copy of W bits
% from SO to DO cut where its source or its destination crosses a word
% boundary (a copy of a whole state, or of a field wider than a word; such
% a copy is never relative, so its pieces add up to it); a copy within a
% word is its own piece
copy_segment(SO, W, DO, S, SW, D) :-
    (   SO mod 64 + W =< 64, DO mod 64 + W =< 64 -> S = SO, SW = W, D = DO
    ;   L is min(64 - SO mod 64, 64 - DO mod 64),
        (   S = SO, SW = L, D = DO
        ;   SO1 is SO + L, DO1 is DO + L, W1 is W - L, copy_segment(SO1, W1, DO1, S, SW, D) ) ).

signed64(U, S) :- U0 is U /\ 0xFFFFFFFFFFFFFFFF, ( U0 >= 1 << 63 -> S is U0 - (1 << 64) ; S = U0 ).

%% ---------------------------------------------------------------------------
%% Profiling: count executed instructions of the original code exactly.
%% Before every control instruction (and at the end of each body) add the
%% number of instructions executed since the last checkpoint to global 5.
%% The counting instructions themselves are not counted. call(0) (the RNG,
%% straight-line) is charged its body length.

instrument(Is, Out) :- instr_seq(Is, 0, [], Out).

% Pending: straight-line instructions (reversed) since the last checkpoint.
instr_seq([], N, Pend, Out) :-
    reverse(Pend, P), ( N > 0 -> cost_add(N, A), append(P, A, Out) ; Out = P ).
instr_seq([I|Is], N, Pend, Out) :-
    (   structured(I, I1)
    ->  flush(N, Pend, [I1], Is, Out)
    ;   control(I)
    ->  flush(N, Pend, [I], Is, Out)
    ;   I == call(0)
    ->  next_instrs(NB), length(NB, L), N1 is N+1+L, instr_seq(Is, N1, [I|Pend], Out)
    ;   N1 is N+1, instr_seq(Is, N1, [I|Pend], Out) ).

flush(N, Pend, [I], Is, Out) :-
    N1 is N+1, reverse(Pend, P), cost_add(N1, A),
    instr_seq(Is, 0, [], R),
    append([P, A, [I], R], Out).

structured(block(B), block(B1)) :- instrument(B, B1).
structured(loop(B), loop(B1)) :- instrument(B, B1).
structured(if(T), if(T1)) :- instrument(T, T1).
structured(if(T,E), if(T1,E1)) :- instrument(T, T1), instrument(E, E1).

control(br(_)). control(br_if(_)). control(br_table(_,_)). control(return).
control(call(N)) :- N \== 0.          % (call(0), the RNG, is not; nor a site function before it is numbered)

cost_add(N, [global_get(5), i32_const(N), i32_add, global_set(5)]).
%% ---------------------------------------------------------------------------
%% splitmix64 and the simulation loop

next_instrs([ global_get(0), i64_const(0x9E3779B97F4A7C15), i64_add, global_set(0),
              global_get(0), local_tee(0), local_get(0), i64_const(30), i64_shr_u, i64_xor,
              i64_const(0xBF58476D1CE4E5B9), i64_mul, local_tee(0),
              local_get(0), i64_const(27), i64_shr_u, i64_xor,
              i64_const(0x94D049BB133111EB), i64_mul, local_tee(0),
              local_get(0), i64_const(31), i64_shr_u, i64_xor ]).

% run locals: 0 n, 1 i, 2 site, 3 dir, 4 j, 5 cells, 6 a, 7 b, 8 ev, 9 r, 10 x, 11 y,
% 12 dbase, 13 scratch
run_body(GridOff, Bound, Profile, ProfOff, DirMode, Body, StepPlain) :-
    run_body0(GridOff, Bound, Profile, ProfOff, DirMode, Body0, StepPlain0),
    fire_calls(Body0, Body), fire_calls(StepPlain0, StepPlain).
run_body0(GridOff, Bound, Profile, ProfOff, DirMode, Body, StepPlain) :-
    dirs_base(DB),
    wide_store(2, c, WSA), wide_store(4, d, WSB),
    append([WSA, WSB, [local_get(8), i32_const(1), i32_add, local_set(8)]], WideEv),
    Scale is Bound * 2.0 ** -53,
    Exit = [ local_get(1), local_get(0), i32_ge_u, br_if(1) ],
    % Division-free bond selection. Draw 1: x = (lo32 * W) >> 32, y = (hi32 * H) >> 32.
    % Draw 2: direction = (lo32 * deg) >> 32 and u = M * (r >> 11) * 2^-53. The
    % direction's bits overlap only u's 21 least significant bits, so any
    % outcome probability moves by less than 2^-32 relative. Multiply-shift
    % bias is below W/2^32 per value. Periodic wrap by compare-and-subtract.
    neighbour_code(Neighbour),
    Fire = [ local_get(6), local_get(7),
             local_get(9), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(Scale), f64_mul,
             call(1),
             if([ local_get(2), i32_const(3), i32_shl, i32_const(0), i64_load(0), i64_store(GridOff),
                  local_get(4), i32_const(3), i32_shl, i32_const(0), i64_load(8), i64_store(GridOff) | WideEv ]) ],
    XY = [   call(0), local_tee(9), i64_const(0xFFFFFFFF), i64_and,
             global_get(1), i64_extend_i32_u, i64_mul, i64_const(32), i64_shr_u, i32_wrap_i64,
             local_set(10),
             local_get(9), i64_const(32), i64_shr_u,
             global_get(2), i64_extend_i32_u, i64_mul, i64_const(32), i64_shr_u, i32_wrap_i64,
             local_set(11),
             local_get(11), global_get(1), i32_mul, local_get(10), i32_add, local_set(2) ],
    % Directional models: A is read first and picks its direction (dir_pick,
    % function 10) from the low half of draw 2; -1 means A never initiates.
    ( DirMode == directional ->
      append([ XY,
               [ local_get(2), i32_const(3), i32_shl, i64_load(GridOff), local_set(6),
                 call(0), local_set(9),
                 block([ local_get(6), local_get(9), i64_const(0xFFFFFFFF), i64_and, i32_wrap_i64,
                         call(10), local_tee(3), i32_const(-1), i32_eq, br_if(0) | Rest ]) ],
               [ local_get(1), i32_const(1), i32_add, local_set(1) ] ], StepPlain1),
      append([ Neighbour,
               [ local_get(4), i32_const(3), i32_shl, i64_load(GridOff), local_set(7) ],
               Fire ], Rest)
    ; StepPlain1 = StepPlain0 ),
    StepPlain0 = [
             call(0), local_tee(9), i64_const(0xFFFFFFFF), i64_and,
             global_get(1), i64_extend_i32_u, i64_mul, i64_const(32), i64_shr_u, i32_wrap_i64,
             local_set(10),
             local_get(9), i64_const(32), i64_shr_u,
             global_get(2), i64_extend_i32_u, i64_mul, i64_const(32), i64_shr_u, i32_wrap_i64,
             local_set(11),
             call(0), local_tee(9), i64_const(0xFFFFFFFF), i64_and,
             global_get(3), i64_extend_i32_u, i64_mul, i64_const(32), i64_shr_u, i32_wrap_i64,
             local_set(3),
             local_get(11), global_get(1), i32_mul, local_get(10), i32_add, local_set(2) | Nb ],
    % the neighbour j (local 4); a sheared world (hex) shifts x when y wraps
    (   nb_getval(rd_world_shear, none)
    ->  NbIs = [
             global_get(4), i32_const(6), i32_shl, local_get(3), i32_const(3), i32_shl, i32_add,
             local_set(12),
             % ny = y + dy + H lies in [H-1, 2H]: subtract H while >= H (twice); nx likewise
             local_get(11), local_get(12), i32_load(DB+4), i32_add, global_get(2), i32_add,
             local_tee(13), local_get(13), global_get(2), i32_ge_u, global_get(2), i32_mul, i32_sub,
             local_tee(13), local_get(13), global_get(2), i32_ge_u, global_get(2), i32_mul, i32_sub,
             global_get(1), i32_mul,
             local_get(10), local_get(12), i32_load(DB), i32_add, global_get(1), i32_add,
             local_tee(13), local_get(13), global_get(1), i32_ge_u, global_get(1), i32_mul, i32_sub,
             local_tee(13), local_get(13), global_get(1), i32_ge_u, global_get(1), i32_mul, i32_sub,
             i32_add, local_set(4) ]
    ;   NbIs = Neighbour ),
    dirb(3, DB3),
    append([[ local_get(6), local_get(7) ], DB3, [
             local_get(9), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(Scale), f64_mul,
             call(1),
             if([ local_get(2), i32_const(3), i32_shl, i32_const(0), i64_load(0), i64_store(GridOff),
                  local_get(4), i32_const(3), i32_shl, i32_const(0), i64_load(8), i64_store(GridOff) | WideEv ]) ]], PairFire),
    site_fire(GridOff, Scale, NbIs, PairFire, AttemptFire),
    append([NbIs, [
             local_get(2), i32_const(3), i32_shl, i64_load(GridOff), local_set(6),
             local_get(4), i32_const(3), i32_shl, i64_load(GridOff), local_set(7) ],
             AttemptFire,
             [ local_get(1), i32_const(1), i32_add, local_set(1) ]], Nb),
    % Time-dependent rates: global 9 (now) advances by global 15 = 1/(cells
    % deg M) before each attempt, so the thinning step evaluates r(t) at the
    % attempt's own time; run() starts from now (local 16) and ends exactly at
    % now + n * dt.
    % Harmonic mode: attempts form a Poisson process of rate G m(t), G = cells
    % * deg (global 18), m(t) = a + b sin(W t) + c cos(W t) >= every row's
    % total hazard (envelope/3). Each attempt's time comes from inverting
    % int G m = E, E ~ Exp(1) (harmonic_advance); u is scaled by m(t) (global
    % 19 = m(t) 2^-53).
    TEnd0 = [ local_get(16), local_get(0), f64_convert_i32_u, global_get(15), f64_mul, f64_add, global_set(9) ],
    (   nb_current(rd_harmonic, harmonic(_))
    ->  harmonic_set_instrs([global_get(9)], SetSC),
        TStart = SetSC,
        harmonic_advance(Advance),
        % every 4096 attempts, sin and cos are recomputed from the time: equal
        % (mean) steps would otherwise round the rotation the same way each time
        subst_scale(StepPlain1, Scale, StepPlain2),
        harmonic_update(Up),
        append([ [ local_get(1), i32_const(4095), i32_and, i32_eqz, if(SetSC) ], Advance, Up, StepPlain2 ], StepPlain),
        TEnd = []
    ;   nb_current(rd_pl, pl(_, _))
    ->  pl_advance(Advance), TStart = [], TEnd = [],
        append(Advance, StepPlain2, StepPlain),
        subst_scale(StepPlain1, Scale, StepPlain2)
    ;   nb_current(rd_basis_chans, BChans), BChans \== []
    ->  % basis mode: the earliest channel proposes, then draws its next time
        basis_pick(BChans, Pick), subst_scale(StepPlain1, Scale, StepPlain2),
        append([Pick, StepPlain2, [local_get(14), call(29)]], StepPlain), TStart = [], TEnd = []
    ;   nb_getval(rd_epochs, Ep), Ep \== mean
    ->  % Exp(1) gaps of mean dt; the kernel keeps the time for constant
        % rates too
        epoch_gap(inline(l(9, 13, 17, 18)), Gap),
        append([ [global_get(9)], Gap, [global_get(15), f64_mul, f64_add, global_set(9)], StepPlain1 ], StepPlain),
        TStart = [], TEnd = []
    ;   nb_current(rd_texprs, TEs), TEs \== []
    ->  StepPlain = [ global_get(9), global_get(15), f64_add, global_set(9) | StepPlain1 ],
        TStart = [ global_get(9), local_set(16) ], TEnd = TEnd0
    ;   StepPlain = StepPlain1, TStart = [], TEnd = [] ),
    (   Profile == true
    ->  % reset, count the step, then record the attempt's total in the histogram
        instrument(StepPlain, StepI),
        prof_bins(NB), Max is NB - 1, SumOff is ProfOff + 4*NB, MaxOff is SumOff + 8,
        Record = [ global_get(5), i32_const(Max), global_get(5), i32_const(Max), i32_lt_u, select,
                   i32_const(2), i32_shl, local_tee(13), local_get(13), i32_load(ProfOff),
                   i32_const(1), i32_add, i32_store(ProfOff),
                   i32_const(0), i32_const(0), i64_load(SumOff), global_get(5), i64_extend_i32_u,
                   i64_add, i64_store(SumOff),
                   global_get(5), i32_const(0), i32_load(MaxOff), i32_gt_u,
                   if([ i32_const(0), global_get(5), i32_store(MaxOff) ]) ],
        append([ [i32_const(0), global_set(5)], Exit, StepI, Record, [br(0)] ], Step)
    ;   append([ Exit, StepPlain, [br(0)] ], Step) ),
    append([ TStart, [ global_get(1), global_get(2), i32_mul, local_set(5),
                       block([ loop(Step) ]) ], TEnd, [ local_get(8) ] ], Body).

subst_scale([], _, []).
subst_scale([f64_const(X)|T], S, [global_get(19)|T1]) :- X == S, !, subst_scale(T, S, T1).
subst_scale([block(B)|T], S, [block(B1)|T1]) :- !, subst_scale(B, S, B1), subst_scale(T, S, T1).
subst_scale([H|T], S, [H|T1]) :- subst_scale(T, S, T1).

% The next attempt time, by inversion of the integrated rate (as Chen and
% Schmeiser 1992 do for trigonometric rates). With m, m' at the current time,
% p = m'/m, q = m''/m = -W^2 (m - a)/m and m''' = -W^2 m', the time step that
% consumes e units of integrated rate is, by series reversion,
%   D = d (1 + d (-p/2 + d (p^2/2 - q/6 + d p (-5p^2/8 + 5q/12 + W^2/24)))),
% d = e / (G m), with relative error O(((|p| + W) d)^4). Substeps keep
% |p| d <= 1e-3 and W d <= 0.01 (integrated rates add, so E is consumed
% exactly in pieces). When (|p| + W) d > 1e-4, one Newton step on the closed-form integral
%   int_0^D m = a D + b (c0 (1 - cos x) + s0 sin x)/W + c (c0 sin x - s0 (1 - cos x))/W,
% x = W D, squares the error to below rounding. sin x and 1 - cos x come from
% their series to x^9 and x^8 (no cancellation), and rotate (s, c).
% Run locals 17.. (f64): 17 E, 18 m, 19 m', 20 p, 21 q, 22 d, 23 D, 24 x,
% 25 x^2, 26 e, 27 sin x, 28 1 - cos x, 29 tmp.
harmonic_advance(Is) :-
    nb_getval(rd_harmonic, harmonic(W)), nb_getval(rd_envelope, env(A, B, C)),
    WB is W*B, WC is W*C, NW2 is -W*W, W2_24 is W*W/24, IW is 1/W,
    Amp is abs(B) + abs(C),
    ( Amp > 0 -> K2 is 1e-3 / (W * Amp) ; K2 = 1.0e300 ),
    K3 is 0.01 / W,
    SinCos = [ f64_const(W), local_get(23), f64_mul, local_tee(24), local_get(24), f64_mul, local_set(25),
               local_get(24), f64_const(1.0),
                 local_get(25), f64_const(0.16666666666666666), f64_mul,
                 f64_const(1.0), local_get(25), f64_const(0.05), f64_mul,
                 f64_const(1.0), local_get(25), f64_const(0.023809523809523808), f64_mul, f64_sub,
                 f64_mul, f64_sub, f64_mul, f64_sub, f64_mul, local_set(27),
               local_get(25), f64_const(0.5), f64_mul,
                 f64_const(1.0), local_get(25), f64_const(0.08333333333333333), f64_mul,
                 f64_const(1.0), local_get(25), f64_const(0.03333333333333333), f64_mul, f64_sub,
                 f64_mul, f64_sub, f64_mul, local_set(28) ],
    % Newton: D -= (int_0^D m - e/G) / m(t + D); then sin x, 1 - cos x again.
    % NewtonCore pushes the residual, then m(t + D).
    NewtonCore = [ local_get(23), f64_const(A), f64_mul,
                   f64_const(B), global_get(17), local_get(28), f64_mul, global_get(16), local_get(27), f64_mul, f64_add, f64_mul,
                   f64_const(C), global_get(17), local_get(27), f64_mul, global_get(16), local_get(28), f64_mul, f64_sub, f64_mul,
                   f64_add, f64_const(IW), f64_mul, f64_add,
                   local_get(26), global_get(18), f64_div, f64_sub,
                   f64_const(A),
                   f64_const(B), global_get(16), f64_const(1.0), local_get(28), f64_sub, f64_mul, global_get(17), local_get(27), f64_mul, f64_add, f64_mul, f64_add,
                   f64_const(C), global_get(17), f64_const(1.0), local_get(28), f64_sub, f64_mul, global_get(16), local_get(27), f64_mul, f64_sub, f64_mul, f64_add ],
    Series = [ local_get(22), f64_const(1.0), local_get(22),
                 local_get(20), f64_const(-0.5), f64_mul,
                 local_get(22),
                   local_get(20), local_get(20), f64_mul, f64_const(0.5), f64_mul,
                   local_get(21), f64_const(0.16666666666666666), f64_mul, f64_sub,
                   local_get(22),
                     local_get(20),
                     local_get(20), local_get(20), f64_mul, f64_const(-0.625), f64_mul,
                     local_get(21), f64_const(0.4166666666666667), f64_mul, f64_add,
                     f64_const(W2_24), f64_add, f64_mul,
                   f64_mul, f64_add,
                 f64_mul, f64_add,
               f64_mul, f64_add, f64_mul, local_set(23) ],
    Rotate = [ local_get(23), global_get(9), f64_add, global_set(9),
               % rotate (s, c) by x: s' = s cos x + c sin x, c' = c cos x - s sin x
               global_get(16), global_get(16), local_get(28), f64_mul, f64_sub, global_get(17), local_get(27), f64_mul, f64_add, local_set(29),
               global_get(17), global_get(17), local_get(28), f64_mul, f64_sub, global_get(16), local_get(27), f64_mul, f64_sub, global_set(17),
               local_get(29), global_set(16) ],
    % Fast path, taken when (|p| + W) d < 1e-4 with d = E / (G m) (all but a
    % few attempts on large grids): no substeps or Newton step, one division,
    % and sin x, 1 - cos x to x^3 and x^4 (truncation below 1e-18 relative).
    Fast = [ f64_const(1.0), local_get(18), f64_div, local_tee(30),
             local_get(19), f64_mul, local_set(20),
             local_get(18), f64_const(A), f64_sub, f64_const(NW2), f64_mul, local_get(30), f64_mul, local_set(21),
             local_get(17), global_get(20), f64_mul, local_get(30), f64_mul, local_set(22),
             local_get(20), f64_abs, f64_const(W), f64_add, local_get(22), f64_mul, f64_const(1.0e-4), f64_lt ],
    append([ Series,
             [ f64_const(W), local_get(23), f64_mul, local_tee(24), local_get(24), f64_mul, local_set(25),
               local_get(24), f64_const(1.0), local_get(25), f64_const(0.16666666666666666), f64_mul, f64_sub, f64_mul, local_set(27),
               local_get(25), f64_const(0.5), f64_mul, f64_const(1.0), local_get(25), f64_const(0.08333333333333333), f64_mul, f64_sub, f64_mul, local_set(28) ],
             Rotate ], FastBody),
    epoch_gap(call, Gap1),
    append([ Gap1, [ local_set(17),
               f64_const(A), f64_const(B), global_get(16), f64_mul, f64_add,
               f64_const(C), global_get(17), f64_mul, f64_add, local_set(18),
               f64_const(WB), global_get(17), f64_mul, f64_const(WC), global_get(16), f64_mul, f64_sub, local_set(19) ],
             Fast, [ if(FastBody, [loop(Body)]) ] ],
           Pre),
    % Constant envelope: the attempt clock is homogeneous; D = E / (G a)
    % needs no inversion and does not depend on (s, c), so successive
    % attempts' arithmetic overlaps.
    IA is 1 / A,
    append([ Gap1, [ global_get(20), f64_mul, f64_const(IA), f64_mul, local_set(23),
               f64_const(W), local_get(23), f64_mul, local_tee(24), local_get(24), f64_mul, local_set(25),
               local_get(25), f64_const(0.0001), f64_lt,
               if([ local_get(24), f64_const(1.0), local_get(25), f64_const(0.16666666666666666), f64_mul, f64_sub, f64_mul, local_set(27),
                    local_get(25), f64_const(0.5), f64_mul, f64_const(1.0), local_get(25), f64_const(0.08333333333333333), f64_mul, f64_sub, f64_mul, local_set(28) ],
                  [ local_get(24), call(21), local_set(27), f64_const(1.0), local_get(24), call(22), f64_sub, local_set(28) ]) ],
             Rotate ], ConstPre),
    ( B =:= 0, C =:= 0 -> Pre1 = ConstPre ; Pre1 = Pre ),
    append([ Pre1,
             [ f64_const(A), f64_const(B), global_get(16), f64_mul, f64_add,
               f64_const(C), global_get(17), f64_mul, f64_add,
               f64_const(1.1102230246251565e-16), f64_mul, global_set(19) ] ], Is),
    append([ [ f64_const(A), f64_const(B), global_get(16), f64_mul, f64_add,
               f64_const(C), global_get(17), f64_mul, f64_add, local_set(18),
               f64_const(WB), global_get(17), f64_mul, f64_const(WC), global_get(16), f64_mul, f64_sub, local_set(19),
               % e = min(E, G m min(K2 m, K3)); d = e / (G m)
               local_get(17), global_get(18), local_get(18), f64_mul, local_tee(29),
               local_get(18), f64_const(K2), f64_mul, f64_const(K3), f64_min, f64_mul, f64_min, local_tee(26),
               local_get(29), f64_div, local_set(22),
               local_get(19), local_get(18), f64_div, local_set(20),
               local_get(18), f64_const(A), f64_sub, f64_const(NW2), f64_mul, local_get(18), f64_div, local_set(21) ],
             Series,

             SinCos,
             [ local_get(20), f64_abs, f64_const(W), f64_add, local_get(22), f64_mul, f64_const(1.0e-4), f64_gt,
               if(NewtonIf) ],
             Rotate,
             [
               local_get(17), local_get(26), f64_sub, local_tee(17), f64_const(0.0), f64_gt, br_if(0) ] ], Body),
    append([ [local_get(23)], NewtonCore, [f64_div, f64_sub, local_set(23)], SinCos ], NewtonIf).

% Piecewise-linear mode. The attempt rate per bond m(t) is linear within
% each segment, m = alpha + beta tau (tau = time since the segment's start),
% so its integral from the segment's start is Lambda(tau) = alpha tau +
% beta tau^2 / 2. Attempts are the points where G Lambda, continued across
% segments, passes successive sums of Exp(1) variates: Lambda += E / G,
% then Lambda is carried into the next segment while it exceeds the
% segment's integral, and tau solves the quadratic,
%   tau = 2 Lambda / (alpha + sqrt(alpha^2 + 2 beta Lambda)),
% the form without cancellation.
% Attempt times do not depend on the lattice, so the clock runs one attempt
% ahead: globals 28..31 hold the next attempt's segment, tau, u scale and
% time. An attempt first makes them current (16, 21, 19, 9), then draws the
% following attempt's time (pl_next), which the processor can overlap with
% the current attempt's selection, whose branches would otherwise wait for
% the log and square root.
% Segment table (32 bytes per segment, at rd_seg_off): start within the
% period measured from the first knot, alpha, beta, the integral.
pl_advance(Is) :-
    pl_next(l(9, 13, 17, 18), Next),
    append([ global_get(29), global_set(16), global_get(28), global_set(21),
             global_get(30), global_set(19), global_get(31), global_set(9) ], Next, Is).

% pl_next(l(I64, I32, F1, F2), Is): scratch locals of the enclosing function
pl_next(l(I64, I32, F1, F2), Is) :-
    nb_getval(rd_pl, pl(P, [X0|_])), length_knots(NK), nb_getval(rd_seg_off, SO),
    NK16 is 16*NK, SO8 is SO+8, SO16 is SO+16, SO24 is SO+24,
    epoch_gap(inline(l(I64, I32, F1, F2)), ExpDraw),
    append([ [global_get(22)], ExpDraw, [global_get(20), f64_mul, f64_add, global_set(22)] ], Draw),
    append(Draw, Rest, Is),
    Rest = [
           block([ loop([ global_get(22), global_get(26), f64_lt, br_if(1),
                          global_get(22), global_get(26), f64_sub, global_set(22),
                          global_get(28), i32_const(16), i32_add, global_set(28),
                          global_get(28), i32_const(NK16), i32_eq,
                          if([ i32_const(0), global_set(28), global_get(23), f64_const(1.0), f64_add, global_set(23) ]),
                          global_get(28), i32_const(1), i32_shl, local_tee(I32), f64_load(SO8), global_set(24),
                          local_get(I32), f64_load(SO16), global_set(25),
                          local_get(I32), f64_load(SO24), global_set(26),
                          global_get(23), f64_const(P), f64_mul, f64_const(X0), f64_add,
                          local_get(I32), f64_load(SO), f64_add, global_set(27),
                          br(0) ]) ]),
           global_get(22), global_get(22), f64_add,
           global_get(24), global_get(24), global_get(24), f64_mul,
           global_get(25), global_get(22), f64_mul, f64_const(2.0), f64_mul, f64_add,
           f64_const(0.0), f64_max, f64_sqrt, f64_add, f64_div, global_set(29),
           global_get(27), global_get(29), f64_add, global_set(31),
           global_get(24), global_get(25), global_get(29), f64_mul, f64_add,
           f64_const(1.1102230246251565e-16), f64_mul, global_set(30) ].

% E ~ Exp(1) by the ziggurat (zig_fast), on the given scratch locals
exp_draw_inline(l(I64, I32, F1, _), Is) :- zig_fast(I64, I32, F1, Is).

% The gap between board-level attempts, in units of integrated attempt rate.
% Mean steps (the default) use its mean, 1: the run is then the exact process
% conditioned on the number of attempts made by each time, which changes
% averages by O(1/cells) and the law of any m cells by at most about m/cells,
% but removes the Poisson spread of the attempt count from board-wide totals.
% --exact-epochs draws Exp(1), for studies of those fluctuations.
epoch_gap(_, Is) :- nb_getval(rd_epochs, E), E \== exact, !, epoch_gap_mode(E, Is).
epoch_gap(inline(Ls), Is) :- !, exp_draw_inline(Ls, Is).
epoch_gap(call, [call(27)]).

epoch_gap_mode(mean, [f64_const(1.0)]).
epoch_gap_mode(batch(_), [ global_get(33), i32_eqz, if([call(28)]),
                           global_get(33), i32_const(1), i32_sub, global_set(33), global_get(32) ]).

% Batches (between the two): every B attempts, function 28 draws the batch's
% length G ~ Gamma(B, 1) in integrated attempt rate and spaces its B attempts
% evenly, G/B apart (global 32; global 33 counts the attempts left). The
% B-th, 2B-th, ... attempts then fall exactly at Poisson epochs, so board
% totals keep the attempt count's variance on every scale above one batch;
% within a batch the attempt count is conditioned, as with mean steps.
% Gamma(B, 1) by squeezing a cubed normal (Marsaglia and Tsang 2000):
% d = B - 1/3, c = 1/sqrt(9d), v = (1 + cx)^3 with x normal (Box-Muller),
% accepted if ln U < x^2/2 + d - dv + d ln v. Two tries keep the worst case
% bounded; a try is rejected with probability 4.3e-4 at B = 64 (2e-5 at
% 1024), and after two rejections (2e-7) the last proposal dv is used.
% B = 64 by default: a refill costs about 150 instructions, two per attempt.
% locals 0 x, 1 v, 2 tries (i32)
epoch_batch_body(Is) :-
    nb_getval(rd_epochs, Ep),
    ( Ep = batch(B) -> true ; B = 2 ),
    D is B - 1/3, C is 1 / sqrt(9*D), TwoPi is 2*pi, IB is 1 / B,
    U = [ call(0), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(0.5), f64_add,
          f64_const(1.1102230246251565e-16), f64_mul ],
    append([ [ f64_const(-2.0) ], U, [ call(11), f64_mul, f64_sqrt, f64_const(TwoPi) ], U,
             [ f64_mul, call(22), f64_mul, local_tee(0),
               f64_const(C), f64_mul, f64_const(1.0), f64_add, local_tee(1), local_get(1), f64_mul,
               local_get(1), f64_mul, local_set(1),
               local_get(2), i32_const(1), i32_add, local_set(2),
               local_get(1), f64_const(0.0), f64_gt, if(Test),
               local_get(2), i32_const(2), i32_lt_u, br_if(0) ] ], Try),
    append([ U, [ call(11),
                  local_get(0), local_get(0), f64_mul, f64_const(0.5), f64_mul,
                  f64_const(D), f64_add, f64_const(D), local_get(1), f64_mul, f64_sub,
                  f64_const(D), local_get(1), call(11), f64_mul, f64_add,
                  f64_lt, br_if(2) ] ], Test),
    Is = [ block([loop(Try)]),
           f64_const(D), local_get(1), f64_const(0.0), f64_max, f64_mul, f64_const(IB), f64_mul, global_set(32),
           i32_const(B), global_set(33) ].
reloc_local(Map, I, I1) :-
    (   I =.. [Op, N], memberchk(Op, [local_get, local_set, local_tee]), memberchk(N-M, Map)
    ->  I1 =.. [Op, M]
    ;   I1 = I ).

length_knots(NK) :- nb_getval(rd_pl, pl(_, Xs)), length(Xs, NK).

% set the clock to time t (param 0): the period count, segment, tau, Lambda,
% then draw the next attempt's time (locals: 1 i32, 2 f64 = time since the
% period's first knot, 3 i64, 4 and 5 f64)
pl_set_body(Body) :-
    (   nb_current(rd_pl, pl(P, Xs))
    ->  Xs = [X0|Rest], nb_getval(rd_seg_off, SO), SO8 is SO+8, SO16 is SO+16, SO24 is SO+24,
        IP is 1/P,
        findall(I, ( member(X, Rest), O is X - X0,
                     member(I, [local_get(2), f64_const(O), f64_ge, i32_add]) ), Cmp),
        append([ [ local_get(0), global_set(9),
                   local_get(0), f64_const(X0), f64_sub, local_tee(2), f64_const(IP), f64_mul, f64_floor, global_set(23),
                   local_get(2), global_get(23), f64_const(P), f64_mul, f64_sub, local_set(2),
                   i32_const(0) ], Cmp,
                 [ i32_const(4), i32_shl, local_tee(1), global_set(21), local_get(1), global_set(28),
                   global_get(21), i32_const(1), i32_shl, local_tee(1), f64_load(SO8), global_set(24),
                   local_get(1), f64_load(SO16), global_set(25),
                   local_get(1), f64_load(SO24), global_set(26),
                   local_get(2), local_get(1), f64_load(SO), f64_sub, global_set(16),
                   global_get(23), f64_const(P), f64_mul, f64_const(X0), f64_add, local_get(1), f64_load(SO), f64_add, global_set(27),
                   % Lambda = tau (alpha + beta tau / 2)
                   global_get(16), global_get(24), global_get(25), global_get(16), f64_mul, f64_const(0.5), f64_mul, f64_add, f64_mul,
                   global_set(22),
                   global_get(24), global_get(25), global_get(16), f64_mul, f64_add,
                   f64_const(1.1102230246251565e-16), f64_mul, global_set(19) ], Next ], Body),
        % and the next attempt (consumes one random number)
        pl_next(l(3, 1, 4, 5), Next)
    ;   Body = [] ).

% The envelope in piecewise-linear mode: at each knot, the largest total
% hazard any proposal can have there (per group, the sum over its units of
% the largest row total at that knot), raised to at least 1% of the peak so
% the attempt rate never vanishes. Every proposal's total is linear between
% knots, as is the envelope, so dominating at the knots means dominating at
% all times. Ms are the knot values; Mean is the envelope's mean over the period.
pl_envelope(Groups, Ms, Mean) :-
    nb_getval(rd_pl, pl(P, Xs)), length(Xs, NK), length(Z, NK), maplist(=(0.0), Z),
    findall(Tot, ( member(G, Groups), foldl(unit_knot_max, G, Z, Tot) ), Tots),
    foldl([T, A0, A1]>>maplist([X,Y,W]>>(W is max(X,Y)), A0, T, A1), Tots, Z, Ms0),
    max_list(Ms0, Peak0), ( Peak0 > 0 -> Peak = Peak0 ; Peak = 1.0 ),
    maplist({Peak}/[M0, M]>>(M is max(M0, 0.01 * Peak) * (1 + 1e-12)), Ms0, Ms),
    Xs = [X0|_], append(Xs, [X0 + P], XsW), Ms = [MF|_], append(Ms, [MF], MsW),
    seg_integrals(XsW, MsW, Ints), sum_list(Ints, I), Mean is I / P.

unit_knot_max(u(_,_,_,Rows,_,_), A0, A1) :-
    length(A0, NK), length(Z, NK), maplist(=(0.0), Z),
    foldl([_-Os, M0, M1]>>( row_knot_vals(Os, Vs), maplist([X,Y,W]>>(W is max(X,Y)), M0, Vs, M1) ), Rows, Z, Mx),
    maplist([X,Y,W]>>(W is X+Y), A0, Mx, A1).

row_knot_vals(Os, Vs) :-
    nb_getval(rd_pl, pl(_, Xs)), length(Xs, NK), length(Z, NK), maplist(=(0.0), Z),
    foldl([o(R,_,_,_), S0, S1]>>( rate_knots(R, V1), maplist([A,B,C]>>(C is A+B), S0, V1, S1) ), Os, Z, Vs).

seg_integrals([_], [_], []) :- !.
seg_integrals([X0, X1|Xs], [M0, M1|Ms], [I|Is]) :- I is (M0 + M1) / 2 * (X1 - X0), seg_integrals([X1|Xs], [M1|Ms], Is).

pl_seg_table(Bytes) :-
    nb_getval(rd_pl, pl(P, Xs)), nb_getval(rd_pl_env, Ms),
    Xs = [X0|_], append(Xs, [X0 + P], XsW), Ms = [M0|_], append(Ms, [M0], MsW),
    seg_rows(XsW, MsW, X0, Rows), append(Rows, Vals),
    maplist(f64_bytes, Vals, Bss), append(Bss, Bytes).
seg_rows([_], [_], _, []) :- !.
seg_rows([Xa, Xb|Xs], [Ma, Mb|Ms], X0, [[O, A, B, I]|Rs]) :-
    O is float(Xa - X0), A is float(Ma), Len is Xb - Xa, B is (Mb - Ma) / Len, I is (Ma + Mb) / 2 * Len,
    seg_rows([Xb|Xs], [Mb|Ms], X0, Rs).

% The attempt-rate envelope m(t) = a + b sin(W t) + c cos(W t) must dominate
% the total hazard of every proposal (a, b, d) at every t. The candidate
% totals are, per dispatch group, the sums over its units of one row vector
% each (Minkowski sums, deduplicated; a set over 512 vectors is replaced by
% its own envelope). (a, b, c) dominates a vector (A, B, C) iff
% a >= A + |(b, c) - (B, C)|, so the smallest mean a is a weighted one-centre
% problem in (b, c), convex, solved by nested ternary search; a is then
% evaluated exactly at the (b, c) found, so the result is a valid bound
% whatever the search's precision. A floor keeps m >= 1% of its peak, so
% the attempt rate never vanishes. The constant envelope (Bound0, 0, 0) is
% used if its mean is smaller.
envelope(Groups, Bound0, env(A, B, C)) :-
    findall(V, ( member(G, Groups), group_vectors(G, Vs), member(V, Vs) ), Vs0),
    sort([v(0.0,0.0,0.0)|Vs0], Vs1),
    one_centre(Vs1, A0, B0, C0),
    R is sqrt(B0*B0 + C0*C0),
    ( A0 - R < 0.01 * (A0 + R) -> A1 is R * 1.01 / 0.99 ; A1 = A0 ),
    (   Bound0 =< A1 -> A is float(Bound0), B = 0.0, C = 0.0
    ;   A is A1 * (1 + 1e-12), B = B0, C = C0 ).

group_vectors(Units, Vs) :-
    foldl([u(_,_,_,Rows,_,_), S0, S]>>(
              findall(v(X,Y,Z), ( member(_-Os, Rows), row_vec(Os, X, Y, Z) ), RV0),
              sort([v(0.0,0.0,0.0)|RV0], RV),
              findall(v(X,Y,Z), ( member(v(X1,Y1,Z1), S0), member(v(X2,Y2,Z2), RV),
                                  X is X1+X2, Y is Y1+Y2, Z is Z1+Z2 ), S1),
              sort(S1, S2), length(S2, N),
              ( N > 512 -> one_centre(S2, EA, EB, EC), S = [v(EA, EB, EC)] ; S = S2 ) ),
          Units, [v(0.0,0.0,0.0)], Vs).

% higher harmonics are bounded by their amplitudes and folded into the
% constant, so the single-frequency envelope dominates them too
row_vec(Os, X, Y, Z) :-
    outcomes_vec(Os, V), V = [A, Y, Z|_], upper_amplitude(V, U), X is A + U.

one_centre(Vs, A, B, C) :-
    aggregate_all(min(Y), member(v(_,Y,_), Vs), BL), aggregate_all(max(Y), member(v(_,Y,_), Vs), BH),
    aggregate_all(min(Z), member(v(_,_,Z), Vs), CL), aggregate_all(max(Z), member(v(_,_,Z), Vs), CH),
    ternary(40, BL, BH, [Y, F]>>( ternary(40, CL, CH, [Z, G]>>env_at(Vs, Y, Z, G), Z0), env_at(Vs, Y, Z0, F) ), B),
    ternary(40, CL, CH, [Z, G]>>env_at(Vs, B, Z, G), C),
    env_at(Vs, B, C, A).

env_at(Vs, Y, Z, F) :- aggregate_all(max(F1), ( member(v(X,Y1,Z1), Vs), F1 is X + sqrt((Y-Y1)**2 + (Z-Z1)**2) ), F0), F is float(F0).

ternary(0, L, H, _, X) :- !, X is (L + H) / 2.
ternary(N, L, H, F, X) :-
    M1 is L + (H - L) / 3, M2 is H - (H - L) / 3,
    call(F, M1, F1), call(F, M2, F2),
    N1 is N - 1,
    ( F1 =< F2 -> ternary(N1, L, M2, F, X) ; ternary(N1, M1, H, F, X) ).

% globals 16, 17 = sin(W x), cos(W x) for x pushed by TimeCode (and the
% higher harmonics from them)
harmonic_set_instrs(TimeCode, Is) :-
    nb_getval(rd_harmonic, harmonic(W)),
    harmonic_update(Up),
    append([ TimeCode, [f64_const(W), f64_mul, call(21), global_set(16)],
             TimeCode, [f64_const(W), f64_mul, call(22), global_set(17)], Up ], Is).

% sin(m W t), cos(m W t): globals 16, 17 for m = 1, else 16 bytes per m at
% rd_harm_off (m = 2..K)
harm_sc(1, [global_get(16)], [global_get(17)]) :- !.
harm_sc(M, [i32_const(0), f64_load(OS)], [i32_const(0), f64_load(OC)]) :-
    nb_getval(rd_harm_off, HO), OS is HO + 16*(M - 2), OC is OS + 8.

% m = 2..K by angle addition: s_m = s_{m-1} c_1 + c_{m-1} s_1,
% c_m = c_{m-1} c_1 - s_{m-1} s_1 (4 multiplications per harmonic)
harmonic_update(Is) :-
    nb_getval(rd_harmonics, K),
    findall(I, ( between(2, K, M), M1 is M - 1, harm_sc(M1, SP, CP),
                 nb_getval(rd_harm_off, HO), OS is HO + 16*(M - 2), OC is OS + 8,
                 append([ [i32_const(0)], SP, [global_get(17), f64_mul], CP, [global_get(16), f64_mul, f64_add, f64_store(OS)],
                          [i32_const(0)], CP, [global_get(17), f64_mul], SP, [global_get(16), f64_mul, f64_sub, f64_store(OC)] ], Is0),
                 member(I, Is0) ), Is).

%% ---------------------------------------------------------------------------
%% Basis mode. Every time-dependent rate is c0 + sum_k c_k phi_k(t) with
%% constant c >= 0 and bounded phi_k >= 0 (texpr_basis/2 finds the phi_k as
%% maximal non-linear subterms). The generator is then L_0 + sum_k phi_k(t)
%% L_k with constant-rate generators L_k, so the process superposes
%% independent channels: channel k proposes on its own clock at rate
%% G M_k phi_k(t) (G = cells * deg, M_k the uniformization bound of L_k) and
%% fires an outcome with its constant rate c_k / M_k. Each channel is compiled
%% as a constant-rate model of its own (tables, dispatch) and the kernel runs
%% the channel whose next proposal is earliest. A channel's clock is inverted
%% exactly when phi_k is periodic and piecewise linear (as in
%% piecewise-linear mode, per channel) or exponential, exp(a t + b) with
%% a < 0 (the integral inverts with one logarithm, and the channel stops
%% once its remaining integral is used up); any other phi_k is thinned against
%% its maximum S_k: the channel's outcomes have rates c_k phi_k(t) bounded by
%% c_k S_k, proposed at the constant rate G M_k (M_k now bounds c_k S_k) and,
%% once selected, fired with probability phi_k(t) / S_k (timed_pieces), so
%% phi_k is evaluated only when an outcome is selected.
%% Channel 0 holds the constant parts. Applies when the harmonic and
%% piecewise-linear modes do not (or with --basis), without clocks, with at
%% most 8 basis terms; anything else falls back to thinning.
basis_mode(CEs, basis(ETs, Ps, Fams)) :-
    maplist([E, E-Ts]>>texpr_basis(E, Ts), CEs, ETs),
    forall(( member(_-Ts, ETs), member(C-_, Ts) ), C > 0),
    findall(P, ( member(_-Ts, ETs), member(_-P, Ts), P \== one ), Ps0), list_to_set(Ps0, Ps),
    length(Ps, NP), NP >= 1, NP =< 8,
    maplist(basis_family, Ps, Fams).

basis_family(P, F) :-
    texpr_bounds(P, Lo, Hi), Lo \== ninf, Lo >= 0, Hi \== inf, Hi > 0,
    (   texpr_pl(P, Per, Ks), Ks = [_, _|_]
    ->  F = pl(Per, Ks)
    ;   P = exp(X), rd_texpr:angle(X, A, B), A < 0
    ->  F = expo(A, B)
    ;   F = thin(Hi) ).

% The channel IRs: channel one keeps the constant parts, channel phi the
% coefficients of phi. Channels with no outcomes are dropped.
basis_plan(IR, Opts, basis(ETs, Ps, Fams), Chans, PlanStats) :-
    IR = ir(CT, W, Cases, _, St),
    pairs_keys_values(PFs, Ps, Fams),
    findall(c(Phi, Fam, Cases1),
            ( member(Phi-Fam, [one-const|PFs]),
              maplist(channel_case(ETs, Phi-Fam), Cases, Cases1),
              once(( member(case(_,_,_,_,_,Rows,_,_), Cases1), member(_-[_|_], Rows) )) ), Cs),
    findall(ch(Phi, Fam, D, Gs, M, S),
            ( member(c(Phi, Fam, Cases1), Cs),
              rd_analyze:uniformization_bound(Cases1, B1),
              plan_units(ir(CT, W, Cases1, B1, St), Opts, plan(D, Gs, M), S), M > 0 ), Chans0),
    findall(ch(K, Phi, Fam, D, Gs, M), ( nth0(K, Chans0, ch(Phi, Fam, D, Gs, M, _)) ), Chans),
    findall(S, member(ch(_,_,_,_,_,S), Chans0), [S0|Ss]),
    PlanStats = S0.put(channels, [S0|Ss]).

channel_case(ETs, Phi-Fam, case(Id,I,L,T,K,Rows,Cp,Inf), case(Id,I,L,T,K,Rows1,Cp,Inf)) :-
    maplist({ETs, Phi, Fam}/[Key-Os, Key-Os1]>>(
                findall(o(V1,C,D,G), ( member(o(R,C,D,G), Os), channel_rate(R, ETs, Phi, V), V > 0,
                                     ( Fam = thin(S) -> U is V * S, V1 = x(U, V * Phi) ; V1 = V ) ), Os1) ),
            Rows, Rows1).

channel_rate(R, _, Phi, V) :- number(R), !, ( Phi == one -> V = R ; V = 0 ).
channel_rate(x(_, E), ETs, Phi, V) :- memberchk(E-Ts, ETs), ( member(C-P, Ts), P == Phi -> V = C ; V = 0 ).

% Channel state, 64 bytes per channel after the segment tables: 0 the next
% proposal time, 8 Lambda (integral of the channel's attempt rate per bond,
% M_k phi_k, since the segment's start), 16 period count, 24 32 * segment,
% 32 batch gap, 40 batch attempts left, 48 u scale M_k 2^-53. Piecewise-linear channels have a segment
% table (32 bytes per segment: start since the first knot, alpha, beta,
% integral), in units of M_k phi_k.
basis_layout(Chans, SegOff, Placed, Bytes, BChans) :-
    foldl(basis_seg, Chans, Tabs, SegOff-[], End-TabBytesR),
    reverse(TabBytesR, TBs), append(TBs, TabBytes),
    StateOff is (End + 7) // 8 * 8,
    length(Chans, NC), Pad is StateOff - End, length(PadB, Pad), maplist(=(0), PadB),
    findall(Bs, ( member(ch(_, _, Fam, _, _, M), Chans),
                  Sc is M * 2.0 ** -53,
                  length(Z0, 48), maplist(=(0), Z0), f64_bytes(Sc, ScB), length(Z1, 8), maplist(=(0), Z1),
                  append([Z0, ScB, Z1], Bs) ), StBs),
    append(StBs, StBytes), NCB is 64 * NC, length(StBytes, NCB),
    append([TabBytes, PadB, StBytes], Bytes),
    foldl({StateOff}/[ch(K, Phi, Fam, D, Gs, M), Tab, b(K, Phi, Fam1, D, Pl, M, Base), N0, N1]>>(
              Base is StateOff + 64*K, length(Gs, NG), length(Pl, NG), N1 is N0 + NG,
              ( Fam = pl(P, Ks) -> Tab = tab(TO, NS, X0, Starts), Fam1 = pl(P, Ks, TO, NS, X0, Starts) ; Fam1 = Fam ) ),
          Chans, Tabs, BChans0, 0, _),
    split_placed(BChans0, Placed, BChans).

basis_seg(ch(_, _, Fam, _, _, M), Tab, Off-Acc, Off1-Acc1) :-
    (   Fam = pl(P, Ks)
    ->  findall(X, member(X-_, Ks), Xs), findall(V1, ( member(_-V, Ks), V1 is M * max(V, 0) ), Ms),
        Xs = [X0|_], append(Xs, [X0 + P], XsW), Ms = [MF|_], append(Ms, [MF], MsW),
        seg_rows(XsW, MsW, X0, Rows), length(Rows, NS),
        findall(O, member([O|_], Rows), Starts),
        append(Rows, Vals), maplist(f64_bytes, Vals, Bss), append(Bss, Bytes),
        Tab = tab(Off, NS, X0, Starts), length(Bytes, NB), Off1 is Off + NB, Acc1 = [Bytes|Acc]
    ;   Tab = none, Off1 = Off, Acc1 = Acc ).

% the placed groups, in order, back to their channels
split_placed([], [], []).
split_placed([b(K, Phi, Fam, D, Pl, M, Base)|Bs], Placed, [b(K, Phi, Fam, D, Pl, M, Base)|Bs1]) :-
    append(Pl, Rest, Placed), split_placed(Bs, Rest, Bs1).

% attempt: dispatch on the current channel (global 34)
basis_attempt_body(BChans, Body) :-
    findall(B, ( member(b(_, _, _, D, Pl, _, _), BChans),
                 dispatch_code(attempt, D, Pl, [i32_const(0)], B0), append(B0, [return], B) ), Bodies),
    length(Bodies, N), N1 is N - 1, numlist(0, N1, Ls),
    switch([global_get(34), br_table(Ls, N)], Bodies, Sw), append(Sw, [i32_const(0)], Body).

% enumerate: every channel's outcomes, each rate scaled by phi_k(now)
% (locals: 9 the channel's first entry, 10 phi)
basis_enum_body(BChans, Body) :-
    enum_entry(ES),
    findall(B, ( member(b(_, Phi, Fam, D, Pl, _, _), BChans),
                 dispatch_open(enumerate, D, Pl, B0),
                 (   ( Fam = const ; Fam = thin(_) ) -> Scale = []
                 ;   texpr_wasm(Phi, 10, PhiCode),
                     append([ [global_get(9), local_set(10)], PhiCode, [local_set(10)],
                              [ block([ loop([ local_get(9), local_get(6), i32_ge_u, br_if(1),
                                               local_get(2), local_get(9), i32_const(ES), i32_mul, i32_add, local_tee(7),
                                               local_get(7), f64_load(0), local_get(10), f64_mul, f64_store(0),
                                               local_get(9), i32_const(1), i32_add, local_set(9), br(0) ]) ]) ] ], Scale) ),
                 append([ [local_get(6), local_set(9)], B0, Scale ], B) ), Bs),
    append(Bs, Body0), append(Body0, [local_get(6)], Body).

% dispatch without returning: the selected group's code, then fall through
dispatch_open(Mode, D, Placed, Body) :-
    rd_ir:ir_dispatch(Mode, D, Placed, open, Prog), rd_ir:ir_lower(Prog, Body).

% Run step: the channel with the earliest next proposal (local 14) and its
% time (global 9); global 34 = channel, global 19 = its u scale.
basis_pick(BChans, Is) :-
    BChans = [b(_, _, _, _, _, _, B0)|Rest],
    findall(I, ( member(b(K, _, _, _, _, _, B), Rest),
                 member(I, [ i32_const(0), i64_load(B), local_set(7),
                             i32_const(K), local_get(14), local_get(7), local_get(6), i64_lt_u, select, local_set(14),
                             local_get(7), local_get(6), local_get(7), local_get(6), i64_lt_u, select, local_set(6) ]) ), Min),
    B48 is B0 + 48,
    append([ [ i32_const(0), i64_load(B0), local_set(6), i32_const(0), local_set(14) ], Min,
             [ local_get(6), f64_reinterpret_i64, local_tee(15), global_set(9),
               local_get(14), global_set(34),
               local_get(14), i32_const(64), i32_mul, f64_load(B48) ] ], Pick0),
    append(Pick0, [global_set(19)], Is).

% Function 29, chan_advance(k): the channel's next proposal time.
% Locals: 0 k, 1 i64, 2 i32, 3 4 5 f64, 6 i32 (32 * segment).
chan_advance_body(BChans, Body) :-
    nb_getval(rd_epochs, Ep),
    epoch_gap(inline(l(1, 2, 3, 4)), Gap),
    findall(Br, ( member(b(_, _, Fam, _, _, M, B), BChans), chan_branch(Ep, Gap, Fam, M, B, Br) ), Bodies),
    length(Bodies, N), N1 is N - 1, numlist(0, N1, Ls),
    switch([local_get(0), br_table(Ls, N)], Bodies, Body).

chan_branch(Ep, Gap, Fam, M, B, Br) :-
    B8 is B+8, B16 is B+16, B24 is B+24, B32 is B+32, B40 is B+40,
    (   Ep = batch(_)
    ->  In = [ i32_const(0), f64_load(B32), global_set(32), i32_const(0), i32_load(B40), global_set(33) ],
        Out = [ i32_const(0), global_get(32), f64_store(B32), i32_const(0), global_get(33), i32_store(B40) ]
    ;   In = [], Out = [] ),
    (   Fam = pl(P, _, TO, NS, X0, _)
    ->  TO8 is TO+8, TO16 is TO+16, seg_loop(B, TO, NS, Loop),
        append([ In, [ i32_const(0), i32_const(0), f64_load(B8) ], Gap,
                 [ global_get(20), f64_mul, f64_add, f64_store(B8) ], Out,
                 [ i32_const(0), i32_load(B24), local_set(6), block([loop(Loop)]),
                   i32_const(0), local_get(6), i32_store(B24),
                   % tau = 2 Lambda / (alpha + sqrt(alpha^2 + 2 beta Lambda))
                   i32_const(0), f64_load(B8), local_tee(3), local_get(3), f64_add,
                   local_get(6), f64_load(TO8), local_tee(4),
                   local_get(4), local_get(4), f64_mul, local_get(6), f64_load(TO16), local_get(3), f64_mul,
                   f64_const(2.0), f64_mul, f64_add, f64_const(0.0), f64_max, f64_sqrt, f64_add,
                   f64_const(1.0e-300), f64_max, f64_div, local_set(5),
                   i32_const(0),
                   i32_const(0), f64_load(B16), f64_const(P), f64_mul, f64_const(X0), f64_add,
                   local_get(6), f64_load(TO), f64_add, local_get(5), f64_add, f64_store(B) ] ], Br)
    ;   Fam = expo(A, Bx)
    ->  % y = exp(a T) at 8: y' = y + a gap / (G M e^b); T' = ln(y') / a, or never
        K1 is A / (M * exp(Bx)), IA is 1 / A,
        append([ In, [ i32_const(0), f64_load(B8) ], Gap,
                 [ f64_const(K1), f64_mul, global_get(20), f64_mul, f64_add, local_set(3) ], Out,
                 [ i32_const(0), local_get(3), f64_store(B8),
                   local_get(3), f64_const(0.0), f64_gt,
                   if([ local_get(3), call(11), f64_const(IA), f64_mul, local_set(4) ],
                      [ f64_const(1.0e300), local_set(4) ]),
                   i32_const(0), local_get(4), f64_store(B) ] ], Br)
    ;   Inv is 1 / M,
        append([ In, [ i32_const(0), i32_const(0), f64_load(B) ], Gap,
                 [ f64_const(Inv), f64_mul, global_get(20), f64_mul, f64_add, f64_store(B) ], Out ], Br) ).

% carry Lambda across segments (and periods) while it exceeds the segment's integral
seg_loop(B, TO, NS, Loop) :-
    B8 is B+8, B16 is B+16, TO24 is TO+24, NS32 is 32*NS,
    Loop = [ i32_const(0), f64_load(B8), local_get(6), f64_load(TO24), f64_lt, br_if(1),
             i32_const(0), i32_const(0), f64_load(B8), local_get(6), f64_load(TO24), f64_sub, f64_store(B8),
             local_get(6), i32_const(32), i32_add, local_tee(6), i32_const(NS32), i32_eq,
             if([ i32_const(0), local_set(6),
                  i32_const(0), i32_const(0), f64_load(B16), f64_const(1.0), f64_add, f64_store(B16) ]),
             br(0) ].

% Function 30, chan_init(t): every channel's clock from time t.
% Locals: 0 t, 1 i32, 2 3 f64.
chan_init_body(BChans, Body) :-
    findall(Is, ( member(b(K, _, Fam, _, _, _, B), BChans), chan_init1(K, Fam, B, Is) ), Iss),
    append(Iss, Body).

chan_init1(K, Fam, B, Is) :-
    B8 is B+8, B16 is B+16, B24 is B+24,
    (   Fam = pl(P, _, TO, _, X0, [_|Starts])
    ->  IP is 1 / P, TO8 is TO+8, TO16 is TO+16,
        findall(I, ( member(S, Starts), member(I, [local_get(2), f64_const(S), f64_ge, i32_add]) ), Cmp),
        append([ [ local_get(0), f64_const(X0), f64_sub, local_tee(2), f64_const(IP), f64_mul, f64_floor, local_set(3),
                   i32_const(0), local_get(3), f64_store(B16),
                   local_get(2), local_get(3), f64_const(P), f64_mul, f64_sub, local_set(2),
                   i32_const(0) ], Cmp,
                 [ i32_const(5), i32_shl, local_set(1),
                   i32_const(0), local_get(1), i32_store(B24),
                   local_get(2), local_get(1), f64_load(TO), f64_sub, local_set(2),
                   i32_const(0),
                   local_get(2), local_get(1), f64_load(TO8), local_get(1), f64_load(TO16), local_get(2), f64_mul,
                   f64_const(0.5), f64_mul, f64_add, f64_mul, f64_store(B8),
                   i32_const(K), call(29) ] ], Is)
    ;   Fam = expo(A, _)
    ->  Is = [ i32_const(0), local_get(0), f64_const(A), f64_mul, call(20), f64_store(B8), i32_const(K), call(29) ]
    ;   Is = [ i32_const(0), local_get(0), f64_store(B), i32_const(K), call(29) ] ).

% seed(): every channel's batch starts afresh
basis_seed(BChans, Is) :-
    findall(I, ( member(b(_, _, _, _, _, _, B), BChans), B40 is B+40, member(I, [i32_const(0), i32_const(0), i32_store(B40)]) ), Is).

% mean proposal rate per bond (reporting)
basis_mean_rate(Chans, R) :-
    foldl([ch(_, _, Fam, _, _, M), A0, A1]>>(
              (   Fam = pl(P, Ks) -> pl_mean(P, Ks, Mn), A1 is A0 + M * Mn
              ;   Fam = expo(_, Bx) -> A1 is A0 + M * exp(Bx)
              ;   A1 is A0 + M ) ), Chans, 0.0, R).
pl_mean(P, Ks, Mn) :-
    findall(X, member(X-_, Ks), Xs), findall(V, member(_-V, Ks), Vs),
    Xs = [X0|_], append(Xs, [X0 + P], XsW), Vs = [V0|_], append(Vs, [V0], VsW),
    seg_integrals(XsW, VsW, Is), sum_list(Is, I), Mn is I / P.

basis_meta(BChans, R, _{ kind: "basis", channels: Cs, mean_attempt_rate: R }) :-
    findall(C, ( member(b(_, Phi, Fam, _, _, M, _), BChans),
                 format(string(PS), '~w', [Phi]),
                 (   Fam = thin(S) -> C = _{ phi: PS, family: "thinned", bound: M, phi_max: S }
                 ;   Fam = pl(P, Ks, _, _, _, _) -> findall([X, V], member(X-V, Ks), KJ),
                     C = _{ phi: PS, family: "piecewise", bound: M, period: P, knots: KJ }
                 ;   Fam = expo(A, Bx) -> C = _{ phi: PS, family: "exponential", bound: M, a: A, b: Bx }
                 ;   C = _{ phi: PS, family: "constant", bound: M } ) ), Cs).

% Certificate extra: chan_advance's code (every branch, conservatively),
% its segment loop run once per segment (a gap crossing at most one period),
% and the math functions the thinned channels call.
basis_cost(StepPlain, C) :-
    (   nb_current(rd_basis_chans, BChans), BChans \== []
    ->  chan_advance_body(BChans, CA), instr_count(CA, C1),
        aggregate_all(sum(X), ( member(b(_, _, pl(_, _, TO, NS, _, _), _, _, _, B), BChans),
                                seg_loop(B, TO, NS, L), instr_count(L, NL), X is (NL + 1) * (NS - 1) ), C2),
        math_funcs(MFs), MFs = [fn(_,_,Ex), fn(_,_,Sn), fn(_,_,Cs)],
        instr_count(Ex, CE), instr_count(Sn, CS), instr_count(Cs, CC), CM is max(CE, max(CS, CC)),
        aggregate_all(count, ( sub_term(I, StepPlain), nonvar(I), memberchk(I, [call(20), call(21), call(22)]) ), NCalls),
        ln_body(Ln), instr_count(Ln, CL),
        aggregate_all(count, ( sub_term(I, CA), I == call(11) ), NLn),
        C is C1 + C2 + NCalls * CM + NLn * CL
    ;   C = 0 ).

%% ---------------------------------------------------------------------------
%% Resource certificate, computed on the emitted instructions.
%
% Worst case for one attempt(): every case passes its tests and scans its
% longest row without firing, then one outcome fires (the costliest fire).
% Per-iteration and per-case costs are static instruction counts.

certificate(Dispatch, Placed, StepPlain, DirCost, Cert) :-
    ( Dispatch == none -> DCost = 0 ; Dispatch = a(_,_) -> DCost = 6 ; DCost = 12 ),
    % (aggregate_all(max) fails when there is nothing: a model none of whose
    % rules can fire has no units)
    (   aggregate_all(max(W), ( member(G, Placed), rd_ir:ir_group(attempt, G, Us), foldl(unit_cost, Us, 0-0, Scan-MaxFire),
                                W is DCost + Scan + MaxFire + 2 ), Worst0)
    ->  Worst = Worst0 ; Worst = 2 ),
    instr_count(StepPlain, S0), next_instrs(NB), length(NB, LNB),
    epoch_worst(EW), basis_cost(StepPlain, BC),
    % (a thinned site outcome: a uniform and a rate evaluation)
    ( nb_current(rd_site_timed, true) -> eval_worst(SEW), SiteThin is SEW + LNB ; SiteThin = 0 ),
    Step is S0 + 2*LNB + 5 + DirCost + EW + BC + SiteThin,  % RNG calls, loop exit and back edge, direction choice, epoch gaps
    Total is Worst + Step,
    ( aggregate_all(max(M), (member(G, Placed), member(pu(_,_,_,_,_,M), G)), MaxRow0) -> MaxRow = MaxRow0 ; MaxRow = 0 ),
    Cert = _{ unit: "wasm instructions executed (static count)",
              attempt_worst_case: Worst,
              per_attempt_overhead: Step, epoch_gap_extra: EW,
              total_worst_case_per_attempt: Total,
              max_outcomes_per_row: MaxRow,
              runtime_recursion: 0, heap_allocation_per_attempt: 0,
              scratch_bytes: 16 }.

% The instructions of a typical attempt, for comparing cell layouts
% (rdc.pl, choose_layout): the per-attempt overhead and the dispatch, then,
% averaged over the dispatch groups, every unit's prefix (its tests, keys
% and row skip) and one unit's first entry and fire, averaged over its
% units. Static counts of the emitted code, like the certificate's, but of
% the common path rather than the worst one.
typical_attempt(Dispatch, Placed, Step, T) :-
    ( Dispatch == none -> DCost = 0 ; Dispatch = a(_,_) -> DCost = 6 ; DCost = 12 ),
    findall(G1, ( member(G, Placed), G \== [],
                  rd_ir:ir_group(attempt, G, Us),
                  findall(P-F, ( member(U, Us), rd_ir:ir_unit_shape(U, shape(NP, NB, NA, NF, _)),
                                 P is 1 + NP, F is NB + NA + 4 + NF ), PFs),
                  pairs_keys_values(PFs, Ps, Fs), sum_list(Ps, SP), sum_list(Fs, SF), length(Fs, NU),
                  G1 is SP + SF / NU ), Gs),
    ( Gs == [] -> Mean = 0 ; sum_list(Gs, S), length(Gs, NG), Mean is S / NG ),
    T is Step + DCost + Mean.

% the costliest evaluation of a time-dependent (or indicator) rate (function
% 23: the switch, then one expression's code)
eval_worst(W) :-
    nb_getval(rd_texprs, Es),
    (   Es == [] -> W = 0
    ;   aggregate_all(max(N), ( member(E, Es), texpr_wasm(E, 1, C), instr_count(C, N) ), M),
        length(Es, L), W is M + L + 8 ).

% Worst case of the epoch gap beyond its inline code: the ziggurat's slow
% path (two uniforms, an exp and a log) for exact epochs, or a batch refill
% (two tries of three uniforms, three logs and a cosine) for batches.
epoch_worst(C) :-
    nb_getval(rd_epochs, E),
    next_instrs(NB), length(NB, LNB), ln_body(Ln), instr_count(Ln, CL),
    math_funcs([fn(_,_,Exp), _, fn(_,_,Cos)]), instr_count(Exp, CE), instr_count(Cos, CC),
    (   E == mean -> C = 0
    ;   E == exact -> zig_slow_body(Z), instr_count(Z, CZ), C is CZ + 2*LNB + CE + CL
    ;   epoch_batch_body(Is), Is = [block([loop(Try)])|Post],
        instr_count(Try, CT), instr_count(Post, CP),
        C is 2*(CT + 3*LNB + 3*CL + CC) + CP + 2 ).

% Non-firing units stop at the row-total skip (prefix only); at most one unit
% scans a row, and it either fires or exits after MaxRow iterations.
% (a pass over the units of the pair program, rd_ir: each unit's shape)
unit_cost(U, S0-F0, S-F) :-
    rd_ir:ir_unit_shape(U, shape(NP, NB, NA, NF, MaxRow)),
    Iter is NB + 1 + NA,
    S is S0 + 1 + NP,
    F is max(F0, 1 + MaxRow*Iter + 4 + NF).

% Longest straight path through a fire body (a switch runs one branch).
worst_path([block(Out)], N) :- switch_shape(Out, Sel, Bodies), !,
    instr_count(Sel, NS), aggregate_all(max(X), (member(B, Bodies), instr_count(B, X)), NB),
    N is NS + NB + 2.
worst_path(Is, N) :- instr_count(Is, N).

switch_shape(Out, Sel, Bodies) :- unwind(Out, [], Sel, Bodies).
unwind([block(In)|Rest], Acc, Sel, Bodies) :- !, unwind(In, [Rest|Acc], Sel, Bodies).
unwind(Sel, Bodies, Sel, Bodies).

group_meta(PUs, _{ units: NU, unit_sizes: Sizes, origins: Os, comps: CompsJ }) :-
    findall(CJ, ( member(pu(u(_,Cs,_,_,_,_),_,_,_,_,_), PUs),
                  findall(D, ( member(C, Cs), comp_desc(C, D) ), CJ) ), CompsJ),
    length(PUs, NU),
    findall(S, member(pu(u(_,_,S,_,_,_),_,_,_,_,_), PUs), Sizes),
    findall(NC, ( member(pu(u(_,Cs,_,_,_,_),_,_,_,_,_), PUs),
                  aggregate_all(count, member(k(_,_,_,_,_,map(_,_,_,_)), Cs), NC) ), _),
    findall(O, member(pu(u(_,_,_,_,_,O),_,_,_,_,_), PUs), Os).

comp_desc(k(S,O,W,R,_,M), D) :- ( M = map(_,N,_,_) -> true ; N = R ), format(string(D), "~w@~w:~w ~w->~w", [S,O,W,R,N]).
comp_desc(dk(Ts,R,_,M), D) :-
    ( M = map(_,N,_,_) -> true ; N = R ),
    findall(F, ( member(t(S,O,W,_,_), Ts), format(string(F), "~w@~w:~w", [S,O,W]) ), Fs), atomic_list_concat(Fs, '+', FA),
    format(string(D), "sum(~w) ~w->~w", [FA,R,N]).

case_meta(case(Id,I,Line,_,_,code(cspec(_, Arms, Leaves, _), _),_,info(Desc,KN,_)), D) :- !,
    length(Arms, NA), aggregate_all(sum(N), ( member(_-arm(Ps, _), Arms), length(Ps, N) ), NP),
    aggregate_all(sum(N), ( member(leaf(_, _, Vs), Leaves), length(Vs, N) ), NL),
    format(string(Is), '~w', [I]), format(string(DescS), '~w', [Desc]),
    maplist([X,Y]>>format(string(Y),'~w',[X]), KN, KNs),
    D = _{ id: Id, clause: Is, line: Line, head: DescS, key_fields: KNs, lowered: "code",
           arms: NA, paths: NP, leaf_entries: NL }.
case_meta(case(Id,I,Line,_,KCs,Rows,Copies,info(Desc,KN,DN)), D) :-
    foldl([KC,P0,P1]>>(rd_analyze:kc_radix(KC,R), P1 is P0*R), KCs, 1, Size),
    aggregate_all(max(L), (member(_-Os, Rows), length(Os, L)), MaxRow),
    length(Rows, NR), include([C]>>(C = cp(_,_,_,_,_)), Copies, CpOnly), length(CpOnly, NC), length(KCs, NK),
    format(string(Is), '~w', [I]),
    format(string(DescS), '~w', [Desc]),
    maplist([X,Y]>>format(string(Y),'~w',[X]), KN, KNs),
    maplist([X,Y]>>format(string(Y),'~w',[X]), DN, DNs),
    D = _{ id: Id, clause: Is, line: Line, head: DescS, key_fields: KNs, key_components: NK,
           demoted: DNs, table_size: Size, nonempty_rows: NR, max_row: MaxRow, copies: NC }.

%% ---------------------------------------------------------------------------
%% Cell type as JSON (for decoding states in JavaScript)

ct_json(ct(W, TagW, Alts), _{ width: W, tag_width: TagW, alts: AJ }) :-
    maplist(alt_json, Alts, AJ).

alt_json(Alt, _{ skeleton: SkelS, fields: FJ }) :-
    copy_term(Alt, alt(S, Fs, _)),
    foldl(bind_holes, Fs, 0, _),
    format(string(SkelS), '~w', [S]),
    maplist(field_json, Fs, FJ).

bind_holes(fld(Hs, _, _), N0, N) :-
    foldl([H, K0, K1]>>(format(atom(H), '\u00a7~w\u00a7', [K0]), K1 is K0+1), Hs, N0, N).

field_json(fld(Hs, Off, sub(CT)), _{ holes: Hs, offset: Off, sub: J }) :- ct_json(CT, J).
field_json(fld(Hs, Off, joint(W, Ts)), _{ holes: Hs, offset: Off, width: W, tuples: TS }) :-
    maplist([T, TSs]>>maplist([X,Y]>>format(string(Y),'~w',[X]), T, TSs), Ts, TS).

%% ---------------------------------------------------------------------------
%% Direction choice (dir/3, see rd_dir). Per non-isotropic topology: class
%% tables per top-level alternative of A (u16 per key) and, per class, the
%% cumulative thresholds round(2^32 * P(direction <= k)) as u64. dir_pick(a, r)
%% returns the first k with r < threshold(k), or -1 if A's weights are all 0.
%% Threshold quantization moves each direction probability by under 2^-32.

dir_layout(none, Off, [], Off, []) :- !.
dir_layout(dirs(Topos), Off0, Placed, End, Bytes) :-
    foldl(dir_topo_layout, Topos, Placed0, Off0-[], End-Bytes),
    exclude(==(iso), Placed0, Placed).

dir_topo_layout(topo(_, isotropic), iso, S, S) :- !.
dir_topo_layout(topo(T, spec(Alts, Classes)), dt(TId, ND, CumBase, AltsP), Off0-B0, Off-B) :-
    topo_id(T, TId),
    Classes = [C0|_], length(C0, ND),
    CumBase is (Off0 + 7) // 8 * 8,
    pad(CumBase - Off0, P0),
    findall(Bs, ( member(Ws, Classes), cumulative(Ws, Cs), member(X, Cs), u64_bytes(X, Bs) ), CBs0),
    append(CBs0, CBs),
    length(Classes, NC), Off1 is CumBase + NC*ND*8,
    foldl(alt_tab_layout, Alts, AltsP, Off1-[], Off-ABs),
    append([B0, P0, CBs, ABs], B).

alt_tab_layout(alt(Comps, Ids), at(Comps, Base, Size), Off0-B0, Off-B) :-
    Base is (Off0 + 1) // 2 * 2, pad(Base - Off0, P),
    length(Ids, Size),
    findall(X, ( member(I, Ids), ( X is I /\ 255 ; X is I >> 8 ) ), Bs),
    Off is Base + 2*Size,
    append([B0, P, Bs], B).

pad(E, L) :- N is E, length(L, N), maplist(=(0), L).

cumulative(Ws, Cs) :-
    sum_list(Ws, Tot),
    (   Tot =:= 0 -> maplist([_, 0]>>true, Ws, Cs)
    ;   foldl({Tot}/[W, A0-L0, A1-[C|L0]]>>( A1 is A0 + W, C is round(A1 / Tot * 2.0**32) ), Ws, 0.0-[], _-Rev),
        reverse(Rev, Cs0),
        append(Init, [_], Cs0), append(Init, [4294967296], Cs) ).

topo_id(_, 0).            % one world per module: the table is always number 0

% dir_pick locals: 0 a, 1 r, 2 r64, 3 key, 4 cum
dir_pick_body(Placed, Body) :-
    Uniform = [ local_get(2), global_get(3), i64_extend_i32_u, i64_mul,
                i64_const(32), i64_shr_u, i32_wrap_i64 ],
    findall(I, ( member(DT, Placed), DT = dt(TId,_,_,_), dir_topo_code(DT, Code),
                 I = [ global_get(4), i32_const(TId), i32_eq, if(Code) ] ), Is),
    append(Is, Sel),
    append([ [local_get(1), i64_extend_i32_u, local_set(2)], Sel, Uniform ], Body).

% Only one topology branch runs: prelude + topology tests + the costliest
% branch, or the uniform tail.
dir_pick_cost(Placed, Cost) :-
    length(Placed, NT),
    findall(C, ( member(DT, Placed), dir_topo_code(DT, Code), instr_count(Code, C) ), Cs),
    max_list([7|Cs], Max),
    Cost is 3 + 4*NT + Max.

dir_topo_code(dt(_, ND, CumBase, [at(Comps, Base, Size)]), Code) :- !,
    dir_alt_code(ND, CumBase, Comps, Base, Size, Code).
dir_topo_code(dt(_, ND, CumBase, Alts), Code) :-
    nb_getval(rd_dir_tagw, TagW),
    TM is (1 << TagW) - 1, length(Alts, NA), Span is 1 << TagW, S1 is Span - 1,
    findall(L, (between(0, S1, I), ( I < NA -> L = I ; L = NA )), Labels),
    maplist({ND,CumBase}/[at(C,B,S), Cd]>>dir_alt_code(ND, CumBase, C, B, S, Cd), Alts, Bodies),
    switch([local_get(0), i64_const(TM), i64_and, i32_wrap_i64, br_table(Labels, NA)], Bodies, Sw),
    append(Sw, [i32_const(-1), return], Code).

dir_alt_code(ND, CumBase, Comps, Base, Size, Code) :-
    (   Comps == [] -> KI = [i32_const(0)]
    ;   findall(I, ( member(k(a,O,W,_,St), Comps), word0(O, W), Mask is (1 << W) - 1,
                     ( O =:= 0 -> Sh = [] ; Sh = [i64_const(O), i64_shr_u] ),
                     ( St =:= 1 -> Mu = [] ; Mu = [i32_const(St), i32_mul] ),
                     append([[local_get(0)], Sh, [i64_const(Mask), i64_and, i32_wrap_i64], Mu], I) ), [I0|Is]),
        foldl([X, A0, A]>>append([A0, X, [i32_add]], A), Is, I0, KI) ),
    Stride is ND * 8,
    Head = [ local_tee(3), i32_const(Size), i32_ge_u, if([i32_const(-1), return]),
             local_get(3), i32_const(1), i32_shl, i32_load16_u(Base),
             i32_const(Stride), i32_mul, local_set(4) ],
    ND1 is ND - 1,
    findall(T, ( between(0, ND1, K), Off is CumBase + 8*K,
                 T = [ local_get(2), local_get(4), i64_load(Off), i64_lt_u, if([i32_const(K), return]) ] ), Ts),
    append(Ts, Tests),
    append([KI, Head, Tests, [i32_const(-1), return]], Code).

dir_meta(none, "isotropic (no dir/3)") :- !.
dir_meta(dirs(Ts), D) :-
    findall(T-V, ( member(topo(T, S), Ts),
                   ( S == isotropic -> V = "isotropic"
                   ; S = spec(_, Cs), length(Cs, N), format(string(V), "~w distribution classes", [N]) ) ), Ps),
    dict_pairs(D, _, Ps).

%% ---------------------------------------------------------------------------
%% Per-cell clocks (clock/2,3; see rd_clock). Event-driven kernel: every cell
%% has a next attempt time in the event tree below. An event takes the
%% earliest cell i, lets it attempt (direction, neighbour, outcome with u scaled
%% by the cell's clock rate lam = 1/(deg*mean)), then resamples i's clock, and
%% j's if j's state changed. Globals: 6 next-times base (f64 per cell), 7 and 8
%% the tree (see below), 9 now (f64), 10 number of cells.
%% Class records (32 bytes): lam f64 and mean f64 (written
%% by the runtime at configure, they depend on the degree), g-table base i32
%% (0 = exponential).

% Bound on total outgoing hazard per top-level alternative of A: max over the
% dispatch groups it can reach of the sum of unit row maxima, capped by M.
% A top-level alternative's bound: the largest hazard of the groups its
% attempts as A can reach, by interval analysis over the pair program
% (lib/rd_ir.pl) in the plain domain (each rate its own interval), capped
% by M
% (GTrees: each group's analysis as a tree, rd_ir ir_hazard_tree/5, made
% once and evaluated for each key value)
% (each group's bound, and with latest-held keys its bound for each key
% value, [B, B0, ..., B(NV-1)], depend only on its units: they are looked
% up in the compile cache by a hash of them, and the tree is made on a miss)
group_hazard_bounds([], [], _, []).
group_hazard_bounds([G|Gs], [PG|PGs], NV, [GBV|GBVs]) :-
    variant_sha1(G, GH), nb_getval(rd_key_names, KNs), nb_getval(rd_harmonic, HM), nb_getval(rd_pl, PM),
    cached(ghb(GH, NV, KNs, HM, PM), group_hazard_bound(PG, NV, GBV), GBV),
    group_hazard_bounds(Gs, PGs, NV, GBVs).
group_hazard_bound(PG, NV, [B|BVs]) :-
    rd_ir:ir_group(attempt, PG, Us), rd_ir:ir_hazard_tree(Us, w(0, 0), w(0, 0), plain, T),
    rd_ir:eval_hazard(T, B),
    ( NV > 1 -> key_values(NV, rd_ir:eval_hazard(T), BVs) ; BVs = [] ).
alt_bounds(Dispatch, GBs, Bound, NA, Bs) :-
    NA1 is NA - 1,
    findall(B, ( between(0, NA1, TA),
                 (   Dispatch = ab(TagW, Labels)
                 ->  aggregate_all(max(X), ( between(0, NA1, TB), I is (TA << TagW) \/ TB,
                                             nth0(I, Labels, L), ( nth0(L, GBs, X) -> true ; X = 0.0 ) ), B0)
                 ;   Dispatch = a(_, Labels)
                 ->  nth0(TA, Labels, L), ( nth0(L, GBs, B0) -> true ; B0 = 0.0 )
                 ;   GBs = [B0|_] -> true
                 ;   B0 = 0.0 ),
                 B is float(min(B0, Bound)) ), Bs).

group_bound_cg(Units, S) :-
    \+ ( member(U, Units), arg(4, U, code(_, _)) ), !,
    group_bound_cg0(Units, S).
group_bound_cg(Units, S) :- foldl([U, A0, A1]>>( rd_units:unit_max_row(U, M), A1 is A0 + M ), Units, 0.0, S).
group_bound_cg0(Units, S) :-
    foldl([u(_,_,_,Rows,_,_), A0, A1]>>(
              ( aggregate_all(max(T), ( member(_-Os, Rows), rd_analyze:mass_sum(Os, 0.0, T) ), M0)
              -> M = M0 ; M = 0.0 ), A1 is A0 + M), Units, 0.0, S).

clock_layout(none, _, Off, none, Off, []) :- !.
% (latest-held keys: a record per class and key value, record c NV + v,
% after the tables and not in the module's data: the runtime writes every
% field, the g-table base too, clocks.classes[c].gamma_base)
clock_layout(clocks(Alts, Classes, Tables), AltBounds, Off0, cp(ClsBase, AltsP, Classes, AltBounds, TabBases), End, Bytes) :-
    nb_current(rd_nv, NV), NV > 1, !,
    length(Classes, NC),
    foldl([Sh-T, Ts0-O0-B0, [Sh-O0|Ts0]-O1-B1]>>(
              findall(X, (member(V, T), f64_bytes(V, Bs), member(X, Bs)), TB),
              length(T, L), O1 is O0 + 8*L, append(B0, TB, B1)),
          Tables, []-Off0-[], TabBases-Off2-GBytes),
    foldl(alt_tab_layout, Alts, AltsP, Off2-[], Off3-ABs),
    ClsBase is (Off3 + 7) // 8 * 8, End is ClsBase + 32 * NC * NV,
    append(GBytes, ABs, Bytes).
clock_layout(clocks(Alts, Classes, Tables), AltBounds, Off0, cp(Off0, AltsP, Classes, AltBounds, TabBases), End, Bytes) :-
    length(Classes, NC),
    Off1 is Off0 + 32*NC,
    foldl([Sh-T, Ts0-O0-B0, [Sh-O0|Ts0]-O1-B1]>>(
              findall(X, (member(V, T), f64_bytes(V, Bs), member(X, Bs)), TB),
              length(T, L), O1 is O0 + 8*L, append(B0, TB, B1)),
          Tables, []-Off1-[], TabBases-Off2-GBytes),
    findall(RB, ( member(cl(Sh, _, _), Classes),
                  ( Sh =:= 1.0 -> GB = 0 ; memberchk(Sh-GB, TabBases) ),
                  u64_bytes(0, Z), u32_bytes(GB, G4), length(P12, 12), maplist(=(0), P12),
                  append([Z, Z, G4, P12], RB) ), RBs0),
    append(RBs0, RecBytes),
    foldl(alt_tab_layout, Alts, AltsP, Off2-[], Off-ABs),
    End = Off,
    append([RecBytes, GBytes, ABs], Bytes).

% Functions 11..19 (always present; stubs when the model has no clocks).
clock_funcs(CP, GridOff, TagW, Fns) :-
    ln_body(Ln),
    (   CP == none
    ->  Class = [i32_const(0)],
        Sample = [ call(27) ],
        Down = [i32_const(0)], Fix = [], Init = [], Touch = [], ClsBase = 0
    ;   CP = cp(ClsBase, AltsP, _, _, _),
        class_body(AltsP, TagW, Class),
        sample_body(ClsBase, Sample),
        next_cell_body(Down), update_body(Fix),
        init_body(GridOff, Init), touch_body(GridOff, Touch) ),
    Fns = [ fn(9,  [i64,f64,f64,f64,i32], Ln),
            fn(10, [i32], Class),
            fn(11, [i64,f64,i32,i32,i64,i32,f64], Sample),
            fn(6,  [i32,i64,i32], Down),
            fn(12, [i32,i32,i64,i32,i64,i64], Fix),
            fn(13, [i32,i32,i64,i64], Init),
            fn(12, [], Touch),
            fn(7,  [], [global_get(9)]),
            fn(6,  [], [i32_const(ClsBase)]) ].

% Natural log for x > 0 (normal), without division: x = 2^e m, m in [1,2);
% j = top 7 bits of m's mantissa, c_j = 1 + j/128; f = m (1/c_j) - 1 lies in
% [0, 2^-7); ln x = e ln 2 + ln c_j + ln(1+f), the last by its series to f^8
% (truncation below 2^-60). 1/c_j and ln c_j come from a 2 KB table.
% locals 0 x, 1 bits, 2 e, 3 m, 4 f, 5 tab
ln_body(Is) :-
    nb_getval(rd_ln_table, TB),
    findall(I, ( member(K, [7,6,5,4,3,2,1]), S is (-1)**(K+1), C is S / K,
                 member(I, [local_get(4), f64_mul, f64_const(C), f64_add]) ), Horner),
    C8 is -1/8, Ln2 is log(2.0),
    append([ [ local_get(0), i64_reinterpret_f64, local_tee(1),
               i64_const(52), i64_shr_u, i64_const(0x7FF), i64_and, f64_convert_i64_s,
               f64_const(1023.0), f64_sub, local_set(2),
               local_get(1), i64_const(45), i64_shr_u, i64_const(127), i64_and, i32_wrap_i64,
               i32_const(4), i32_shl, local_set(5),
               local_get(1), i64_const(0x000FFFFFFFFFFFFF), i64_and, i64_const(0x3FF0000000000000), i64_or,
               f64_reinterpret_i64, local_get(5), f64_load(TB), f64_mul, f64_const(1.0), f64_sub, local_set(4),
               f64_const(C8) ], Horner,
             [ local_get(4), f64_mul,
               local_get(5), f64_load(TB+8), f64_add,
               local_get(2), f64_const(Ln2), f64_mul, f64_add ] ], Is).

class_body([at(Comps, Base, Size)], _, Is) :- !, class_alt(Comps, Base, Size, Is).
class_body(AltsP, TagW, Is) :-
    TM is (1 << TagW) - 1, length(AltsP, NA), Span is 1 << TagW, S1 is Span - 1,
    findall(L, (between(0, S1, I), ( I < NA -> L = I ; L = NA )), Labels),
    maplist([at(C,B,S), Cd]>>class_alt(C, B, S, Cd), AltsP, Bodies),
    switch([local_get(0), i64_const(TM), i64_and, i32_wrap_i64, br_table(Labels, NA)], Bodies, Sw),
    append(Sw, [i32_const(0)], Is).

% locals: 0 a, 1 key
class_alt(Comps, Base, Size, Code) :-
    (   Comps == [] -> KI = [i32_const(0)]
    ;   findall(I, ( member(k(a,O,W,_,St), Comps), word0(O, W), Mask is (1 << W) - 1,
                     ( O =:= 0 -> Sh = [] ; Sh = [i64_const(O), i64_shr_u] ),
                     ( St =:= 1 -> Mu = [] ; Mu = [i32_const(St), i32_mul] ),
                     append([[local_get(0)], Sh, [i64_const(Mask), i64_and, i32_wrap_i64], Mu], I) ), [I0|Is]),
        foldl([X, A0, A]>>append([A0, X, [i32_add]], A), Is, I0, KI) ),
    append(KI, [ local_tee(1), i32_const(Size), i32_ge_u, if([i32_const(0), return]),
                 local_get(1), i32_const(1), i32_shl, i32_load16_u(Base), return ], Code).

% sample(cls): mean * g(q), q ~ Exp(1) (ziggurat, function 27). g is tabulated at
% q = 2^e (1 + j/128) (rd_clock:gamma_g_table): the table position is read
% from q's exponent and top 7 mantissa bits, the fraction from the rest.
% locals 0 cls, 1 r, 2 q, 3 rec, 4 gb, 5 bits, 6 idx, 7 a
sample_body(ClsBase, Is) :-
    rd_clock:g_grid_e(E0, _), Q0 is 2.0**E0, NE is -E0,
    Is = [
        call(27), local_set(2),
        local_get(0), i32_const(5), i32_shl, i32_const(ClsBase), i32_add, local_set(3),
        local_get(3), i32_load(16), local_tee(4), i32_eqz,
        if([ local_get(3), f64_load(8), local_get(2), f64_mul, return ]),
        local_get(2), f64_const(Q0), f64_lt,
        if([ local_get(4), f64_load(0), local_get(3), f64_load(8), f64_mul, return ]),
        local_get(2), i64_reinterpret_f64, local_tee(5),
        i64_const(52), i64_shr_u, i64_const(1023), i64_sub, i64_const(NE), i64_add, i64_const(7), i64_shl,
        local_get(5), i64_const(45), i64_shr_u, i64_const(127), i64_and, i64_add, i32_wrap_i64,
        i32_const(3), i32_shl, local_get(4), i32_add, local_tee(6), f64_load(0), local_set(7),
        local_get(7), local_get(6), f64_load(8), local_get(7), f64_sub,
        local_get(5), i64_const(0x1FFFFFFFFFFF), i64_and, f64_convert_i64_u,
        f64_const(2.842170943040401e-14), f64_mul, f64_mul, f64_add,
        local_get(3), f64_load(8), f64_mul ].

%% ---------------------------------------------------------------------------
%% Exp(1) variates: a 256-layer ziggurat (Marsaglia and Tsang 2000) for
%% f(x) = e^-x, tried once. Layers of equal area V: layer 0 is [0, x0) x
%% [0, f(r)] (x0 = V / f(r); beyond r it stands for the tail), layer i >= 1 is
%% [0, x_i) x [f(x_i), f(x_{i+1})], x_1 = r, x_{i+1} = -ln(f(x_i) + V / x_i),
%% x_256 = 0 (r from Marsaglia and Tsang). The top layer's ceiling is
%% f(x_255) + V / x_255 rather than 1, so its area is V exactly (with the
%% published r it closes only to 6e-14); points above 1 fail the curve test.
%% A draw picks layer i (8 low bits) and x = U x_i (53 high bits of the same
%% random number); x < x_{i+1} (inside the curve) is returned at once. Else:
%% layer 0 returns r - ln U' (the tail, by memorylessness); layer i >= 1 draws
%% y uniform in the layer's height and returns x if y < f(x). A rejected point
%% returns -ln U'' instead of retrying: accepted points are uniform under the
%% curve, so both branches give Exp(1) and so does their mixture, and the
%% worst case is three random numbers, one exp and one ln.
%% Table (rd_zig_off): per layer 16 bytes (x_i 2^-53, x_{i+1}), then
%% f(x_i) for i = 0..256 (f(x_0) = 0, unused).

zig_r_v(R, V) :- R = 7.69711747013104972, V is R*exp(-R) + exp(-R).
zig_xs(R, V, Xs) :- zig_xs(1, R, V, Xs).
zig_xs(255, X, _, [X]) :- !.
zig_xs(I, X, V, [X|T]) :-
    X2 is -log(exp(-X) + V/X), I1 is I+1, zig_xs(I1, X2, V, T).

zig_layers(R, V, Xs) :-   % x_0 .. x_256
    zig_xs(R, V, X1s), X0 is V / exp(-R), append([[X0], X1s, [0.0]], Xs).

zig_table_bytes(Bytes) :-
    zig_r_v(R, V), zig_layers(R, V, Xs),
    findall([W, K], ( between(0, 255, I), nth0(I, Xs, Xi), I1 is I+1, nth0(I1, Xs, K0),
                      W is Xi * 2.0** -53, K is float(K0) ), WKs0),
    append(WKs0, WKs),
    nth0(255, Xs, X255),
    findall(F, ( between(0, 256, I), nth0(I, Xs, Xi),
                 ( I =:= 0 -> F = 0.0 ; I =:= 256 -> F is exp(-X255) + V / X255 ; F is exp(-Xi) ) ), Fs),
    append(WKs, Fs, Vals), maplist(f64_bytes, Vals, Bss), append(Bss, Bytes).

% fast path: E left in local F1 (I64, I32 scratch)
zig_fast(I64, I32, F1, Is) :-
    nb_getval(rd_zig_off, ZO), ZO8 is ZO + 8,
    Is = [ call(0), local_tee(I64), i32_wrap_i64, i32_const(255), i32_and, i32_const(4), i32_shl, local_set(I32),
           local_get(I64), i64_const(11), i64_shr_u, f64_convert_i64_u, local_get(I32), f64_load(ZO), f64_mul,
           local_tee(F1), local_get(I32), f64_load(ZO8), f64_ge,
           if([ local_get(I32), local_get(F1), call(26), local_set(F1) ]),
           local_get(F1) ].

% slow path (function 26): params 0 = 16 * layer, 1 = x; local 2
zig_slow_body(Is) :-
    zig_r_v(R, _), nb_getval(rd_zig_off, ZO), FO is ZO + 256*16, FO8 is FO + 8,
    U = [ call(0), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(0.5), f64_add,
          f64_const(1.1102230246251565e-16), f64_mul ],
    append([ [ local_get(0), i32_eqz ], [ if(TailIs) ],
             [ local_get(0), i32_const(1), i32_shr_u, local_tee(0), f64_load(FO), local_tee(2) ],
             U,
             [ local_get(0), f64_load(FO8), local_get(2), f64_sub, f64_mul, f64_add,
               local_get(1), f64_neg, call(20), f64_lt, if([ local_get(1), return ]) ],
             U, [ call(11), f64_neg ] ], Is),
    append([ [f64_const(R)], U, [call(11), f64_sub, return] ], TailIs).

% exp1() (function 27): one Exp(1) variate; locals 0 i64, 1 i32, 2 f64
exp1_body(Is) :- zig_fast(0, 1, 2, Is).

%% Event tree: a fixed-size 4-ary tree of minimum times over the cells' next
%% times, stored as one implicit array: node 0 is the root, the children of
%% node n are 4n+1..4n+4, its parent is (n-1)>>2. Each internal node holds
%% only the minimum time below it. The leaves are the times array (cell i is
%% node L0 + i, L0 = (4^k-1)/3), padded with +inf to 4^k >= cells. The array
%% base A is 24 mod 32, so every group of four children fills one aligned 32
%% bytes, at A + 8 + 32n for parent n. next() finds the earliest cell by
%% walking down from the root to the child equal to its parent; update(i)
%% walks up i's path, recomputing minima, and stops at an unchanged node.
%% Globals: 6 times base (A + 8 L0), 7 L0, 8 A, 13 k. The shape is fixed at
%% configure; there are no pointers or position arrays.

% configure: k = ceil(log4 cells), then A after the grid, then the times.
% locals 3 s (= 4^k), 4 k
% (the grid's bytes: cells << 3, or cells * 8 K for a state of K words)
tree_layout_instrs(GridOff, Is) :-
    nb_getval(rd_words, K),
    ( K =:= 1 -> GBytes = [i32_const(3), i32_shl] ; GB is 8 * K, GBytes = [i32_const(GB), i32_mul] ),
    append([ [ i32_const(1), local_set(3), i32_const(0), local_set(4),
               block([loop([ local_get(3), global_get(10), i32_ge_u, br_if(1),
                             local_get(3), i32_const(2), i32_shl, local_set(3),
                             local_get(4), i32_const(1), i32_add, local_set(4), br(0) ])]),
               local_get(4), global_set(13),
               local_get(3), i32_const(1), i32_sub, i32_const(3), i32_div_u, global_set(7),
               i32_const(GridOff + 31), global_get(10) ], GBytes,
             [ i32_add, i32_const(-32), i32_and, i32_const(24), i32_add, global_set(8),
               global_get(8), global_get(7), i32_const(3), i32_shl, i32_add, global_set(6) ] ], Is).

% Times are nonnegative, so their bit patterns order as unsigned i64s. The tree
% compares them as integers, which compile to conditional moves; f64 minima
% and comparisons compile to branches on x86-64.
% Minimum of the four children of the node whose group address is in local G,
% using i64 locals X and Y.
min4(G, X, Y, Is) :-
    min2(G, 8, 16, X, Y, P), min2(G, 24, 32, X, Y, Q),
    % the first pair's minimum waits on the stack while the second pair uses X and Y
    minxy(X, Y, M), append([P, Q, [local_set(Y), local_set(X)], M], Is).
min2(G, O1, O2, X, Y, Is) :-
    minxy(X, Y, M), append([[local_get(G), i64_load(O1), local_set(X), local_get(G), i64_load(O2), local_set(Y)], M], Is).
minxy(X, Y, [local_get(X), local_get(Y), local_get(X), local_get(Y), i64_lt_u, select]).

% group address of parent P: A + 32 P
group_addr(P, G, [local_get(P), i32_const(5), i32_shl, global_get(8), i32_add, local_set(G)]).

% next() -> the cell with the earliest time. From the root, step to the first
% child whose time equals the parent's (the parent is the minimum of its
% children, so one does). locals 0 n, 1 v (i64), 2 g
next_cell_body(Is) :-
    next_cell_pieces(Pre, Loop, Post),
    append([Pre, [block([loop(Loop)])], Post], Is).

next_cell_pieces([ global_get(13), i32_eqz, if([i32_const(0), return]),
                   global_get(8), i64_load(0), local_set(1), i32_const(0), local_set(0) ],
                 Loop, [ local_get(0), global_get(7), i32_sub ]) :-
    group_addr(0, 2, G),
    append([ G,
             [ local_get(0), i32_const(2), i32_shl, i32_const(1), i32_add,
               i32_const(0), i32_const(1), i32_const(2), i32_const(3),
               local_get(2), i64_load(24), local_get(1), i64_eq, select,
               local_get(2), i64_load(16), local_get(1), i64_eq, select,
               local_get(2), i64_load(8), local_get(1), i64_eq, select,
               i32_add, local_tee(0), global_get(7), i32_lt_u, br_if(0) ] ], Loop).

% update(i): recompute the minima on i's path; stop at an unchanged node.
% locals 0 c (node), 1 p (parent), 2 g, 3 m, 4 parent address, 5 6 scratch (m, 5, 6 i64)
update_body(Is) :-
    update_pieces(Pre, Loop),
    append(Pre, [block([loop(Loop)])], Is).

update_pieces([ local_get(0), global_get(7), i32_add, local_set(0) ], Loop) :-
    group_addr(1, 2, G), min4(2, 5, 6, M),
    append([ [ local_get(0), i32_eqz, br_if(1),
               local_get(0), i32_const(1), i32_sub, i32_const(2), i32_shr_u, local_set(1) ],
             G, M,
             [ local_set(3),
               local_get(1), i32_const(3), i32_shl, global_get(8), i32_add, local_tee(4),
               i64_load(0), local_get(3), i64_eq, br_if(1),
               local_get(4), local_get(3), i64_store(0),
               local_get(1), local_set(0), br(0) ] ], Loop).

grid_load(L, GridOff, [local_get(L), i32_const(3), i32_shl, i64_load(GridOff)]).
taddr(L, [local_get(L), i32_const(3), i32_shl, global_get(6), i32_add]).
% resample(L): site L has entered its state (it changed, or the board was
% written): its next event after a draw from its class (the gamma delay for
% a state with a clock declared, which also leaves it waiting; the
% exponential attempt gap of a default class)
resample(L, GridOff, Is) :-
    taddr(L, TA), grid_load(L, GridOff, G),
    (   nb_current(rd_delay, true)
    ->  armed_addr(L, AA), append(AA, [i32_const(0), i32_store8(0)], Wait)
    ;   Wait = [] ),
    rec_of(L, RL),
    append([TA, [global_get(9)], G, [call(12)], RL, [call(13), f64_add, f64_store(0)], Wait], Is).
% A cell's record among the clock classes: its state's class (call(12)),
% and with latest-held keys (rd_nv > 1) the class times NV plus the key
% value of its site, local L (each class has a record per key value)
rec_of(L, Is) :-
    (   nb_current(rd_nv, NV), NV > 1
    ->  keyv_local_instrs(L, KV), append([[i32_const(NV), i32_mul], KV, [i32_add]], Is)
    ;   Is = [] ).
armed_addr(L, [i32_const(AS), i32_load(0), local_get(L), i32_add]) :- nb_getval(rd_armed_slot, AS).
% armed_resample(L): an armed site's next attempt, an exponential gap of
% mean 1 / (k M_s) (its class's bound per bond, at its record + 0)
armed_resample(L, GridOff, ClsBase, Is) :-
    taddr(L, TA), grid_load(L, GridOff, G), rec_of(L, RL),
    append([TA, [global_get(9), call(27)], G, [call(12)], RL,
            [i32_const(5), i32_shl, f64_load(ClsBase), global_get(3), f64_convert_i32_u, f64_mul, f64_div,
             f64_add, f64_store(0)]], Is).

% rekey(L): the cell at site L (local L) has a new key value, its mask
% changed (latest-held keys): an armed cell, or one of a default class,
% draws its next attempt afresh at its record's rate for the new value, an
% exponential gap, which is exact since the old gap's remainder is
% exponential too and independent of everything else; a waiting cell keeps
% its delay, which no rate enters (its first attempt reads the value when
% it arms). Then its path in the event tree.
rekey_instrs(L, GridOff, ClsBase, Is) :-
    armed_resample(L, GridOff, ClsBase, AR), append(AR, [local_get(L), call(15)], ARU),
    (   nb_current(rd_delay, true)
    ->  grid_load(L, GridOff, G), rec_of(L, RL), ClsFlag is ClsBase + 20, armed_addr(L, AA),
        append([G, [call(12)], RL, [i32_const(5), i32_shl, i32_load(ClsFlag), i32_eqz], AA, [i32_load8_u(0), i32_or, if(ARU)]], Is)
    ;   Is = ARU ).
% after an event: the target's cell when remove(target) took its cursor
% (the flag word rd_rekey_flag)
rekey_after(GridOff, ClsBase, Is) :-
    (   nb_current(rd_rekey_flag, RKF), RKF \== none
    ->  rekey_instrs(4, GridOff, ClsBase, RJ),
        Is = [i32_const(RKF), i32_load(0), if([i32_const(RKF), i32_const(0), i32_store(0) | RJ])]
    ;   Is = [] ).

% clock_init(): sample every cell's clock from now, pad to 4^k with +inf,
% then compute the internal nodes from the last to the root, so each node's
% children are ready before it. locals 0 i, 1 end, 2 3 scratch (i64)
init_body(GridOff, Is) :-
    resample(0, GridOff, R), taddr(0, TA), min4(1, 2, 3, M),
    append([ [ local_get(0), global_get(10), i32_ge_u, br_if(1) ], R,
             [ local_get(0), i32_const(1), i32_add, local_set(0), br(0) ] ], L1),
    append([ [ local_get(0), local_get(1), i32_ge_u, br_if(1) ], TA, [ f64_const(inf), f64_store(0),
             local_get(0), i32_const(1), i32_add, local_set(0), br(0) ] ], L2),
    append([ [ local_get(0), i32_eqz, br_if(1),
               local_get(0), i32_const(1), i32_sub, local_tee(0), i32_const(3), i32_shl, global_get(8), i32_add,
               local_get(0), i32_const(5), i32_shl, global_get(8), i32_add, local_set(1) ], M,
             [ i64_store(0), br(0) ] ], L3),
    Is = [ i32_const(0), local_set(0), block([loop(L1)]),
           i32_const(1), global_get(13), i32_const(1), i32_shl, i32_shl, local_set(1),
           block([loop(L2)]),
           global_get(7), local_set(0), block([loop(L3)]) ].

% touch(i): resample one cell (e.g. after painting) and update its path.
touch_body(GridOff, Is) :-
    resample(0, GridOff, R),
    append([R, [local_get(0), call(15)]], Is).

neighbour_code(Is) :-
    dirs_base(DB),
    nb_getval(rd_world_shear, Shear),
    Dbase = [ global_get(4), i32_const(6), i32_shl, local_get(3), i32_const(3), i32_shl, i32_add,
              local_set(12) ],
    WrapW = [ local_tee(13), local_get(13), global_get(1), i32_ge_u, global_get(1), i32_mul, i32_sub ],
    (   Shear == none
    ->  append([ Dbase,
                 [ local_get(11), local_get(12), i32_load(DB+4), i32_add, global_get(2), i32_add,
                   local_tee(13), local_get(13), global_get(2), i32_ge_u, global_get(2), i32_mul, i32_sub,
                   local_tee(13), local_get(13), global_get(2), i32_ge_u, global_get(2), i32_mul, i32_sub,
                   global_get(1), i32_mul,
                   local_get(10), local_get(12), i32_load(DB), i32_add, global_get(1), i32_add ],
                 WrapW, WrapW, [ i32_add, local_set(4) ] ], Is)
    ;   append([ Dbase,
                 [ local_get(11), local_get(12), i32_load(DB+4), i32_add, local_tee(13),
                   i32_const(0), i32_lt_s,
                   if([ local_get(13), global_get(2), i32_add, local_set(13),
                        global_get(12), local_set(5) ],
                      [ local_get(13), global_get(2), i32_ge_s,
                        if([ local_get(13), global_get(2), i32_sub, local_set(13),
                             global_get(11), local_set(5) ],
                           [ i32_const(0), local_set(5) ]) ]),
                   local_get(13), global_get(1), i32_mul,
                   local_get(10), local_get(12), i32_load(DB), i32_add, global_get(1), i32_add,
                   local_get(5), i32_add ],
                 WrapW, WrapW, WrapW, [ i32_add, local_set(4) ] ], Is) ).

% dir_weighted(+ClsBase, -Is): r/6, in the clocked and sum kernels: the
% bond's direction d (local 3) drawn in proportion to its bound B_d from the
% class's direction table (address at its record + 24; per direction an f64
% cumulative weight and an f64 scale, filled by the runtime), with the low
% 32 bits of the attempt's draw (local 9), and the scale that u is drawn on
% (local 15). Locals 13 and 16 are scratch.
dir_weighted(ClsBase, Is) :-
    ClsTab is ClsBase + 24, rec_of(2, R2),
    append([[local_get(6), call(12)], R2, Is0], Is),
    Is0 = [ i32_const(5), i32_shl, i32_load(ClsTab), local_set(13),
           local_get(9), i64_const(0xFFFFFFFF), i64_and, f64_convert_i64_u, f64_const(2.3283064365386963e-10), f64_mul, local_set(16),
           i32_const(0), local_set(3),
           block([loop([ local_get(3), global_get(3), i32_const(1), i32_sub, i32_ge_u, br_if(1),
                         local_get(16), local_get(13), local_get(3), i32_const(4), i32_shl, i32_add, f64_load(0), f64_lt, br_if(1),
                         local_get(3), i32_const(1), i32_add, local_set(3), br(0) ])]),
           local_get(13), local_get(3), i32_const(4), i32_shl, i32_add, f64_load(8), local_set(15) ].

% run(n) for clocked models: n events.
% locals: 0 n, 1 e, 2 i, 3 dir, 4 j, 5 -, 6 a, 7 b, 8 ev, 9 r, 10 x, 11 y,
%         12 dbase, 13 scratch, 14 j changed, 15 lam
event_run_body(GridOff, Profile, ProfOff, DirMode, CP, Body, StepPlain) :-
    event_run_body0(GridOff, Profile, ProfOff, DirMode, CP, Body0, StepPlain0),
    fire_calls(Body0, Body), fire_calls(StepPlain0, StepPlain).
event_run_body0(GridOff, Profile, ProfOff, DirMode, cp(ClsBase,_,_,_,_), Body, StepPlain) :-
    neighbour_code(Nb),
    grid_load(2, GridOff, GA), grid_load(4, GridOff, GB),
    resample(2, GridOff, RI), resample(4, GridOff, RJ),
    (   DirMode == directional
    ->  Dir = [ local_get(6), local_get(9), i64_const(0xFFFFFFFF), i64_and, i32_wrap_i64,
                call(10), local_tee(3), i32_const(-1), i32_eq, br_if(0) ]
    ;   Dir = [ local_get(9), i64_const(0xFFFFFFFF), i64_and, global_get(3), i64_extend_i32_u, i64_mul,
                i64_const(32), i64_shr_u, i32_wrap_i64, local_set(3) ] ),
    dirb(3, DB3),
    % (wide cells: whether i's and j's words past the first change, locals
    % 34 and 35, and whether i's new ones are j's old ones, 36, all before
    % they are stored)
    wide_flags(WFlags, WStore, WJ), wide_or(34, WI), wide_and(36, WS36), wide_reset(34, WR34),
    append([ WFlags,
             [ local_get(2), i32_const(3), i32_shl, i32_const(0), i64_load(0), i64_store(GridOff),
               local_get(4), i32_const(3), i32_shl, i32_const(0), i64_load(8), i64_store(GridOff) ], WStore,
             [ local_get(8), i32_const(1), i32_add, local_set(8),
               i32_const(0), i64_load(8), local_get(7), i64_ne ], WJ, [ local_set(14) ] ], FireIf),
    FireTail = [ if(FireIf) ],
    % r/6: the bond is chosen in proportion to its direction's bound B_d, and
    % u scaled to B_d / (mean * sum B) (dir_weighted), so each outcome still
    % fires with probability mean * rate, exactly while mean * sum B <= 1;
    % the runtime gives the class the gap mean = 1 / sum B (rd_runtime.mjs,
    % configure), so u is on [0, B_d)
    (   nb_current(rd_dir_bits, true)
    ->  dir_weighted(ClsBase, DirW),
        LamLoad = []
    ;   DirW = Dir,
        % (with site reactions the class's rate covers its site too: a pair
        % attempt's u is scaled by its pair bound, from the site table)
        (   nb_current(rd_site_prob, SPO), SPO \== none, nb_getval(rd_site_layout, sl(_, _, _, _))
        ->  SPO8 is SPO + 8, rec_of(2, R2), append([[local_get(6), call(12)], R2, [i32_const(5), i32_shl, f64_load(SPO8), local_set(15)]], LamLoad)
        ;   rec_of(2, R2), append([[local_get(6), call(12)], R2, [i32_const(5), i32_shl, f64_load(ClsBase), local_set(15)]], LamLoad) ) ),
    append([ DirW, Nb, GB, [local_set(7)], LamLoad,
             [ local_get(6), local_get(7) ], DB3, [
               local_get(9), i64_const(11), i64_shr_u, f64_convert_i64_u,
               f64_const(1.1102230246251565e-16), f64_mul, local_get(15), f64_mul,
               call(1) ], FireTail ], Plain),
    nb_setval(rd_sat_parts, none),
    % site reactions: with the chance its class gives (rd_site_prob), the
    % cell's attempt is a site attempt, u' uniform on [0, M_s) with M_s its
    % class's site bound at its record + 16 (site_body, as in the
    % uniformized kernel, which takes the module's largest); otherwise the
    % pair attempt above
    (   nb_current(rd_site_prob, SPOff), SPOff \== none, nb_getval(rd_site_layout, SL), SL = sl(_, _, _, _)
    ->  site_body(GridOff, Nb, SL, SiteBody),
        U53 = [ call(0), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(1.1102230246251565e-16), f64_mul ],
        rec_of(2, R2s), SPO16 is SPOff + 16,
        append([ U53, [ local_get(6), call(12)], R2s, [ i32_const(5), i32_shl, f64_load(SPOff), f64_lt,
                        if(SiteThen, Plain) ] ], Main),
        append([ U53, [ local_get(6), call(12)], R2s, [ i32_const(5), i32_shl, f64_load(SPO16), f64_mul, local_set(30) ], SiteBody ], SiteThen)
    ;   Main = Plain ),
    resample(31, GridOff, RP), append(RP, [local_get(31), call(15)], RPT), dirty_loop(RPT, Partners),
    % a declared clock (its class's flag at record + 20): a waiting site's
    % event arms it (no attempt) and schedules its first attempt; an armed
    % site attempts like a default class's, and stays armed (next attempt
    % after an exponential gap) until its state changes, which resamples it
    (   nb_current(rd_delay, true)
    ->  ClsFlag is ClsBase + 20,
        rec_of(2, R2f), append([[ local_get(6), call(12)], R2f, [i32_const(5), i32_shl, i32_load(ClsFlag) ]], Flag6),
        armed_addr(2, AA2), armed_resample(2, GridOff, ClsBase, ARI),
        append([ Flag6, [ if(Wait2, [i32_const(0), local_set(31)]) ] ], Gate),
        append([AA2, [i32_load8_u(0), i32_eqz, local_set(31)]], Wait2),
        append([AA2, [i32_const(1), i32_store8(0)], ARI, [local_get(2), call(15)]], Arm),
        % (reset_clock: bit 1 of the reset flag word restarts i, bit 2 j)
        nb_getval(rd_reset_flag, RFw),
        RB1 = [i32_const(RFw), i32_load(0), i32_const(1), i32_and], RB2 = [i32_const(RFw), i32_load(0), i32_const(2), i32_and, i32_const(0), i32_ne],
        append([GA, [local_get(6), i64_ne], WI, Flag6, [i32_eqz, i32_or], RB1, [i32_or, if(RI, ARI)]], RIc),
        % a swap (its flag word, set by the outcome's swap effect) moves the
        % clocks with the cells: the partner's pending time and armed byte go
        % to i (a fresh delay instead if its state changed beyond the
        % exchange: local 7 its state before), and the mover, now at j,
        % starts a new delay
        nb_getval(rd_swap_flag, SFw), taddr(2, TA2), taddr(4, TA4), armed_addr(4, AA4),
        append([ [i32_const(SFw), i32_const(0), i32_store(0)],
                 TA4, [f64_load(0), local_set(17)], AA4, [i32_load8_u(0), local_set(13)],
                 GA, [local_get(7), i64_eq], WS36, RB1, [i32_eqz, i32_and,
                      if(Keep, RI), local_get(2), call(15)],
                 RJ, [local_get(4), call(15)] ], SwapCase),
        append([TA2, [local_get(17), f64_store(0)], AA2, [local_get(13), i32_store8(0)]], Keep),
        append([RIc, [local_get(2), call(15)], [local_get(14)], RB2, [i32_or, if(RJT)]], Tail),
        rekey_after(GridOff, ClsBase, RKA),
        append([ [i32_const(RFw), i32_const(0), i32_store(0), block(Main)], [i32_const(SFw), i32_load(0), if(SwapCase, Tail)], RKA, Partners ], Normal),
        append(Gate, [local_get(31), if(Arm, Normal)], Act)
    ;   rekey_after(GridOff, ClsBase, RKA),
        append([ [block(Main)], RI, [local_get(2), call(15)], [local_get(14), if(RJT)], RKA, Partners ], Act) ),
    append([ [ call(14), local_tee(2),
               i32_const(3), i32_shl, global_get(6), i32_add, f64_load(0), local_tee(15),
               % the next event is past the stop time (global 35, +inf unless
               % set): time is the stop time and the event stays pending
               global_get(35), f64_gt, if([ global_get(35), global_set(9), br(2) ]),
               % every cell idle: nothing can happen again, so time is infinite
               local_get(15), f64_const(inf), f64_eq, if([ f64_const(inf), global_set(9), br(2) ]),
               local_get(15), global_set(9),
               % y = floor(i / W) as trunc((i + 1/2) / W): exact for i < 2^20
               local_get(2), f64_convert_i32_u, f64_const(0.5), f64_add, global_get(14), f64_mul,
               i32_trunc_f64_u, local_set(11),
               local_get(2), local_get(11), global_get(1), i32_mul, i32_sub, local_set(10) ],
             GA, [local_set(6), call(0), local_set(9), i32_const(0), local_set(14)], WR34,
             Act,
             [ local_get(1), i32_const(1), i32_add, local_set(1) ] ], StepPlain),
    append([RJ, [local_get(4), call(15)]], RJT),
    Exit = [ local_get(1), local_get(0), i32_ge_u, br_if(1) ],
    (   Profile == true
    ->  instrument(StepPlain, StepI), profile_record(ProfOff, Record),
        append([ [i32_const(0), global_set(5)], Exit, StepI, Record, [br(0)] ], Step)
    ;   append([ Exit, StepPlain, [br(0)] ], Step) ),
    Body = [ block([loop(Step)]), local_get(8) ].

profile_record(ProfOff, Record) :-
    prof_bins(NB), Max is NB - 1, SumOff is ProfOff + 4*NB, MaxOff is SumOff + 8,
    Record = [ global_get(5), i32_const(Max), global_get(5), i32_const(Max), i32_lt_u, select,
               i32_const(2), i32_shl, local_tee(13), local_get(13), i32_load(ProfOff),
               i32_const(1), i32_add, i32_store(ProfOff),
               i32_const(0), i32_const(0), i64_load(SumOff), global_get(5), i64_extend_i32_u,
               i64_add, i64_store(SumOff),
               global_get(5), i32_const(0), i32_load(MaxOff), i32_gt_u,
               if([ i32_const(0), global_get(5), i32_store(MaxOff) ]) ].

% Static worst case of the clock machinery per event: a fixed part (three
% class lookups; two samples, each an RNG call and a log; reading the root;
% level 1 of two updates) and a part per tree level (two update steps).
% The certificate reports the total for 2^16 cells (8 levels); levels =
% ceil(log4(cells)) for other sizes.
clock_cost(_CP, Fns, Cost) :-
    clock_cost_parts(Fns, Fixed, PerLevel),
    Cost is Fixed + 8*PerLevel.

clock_cost_parts(Fns, Fixed, PerLevel) :-
    Fns = [fn(_,_,Ln), fn(_,_,Class), fn(_,_,Sample)|_],
    maplist(instr_count, [Ln, Class, Sample], [CL, CC, CS]),
    next_cell_pieces(NPre, NLoop, NPost), maplist(instr_count, [NPre, NLoop, NPost], [CN0, CNL, CN1]),
    update_pieces(UPre, ULoop), instr_count(UPre, CU0), instr_count(ULoop, CUL),
    next_instrs(NB), length(NB, LNB),
    % next(): one step per level; two updates (i, and j if it changed): one
    % step per level each, plus the final check at the root
    Fixed is 3*CC + 2*(CS + CL + LNB) + CN0 + CN1 + 2*(CU0 + 4) + 2,
    PerLevel is CNL + 2*CUL.

clock_meta(none, null) :- !.
clock_meta(cp(_, _, Classes, _, TabBases), Meta) :-
    nb_current(rd_nv, NV), NV > 1, !,
    clock_meta0(Classes, Meta0),
    % (latest-held keys: each class's bound for each key value, and its
    % g-table base, which the runtime writes into its records)
    findall(C, ( nth0(I, Classes, Cl), nth0(I, Meta0.classes, C0), Cl = cl(Sh, _, _),
                 ( Sh =:= 1.0 -> GB = 0 ; memberchk(Sh-GB, TabBases) ),
                 (   class_key_bounds(Cl, BDs)
                 ->  ( BDs == none -> KBs = null
                     ; findall(_{alt_bound: B, dir_bounds: DBJ}, ( member(BD, BDs), class_bound(BD, B),
                                                                   ( class_dirb(cl(x, x, BD), DB), DB \== none -> DBJ = DB ; DBJ = null ) ), KBs) )
                 ),
                 C = C0.put(_{gamma_base: GB, key_bounds: KBs}) ), Cs),
    Meta = Meta0.put(_{classes: Cs, key_values: NV}).
clock_meta(cp(_, _, Classes, _, _), Meta) :- clock_meta0(Classes, Meta).
clock_meta0(Classes, Meta) :- clock_meta1(Classes, Meta0), clock_site_rows(Meta0, Meta).
clock_meta1(Classes, _{ classes: Cs, valid: true, armed_slot: AS, site_prob_ptr: SPP, site_bound: SMs }) :-
    ( nb_current(rd_site_prob, SP), SP \== none -> SPP = SP, nb_getval(rd_site, site(_, _, _, _, _, SMs0, _, _, _, _)-_), SMs is float(SMs0) ; SPP = null, SMs = 0 ),
    % delay: a state with a clock declared (rd_clock; mean auto, from
    % clock/2, is 1/(deg M_alt) like the default's attempt gap)
    % (with site reactions, site_bounds: the class's site bound for each key
    % value, the rate of its site attempts, at most site_bound)
    findall(C,
            ( member(Cl, Classes), Cl = cl(S, M, B0), class_bound(B0, B), ( number(M) -> MJ = M ; MJ = null ),
              ( M == default -> Del = false ; Del = true ),
              ( class_dirb(Cl, DB), DB \== none -> DBJ = DB ; DBJ = null ),
              C0 = _{shape: S, mean: MJ, alt_bound: B, dir_bounds: DBJ, delay: Del},
              ( class_site_bounds(Cl, SV), SV \== none -> C = C0.put(site_bounds, SV) ; C = C0 ) ), Cs),
    nb_getval(rd_armed_slot, AS).
% (with per-class site bounds, where the site rows are, for tests: row
% (class counts + n) corners + corner at offset + its index times omax
% entries of entry bytes, each an f64 rate's bound first; site_class(code)
% gives the class)
clock_site_rows(Meta0, Meta) :-
    (   nb_current(rd_site_prob, SP), SP \== none, nb_getval(rd_site_layout, sl(_, RowsOff, K1, Omax))
    ->  nb_getval(rd_site_es, ES), nb_getval(rd_site_inds, Inds), length(Inds, NI), NC is 1 << NI,
        findall(S, ( member(I, Inds), ( I == '$idle' -> S = "$idle" ; atom_string(I, S) ) ), IndsJ),
        Meta = Meta0.put(site_rows, _{ offset: RowsOff, counts: K1, corners: NC, omax: Omax, entry: ES, indicators: IndsJ })
    ;   Meta = Meta0 ).

%% ---------------------------------------------------------------------------
%% Time-dependent rates: eval_rate(e, t) (function 23) evaluates expression e
%% (1..) at t; 0 or an unknown index gives 0. exp, sin, cos (20-22) are
%% range-reduced polynomial approximations (relative error ~1e-16 for moderate
%% arguments).

eval_body(Is) :-
    nb_getval(rd_texprs, Es),
    (   Es == [] -> Is = [f64_const(0.0)]
    ;   length(Es, N), N1 is N - 1, numlist(0, N1, Ls),
        findall(B, ( member(E, Es), texpr_wasm(E, 1, C), append(C, [return], B) ), Bodies),
        % br_table index = expression index: 0 -> default (after the switch), e -> body e-1
        switch([local_get(0), br_table([N|Ls], N)], Bodies, Sw),
        append(Sw, [f64_const(0.0)], Is) ).

math_funcs([ fn(9, [f64,f64,f64,i64,i64], Exp), fn(9, [f64,f64,f64,i32,f64,f64], Sin),
             fn(9, [f64,f64,f64,i32,f64,f64], Cos) ]) :-
    exp_body(Exp), sincos_body(0, Sin), sincos_body(1, Cos).

% exp(x) = 2^k e^r, k = nearest(x / ln 2), |r| <= ln2/2; Taylor to r^13.
% locals 0 x, 1 k, 2 r, 3 p, 4 ki, 5 k1
exp_body(Is) :-
    findall(C, ( between(0, 13, N0), N is 13 - N0, fact(N, F), C is 1.0 / F ), [C13|Cs]),
    findall(I, ( member(C, Cs), member(I, [local_get(2), f64_mul, f64_const(C), f64_add]) ), Horner),
    Is0 = [ local_get(0), f64_const(709.782712893384), f64_gt, if([ f64_const(inf), return ]),
            local_get(0), f64_const(-745.2), f64_lt, if([ f64_const(0.0), return ]),
            local_get(0), f64_const(1.4426950408889634), f64_mul, f64_nearest, local_tee(1),
            f64_const(0.6931471803691238), f64_mul, local_get(0), f64_sub, f64_neg,
            local_get(1), f64_const(1.9082149292705877e-10), f64_mul, f64_sub, local_set(2),
            f64_const(C13) ],
    Tail = [ local_set(3),
             local_get(1), i64_trunc_f64_s, local_tee(4), i64_const(2), i64_div_s_bits, local_set(5),
             local_get(3),
             local_get(5), i64_const(1023), i64_add, i64_const(52), i64_shl, f64_reinterpret_i64, f64_mul,
             local_get(4), local_get(5), i64_sub, i64_const(1023), i64_add, i64_const(52), i64_shl,
             f64_reinterpret_i64, f64_mul ],
    append([Is0, Horner, Tail], Is1),
    % i64 division by 2 truncating toward zero: (k + (k >>> 63)) >> 1
    replace_div2(Is1, Is).

replace_div2([], []).
replace_div2([i64_const(2), i64_div_s_bits|T], [i64_const(63), i64_shr_u, local_get(4), i64_add, i64_const(1), i64_shr_s|T2]) :- !,
    replace_div2(T, T2).
replace_div2([X|T], [X|T2]) :- replace_div2(T, T2).

fact(0, 1) :- !.
fact(N, F) :- N1 is N - 1, fact(N1, F1), F is N * F1.

% sin (Off = 0) / cos (Off = 1): k = nearest(x * 2/pi), r = x - k pi/2 (three
% part Cody-Waite), quadrant q = (k + Off) mod 4.
% locals 0 x, 1 k, 2 r, 3 r2, 4 q, 5 s, 6 c
sincos_body(Off, Is) :-
    findall(C, ( between(1, 8, N0), N is 9 - N0, M is 2*N + 1, fact(M, F), S is (-1)**N, C is S / F ), SCs),
    findall(C, ( between(1, 9, N0), N is 10 - N0, M is 2*N, fact(M, F), S is (-1)**N, C is S / F ), CCs),
    horner(SCs, SH), horner(CCs, CH),
    append([ [ local_get(0), f64_const(0.6366197723675814), f64_mul, f64_nearest, local_set(1),
               local_get(0), local_get(1), f64_const(1.5707963267341256), f64_mul, f64_sub,
               local_get(1), f64_const(6.077100506303966e-11), f64_mul, f64_sub,
               local_get(1), f64_const(2.0222662487959506e-21), f64_mul, f64_sub, local_tee(2),
               local_get(2), f64_mul, local_set(3),
               local_get(1), i64_trunc_f64_s, i32_wrap_i64, i32_const(Off), i32_add, i32_const(3), i32_and,
               local_set(4) ],
             SH, [ local_get(3), f64_mul, f64_const(1.0), f64_add, local_get(2), f64_mul, local_set(5) ],
             CH, [ local_get(3), f64_mul, f64_const(1.0), f64_add, local_set(6) ],
             [ local_get(4), i32_eqz, if([ local_get(5), return ]),
               local_get(4), i32_const(1), i32_eq, if([ local_get(6), return ]),
               local_get(4), i32_const(2), i32_eq, if([ local_get(5), f64_neg, return ]),
               local_get(6), f64_neg ] ], Is).

% Horner over r2 (local 3) for coefficients highest first, leaving the sum
% without the constant term's final step (caller multiplies by r2 and adds 1).
horner([C|Cs], [f64_const(C)|Is]) :-
    findall(I, ( member(K, Cs), member(I, [local_get(3), f64_mul, f64_const(K), f64_add]) ), Is).

%% ---------------------------------------------------------------------------
%% Kernel switching.
%
% Two kernels simulate the Markov law exactly. The uniformized kernel offers
% every bond attempts at the global bound M; the clocked kernel with shape 1
% schedules each cell at k M_s, its own state's bound (refine_clocks), and
% thins within the cell. Both are exact at every moment, so a run may switch
% between them at any time (the clocks are resampled from the current time
% on entering the clocked kernel, which is exact because they are
% exponential).
%
% With kernel(auto) (rdc.pl passes it for constant-rate models without
% clock/2,3, together with default clocks) the module carries both: run (3)
% is the clocked kernel and run_uniform (31) the uniformized one, sharing
% the attempt function. class_load() (32) returns the sum over cells of M_s.
% The runtime measures the ratio R = cells M / sum M_s, the number of
% uniformized attempts per clocked attempt, and uses the clocked kernel while
% R is above 5 (a clocked attempt costs about five uniformized ones), with a
% factor 2 of hysteresis either way. Which kernel is faster depends on the
% configuration, which changes during a run, so it is not decided here.
%
% class_load: locals 0 cell, 1 sum
class_load_body(GridOff, cp(ClsBase, _, _, _, _), Is) :-
    grid_load(0, GridOff, G),
    append([ [ local_get(0), global_get(10), i32_ge_u, br_if(1) ], G,
             [ call(12), i32_const(5), i32_shl, f64_load(ClsBase), local_get(1), f64_add, local_set(1),
               local_get(0), i32_const(1), i32_add, local_set(0), br(0) ] ], L),
    Is = [ i32_const(0), local_set(0), f64_const(0.0), local_set(1), block([loop(L)]), local_get(1) ].

%% ---------------------------------------------------------------------------
%% Sum-tree kernel: the direct method over cells, with per-state bounds.
%
% Cell i has rate deg M_s, its state's bound (as in the clocked kernel). The
% leaves of the 4-ary tree (the event tree's layout, in the same memory) hold
% M_s, and each internal node the sum of its four children, recomputed from
% them on every update in a fixed order, so no rounding accumulates. An
% event: L = the root; the time advances by Exp(1) / (deg L); a uniform u in
% [0, L) walks down to cell i, chosen with probability M_s(i) / L; then the
% attempt is the clocked kernel's (a direction, and an outcome of rate r with
% probability r / M_s(i)). A cell whose state changed gets its new bound and
% its path recomputed. Against the clocked kernel: one exponential per event
% instead of one per rescheduled cell, and additions instead of comparisons
% of times. The law is the same: the earliest of independent exponential
% clocks is Exp(sum of rates), attained by cell i with probability rate_i
% over the sum.

% sum_next(u) -> the cell where u falls. locals 0 u, 1 n, 2 g, 3 4 5 partial
% sums, 6 child (0..3): child = [u >= s1] + [u >= s2] + [u >= s3], and u
% drops the partial sum before it (selects, no branches).
sum_next_pieces([ i32_const(0), local_set(1) ],
                [ local_get(1), i32_const(5), i32_shl, global_get(8), i32_add, local_tee(2), f64_load(8), local_set(3),
                  local_get(3), local_get(2), f64_load(16), f64_add, local_set(4),
                  local_get(4), local_get(2), f64_load(24), f64_add, local_set(5),
                  local_get(0), local_get(3), f64_ge, local_get(0), local_get(4), f64_ge, i32_add,
                  local_get(0), local_get(5), f64_ge, i32_add, local_set(6),
                  local_get(0),
                  local_get(5), local_get(4), local_get(3), f64_const(0.0),
                  local_get(6), i32_const(1), i32_ge_u, select,
                  local_get(6), i32_const(2), i32_ge_u, select,
                  local_get(6), i32_const(3), i32_ge_u, select,
                  f64_sub, local_set(0),
                  local_get(1), i32_const(2), i32_shl, i32_const(1), i32_add, local_get(6), i32_add, local_tee(1),
                  global_get(7), i32_lt_u, br_if(0) ],
                [ local_get(1), global_get(7), i32_sub ]).
sum_next_body(Is) :- sum_next_pieces(Pre, Loop, Post), append([Pre, [block([loop(Loop)])], Post], Is).

% sum_update(i): recompute the sums on cell i's path to the root.
% locals 0 i, 1 node, 2 g
sum_update_pieces([ local_get(0), global_get(7), i32_add, local_set(1) ],
                  [ local_get(1), i32_eqz, br_if(1),
                    local_get(1), i32_const(1), i32_sub, i32_const(2), i32_shr_u, local_tee(1),
                    i32_const(3), i32_shl, global_get(8), i32_add,
                    local_get(1), i32_const(5), i32_shl, global_get(8), i32_add, local_tee(2), f64_load(8),
                    local_get(2), f64_load(16), f64_add, local_get(2), f64_load(24), f64_add,
                    local_get(2), f64_load(32), f64_add, f64_store(0), br(0) ]).
sum_update_body(Is) :- sum_update_pieces(Pre, Loop), append(Pre, [block([loop(Loop)])], Is).

% leaf of the cell in local L := M_s of its state
sum_leaf(L, GridOff, ClsBase, Is) :-
    taddr(L, TA), grid_load(L, GridOff, G),
    append([TA, G, [call(12), i32_const(5), i32_shl, f64_load(ClsBase), f64_store(0)]], Is).

% the same, and the path recomputed, only if the bound changed (local 17)
% dirty_loop(+Body, -Is): after an event, Body runs for each partner site a
% bond fix-up wrote (local 31 the site), and the list is emptied; nothing
% for a model without bond fix-ups. local 13 counts down
dirty_loop(Body, Is) :-
    (   nb_current(rd_dirty_off, DO), DO \== none
    ->  DO4 is DO + 4,
        append([ [ local_get(13), i32_eqz, br_if(1),
                   local_get(13), i32_const(1), i32_sub, local_tee(13), i32_const(2), i32_shl, i32_load(DO4), local_set(31) ],
                 Body, [br(0)] ], Loop),
        Is = [ i32_const(DO), i32_load(0), local_set(13), block([loop(Loop)]),
               i32_const(DO), i32_const(0), i32_store(0) ]
    ;   Is = [] ).

sum_leaf_changed(L, GridOff, ClsBase, Is) :-
    taddr(L, TA), grid_load(L, GridOff, G),
    append([G, [call(12), i32_const(5), i32_shl, f64_load(ClsBase), local_tee(17)], TA,
            [f64_load(0), f64_ne, if(Upd)]], Is),
    append([TA, [local_get(17), f64_store(0), local_get(L), call(35)]], Upd).

% sum_init(): leaves from the grid, padding 0, then internal nodes from the
% last to the root. locals 0 i, 1 end, 2 g
sum_init_body(GridOff, cp(ClsBase, _, _, _, _), Is) :-
    sum_leaf(0, GridOff, ClsBase, Leaf), taddr(0, TA),
    append([ [ local_get(0), global_get(10), i32_ge_u, br_if(1) ], Leaf,
             [ local_get(0), i32_const(1), i32_add, local_set(0), br(0) ] ], L1),
    append([ [ local_get(0), local_get(1), i32_ge_u, br_if(1) ], TA, [ f64_const(0.0), f64_store(0),
             local_get(0), i32_const(1), i32_add, local_set(0), br(0) ] ], L2),
    L3 = [ local_get(0), i32_eqz, br_if(1),
           local_get(0), i32_const(1), i32_sub, local_tee(0), i32_const(3), i32_shl, global_get(8), i32_add,
           local_get(0), i32_const(5), i32_shl, global_get(8), i32_add, local_tee(2), f64_load(8),
           local_get(2), f64_load(16), f64_add, local_get(2), f64_load(24), f64_add,
           local_get(2), f64_load(32), f64_add, f64_store(0), br(0) ],
    Is = [ i32_const(0), local_set(0), block([loop(L1)]),
           i32_const(1), global_get(13), i32_const(1), i32_shl, i32_shl, local_set(1),
           block([loop(L2)]),
           global_get(7), local_set(0), block([loop(L3)]) ].

% run_sum(n): n events (attempts). Locals as the clocked kernel's; 16 is L.
sum_run_body(GridOff, Profile, ProfOff, DirMode, CP, Body, StepPlain) :-
    sum_run_body0(GridOff, Profile, ProfOff, DirMode, CP, Body0, StepPlain0),
    fire_calls(Body0, Body), fire_calls(StepPlain0, StepPlain).
sum_run_body0(GridOff, Profile, ProfOff, DirMode, cp(ClsBase,_,_,_,_), Body, StepPlain) :-
    neighbour_code(Nb),
    grid_load(2, GridOff, GA), grid_load(4, GridOff, GB),
    sum_leaf(2, GridOff, ClsBase, LeafI), sum_leaf(4, GridOff, ClsBase, LeafJ),
    (   DirMode == directional
    ->  Dir = [ local_get(6), local_get(9), i64_const(0xFFFFFFFF), i64_and, i32_wrap_i64,
                call(10), local_tee(3), i32_const(-1), i32_eq, br_if(0) ]
    ;   Dir = [ local_get(9), i64_const(0xFFFFFFFF), i64_and, global_get(3), i64_extend_i32_u, i64_mul,
                i64_const(32), i64_shr_u, i32_wrap_i64, local_set(3) ] ),
    dirb(3, DB3),
    % r/6: the bond and u's scale from the class's direction table, as in the
    % clocked kernel (the leaf is the attempt rate per bond, sum B / deg, so
    % the cell attempts at sum B); otherwise a uniform bond and the leaf
    % (local 16, the root, is free once the cell is drawn)
    (   nb_current(rd_dir_bits, true)
    ->  dir_weighted(ClsBase, DirW), Lam = []
    ;   DirW = Dir, Lam = [ local_get(6), call(12), i32_const(5), i32_shl, f64_load(ClsBase), local_set(15) ] ),
    append([ DirW, Nb, GB, [local_set(7)], Lam,
             [ local_get(6), local_get(7) ], DB3, [
               local_get(9), i64_const(11), i64_shr_u, f64_convert_i64_u,
               f64_const(1.1102230246251565e-16), f64_mul, local_get(15), f64_mul,
               call(1),
               if(FireIf) ] ], Main),
    % (wide cells: the words past the first stored too; a cell's bound reads
    % only word 0, so whether they changed does not matter here)
    wide_store(2, c, WSA), wide_store(4, d, WSB),
    append([ [ local_get(2), i32_const(3), i32_shl, i32_const(0), i64_load(0), i64_store(GridOff),
               local_get(4), i32_const(3), i32_shl, i32_const(0), i64_load(8), i64_store(GridOff) ], WSA, WSB,
             [ local_get(8), i32_const(1), i32_add, local_set(8),
               i32_const(0), i64_load(8), local_get(7), i64_ne, local_set(14) ] ], FireIf),
    sum_leaf_changed(31, GridOff, ClsBase, LeafPU), dirty_loop(LeafPU, Partners),
    append([ [ global_get(8), f64_load(0), local_tee(16), f64_const(0.0), f64_le,   % every cell idle
               if([ global_get(35), global_set(9), br(2) ]),
               % the next event is past the stop time (global 35): time is the
               % stop time and the event is not made (its draw is fresh)
               global_get(9), call(27), global_get(3), f64_convert_i32_u, local_get(16), f64_mul, f64_div,
               f64_add, local_tee(17), global_get(35), f64_gt, if([ global_get(35), global_set(9), br(2) ]),
               local_get(17), global_set(9),
               call(0), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(1.1102230246251565e-16), f64_mul,
               local_get(16), f64_mul, call(34), local_set(2),
               local_get(2), f64_convert_i32_u, f64_const(0.5), f64_add, global_get(14), f64_mul,
               i32_trunc_f64_u, local_set(11),
               local_get(2), local_get(11), global_get(1), i32_mul, i32_sub, local_set(10) ],
             GA, [local_set(6), call(0), local_set(9), i32_const(0), local_set(14)],
             [ block(Main) ],
             GA, [ local_get(6), i64_ne, if(LeafIU) ],
             [ local_get(14), if(LeafJU) ], Partners,
             [ local_get(1), i32_const(1), i32_add, local_set(1) ] ], StepPlain),
    _ = LeafI-LeafJ,
    sum_leaf_changed(2, GridOff, ClsBase, LeafIU), sum_leaf_changed(4, GridOff, ClsBase, LeafJU),
    Exit = [ local_get(1), local_get(0), i32_ge_u, br_if(1) ],
    (   Profile == true
    ->  instrument(StepPlain, StepI), profile_record(ProfOff, Record),
        append([ [i32_const(0), global_set(5)], Exit, StepI, Record, [br(0)] ], Step)
    ;   append([ Exit, StepPlain, [br(0)] ], Step) ),
    Body = [ block([loop(Step)]), local_get(8) ].

% Static worst case of the sum tree per event, beyond the step itself: three
% class lookups, the exponential (fast and slow paths), two RNG calls, and per
% tree level one step down and two updates; reported for 8 levels (2^16
% cells), like the clock machinery.
% The exponential's slow path may call the RNG once, ln twice and exp once.
sum_cost(ClockFns, Cost) :-
    ClockFns = [fn(_,_,Ln), fn(_,_,Class)|_],
    math_funcs([fn(_,_,Exp)|_]),
    maplist(instr_count, [Ln, Class, Exp], [CL, CC, CX]),
    next_instrs(NB), length(NB, LNB),
    exp1_body(E1), zig_slow_body(ZS), maplist(instr_count, [E1, ZS], [CE, CZ]),
    sum_next_pieces(NPre, NLoop, NPost), sum_update_pieces(UPre, ULoop),
    maplist(instr_count, [NPre, NLoop, NPost, UPre, ULoop], [CN0, CNL, CN1, CU0, CUL]),
    Cost is 3*CC + CE + CZ + 3*LNB + 2*CL + CX + CN0 + CN1 + 2*CU0 + 8*(CNL + 2*CUL).

%% ---------------------------------------------------------------------------
%% Site reactions under the direct kernel. Each cell also stores its site
%% rate, the total of its row for its state and its counts, an f64 at global
%% 36 + 8 (cells k + c), after the bonds. A leaf adds it; refresh(c) restores
%% it for c and each neighbour, whose counts may have changed; direct_init
%% sets it for every cell; and run_direct, past the k bonds, takes a site
%% event, walking the row.
site_addr(C, [global_get(36), global_get(10), global_get(3), i32_mul, local_get(C), i32_add,
              i32_const(3), i32_shl, i32_add]).
site_direct_fns(GridOff, [fn(3, [i32], RowBody), fn(12, [i32], StoreBody)]) :-
    nb_getval(rd_site_layout, sl(_, RowsOff, K1, Omax)),
    nb_getval(rd_world_degree, Deg), Deg1 is Deg - 1, nb_getval(rd_site_es, ES), O16 is Omax * ES,
    % site_row(c) -> the byte offset of c's row (locals 0 c, 1 count)
    findall(Is, ( between(0, Deg1, D),
                  Is = [ local_get(1), local_get(0), i32_const(D), call(38), i32_const(3), i32_shl,
                         i64_load(GridOff), call(site_fn(inc)), i32_add,
                         local_set(1) ] ), Iss),
    append(Iss, Count),
    append([ [ i32_const(0), local_set(1) ], Count,
             [ local_get(0), i32_const(3), i32_shl, i64_load(GridOff), call(site_fn(class)), i32_const(K1), i32_mul,
               local_get(1), i32_add, i32_const(O16), i32_mul ] ], RowBody),
    % site_store(c): c's site rate := its row's total (locals 0 c, 1 row)
    site_addr(0, SA),
    findall([local_get(1), f64_load(O), f64_add], ( between(1, Omax, E), O is RowsOff + ES * (E - 1) ), Adds0),
    append(Adds0, Adds),
    append([ SA, [ local_get(0), call(43), local_set(1), f64_const(0.0) ], Adds, [ f64_store(0) ] ], StoreBody).

%% A spike of the site reactions' spike basis: sweep(scratch, _) applies their
%% coefficients to every cell at once on the old board. For each cell, its
%% row of coefficients (state and counts, as a site attempt finds them) and
%% their total S: with S = inf the cell changes to its first outcome with an
%% infinite coefficient; otherwise with probability 1 - exp(-S), to an
%% outcome chosen in proportion to its coefficient. The new
%% states go to scratch (8 bytes a cell, from the runtime), then back to the
%% grid. Returns the number of cells that changed. Locals: 0 scratch, 1 w,
%% 2 cell, 3 direction, 4 neighbour, 5 shear, 6 count, 7 row, 8 total, 9 u,
%% 10 x, 11 y, 12 13 scratch, 14 the new state.
sweep_body(GridOff, Body) :-
    nb_getval(rd_sweep_layout, sl(_, RowsOff, K1, Omax)),
    nb_getval(rd_world_degree, Deg), Deg1 is Deg - 1, O16 is Omax * 16,
    neighbour_code(NbIs),
    findall(Is, ( between(0, Deg1, D),
                  append([ [ i32_const(D), local_set(3) ], NbIs,
                           [ local_get(6), local_get(4), i32_const(3), i32_shl, i64_load(GridOff),
                             call(site_fn(inc)), i32_add, local_set(6) ] ], Is) ), Iss),
    append(Iss, Count),
    findall([local_get(7), f64_load(O), f64_add], ( between(1, Omax, E), O is RowsOff + 16 * (E - 1) ), Adds0),
    append(Adds0, Adds),
    findall(E, ( between(1, Omax, E1), O is RowsOff + 16 * (E1 - 1), O8 is O + 8,
                 E = [ local_get(9), local_get(7), f64_load(O), f64_sub, local_tee(9), f64_const(0.0), f64_lt,
                       if([ local_get(7), i64_load(O8), local_set(14), br(1) ]) ] ), Walks),
    append(Walks, Walk),
    site_corner(2, Corner),
    Uniform = [ call(0), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(1.1102230246251565e-16), f64_mul ],
    % (an outcome's open fields copied from the old state, still on the grid)
    (   nb_current(rd_site_classes, sc(_, _, _, Cps, _)), Cps \== []
    ->  SweepCopy = [ local_get(14), local_get(2), i32_const(3), i32_shl, i64_load(GridOff), call(site_fn(copy)), local_set(14) ]
    ;   SweepCopy = [] ),
    append([ Uniform, [ local_get(8), f64_mul, local_set(9), block(Walk) ] ], Choose),
    append([ Uniform, [ f64_const(1.0), f64_const(0.0), local_get(8), f64_sub, call(20), f64_sub,
                        f64_lt, if(Choose) ] ], Maybe),
    findall(E, ( between(1, Omax, E1), O is RowsOff + 16 * (E1 - 1), O8 is O + 8,
                 E = [ local_get(7), f64_load(O), f64_const(inf), f64_eq,
                       if([ local_get(7), i64_load(O8), local_set(14), br(1) ]) ] ), Sures),
    append(Sures, Sure),
    append([ [ local_get(2), global_get(10), i32_ge_u, br_if(1),
               local_get(2), global_get(1), i32_rem_u, local_set(10),
               local_get(2), global_get(1), i32_div_u, local_set(11),
               i32_const(0), local_set(6) ], Count,
             [ local_get(2), i32_const(3), i32_shl, i64_load(GridOff), local_tee(14),
               call(site_fn(class)), i32_const(K1), i32_mul, local_get(6), i32_add ], Corner, [ i32_const(O16), i32_mul, local_set(7),
               f64_const(0.0) ], Adds,
             [ local_tee(8), f64_const(0.0), f64_gt,
               if([ local_get(8), f64_const(inf), f64_eq, if([block(Sure)], Maybe) ])
             ], SweepCopy, [
               local_get(0), local_get(2), i32_const(3), i32_shl, i32_add, local_get(14), i64_store(0),
               local_get(2), i32_const(1), i32_add, local_set(2), br(0) ] ], Pass),
    % (bit 63 of a new state: it processed a key, releasing the site's latches)
    (   nb_current(rd_site_inds, SInds), member(SI, SInds), SI \== '$idle'
    ->  nb_getval(rd_kappa_slot, KS),
        KA = [i32_const(KS), i32_load(0), local_get(2), i32_const(2), i32_shl, i32_add],
        unlatch_store(KA, RelK),
        append([RelK, [local_get(14), i64_const(0x7FFFFFFFFFFFFFFF), i64_and, local_set(14)]], Rel),
        Unl = [local_get(14), i64_const(0), i64_lt_s, if(Rel)]
    ;   Unl = [] ),
    append([ [ local_get(2), global_get(10), i32_ge_u, br_if(1),
               local_get(0), local_get(2), i32_const(3), i32_shl, i32_add, i64_load(0), local_set(14) ], Unl,
             [ local_get(14),
               local_get(2), i32_const(3), i32_shl, i64_load(GridOff), i64_ne,
             if([ local_get(8), f64_const(1.0), f64_add, local_set(8) ]),
             local_get(2), i32_const(3), i32_shl, local_get(14), i64_store(GridOff),
             local_get(2), i32_const(1), i32_add, local_set(2), br(0) ] ], Copy),
    Body = [ i32_const(0), local_set(2), block([loop(Pass)]),
             f64_const(0.0), local_set(8), i32_const(0), local_set(2), block([loop(Copy)]),
             local_get(8) ].

%% Direct kernel: the direct method over cells, with exact rates.
%
% As the sum-tree kernel, but a leaf holds the cell's actual rate h_i, the sum
% over its bonds of the pair's total rate (pair_total, function 37, adds the
% row totals of the units that match the pair). Every draw fires: the cell is
% chosen with probability h_i / L, then a bond with probability total / h_i,
% then an outcome with probability rate / total (the attempt function with
% u below the pair's total). An event changes up to two cells, and with them
% the totals of their bonds, in both directions, and the leaves of those
% cells and their neighbours (refresh, function 40): 2k pair totals per
% changed cell. Isotropic models only (dir/3 would weight the bonds).

% nbr(i, d) -> the neighbour of cell i in direction d (neighbour_code, with
% its locals: 3 d, 4 result, 5 shear, 10 x, 11 y, 12 dbase, 13 scratch)
nbr_body(Is) :-
    neighbour_code(Nb),
    append([ [ local_get(1), local_set(3),
               local_get(0), f64_convert_i32_u, f64_const(0.5), f64_add, global_get(14), f64_mul,
               i32_trunc_f64_u, local_set(11),
               local_get(0), local_get(11), global_get(1), i32_mul, i32_sub, local_set(10) ],
             Nb, [ local_get(4) ] ], Is).

% Bond totals are stored: bond(c, d) = pair_total(x_c, x_nbr(c,d)), an f64 at
% global 36 + 8 (c k + d), after the tree's leaves (direct_init sets global
% 36). A leaf is the sum of its cell's k bonds, recomputed from them.
bond_addr(C, D, [local_get(C), global_get(3), i32_mul, local_get(D), i32_add, i32_const(3), i32_shl,
                 global_get(36), i32_add]).

% leaf_sum(c) -> sum of c's bond totals. locals 0 c, 1 d, 2 sum
leaf_sum_body(Is) :-
    bond_addr(0, 1, BA),
    ( nb_getval(rd_site_layout, sl(_, _, _, _)) -> site_addr(0, SA), append([SA, [f64_load(0), f64_add]], Site) ; Site = [] ),
    append([ [ f64_const(0.0), local_set(2), i32_const(0), local_set(1),
               block([loop(L)]), local_get(2) ], Site ], Is),
    append([ [ local_get(1), global_get(3), i32_ge_u, br_if(1), local_get(2) ], BA,
             [ f64_load(0), f64_add, local_set(2), local_get(1), i32_const(1), i32_add, local_set(1), br(0) ] ], L).

% set_leaf(c): leaf c := leaf_sum(c), and its path
set_leaf(C, Is) :- taddr(C, TA), append([TA, [local_get(C), call(39), f64_store(0), local_get(C), call(35)]], Is).

% refresh(c), after c's state changed: c's own bonds; for each neighbour n,
% its bonds that lead to c (found by nbr, so any world works) and its leaf;
% then c's leaf. locals 0 c, 1 d, 2 n, 3 e
refresh_body(GridOff, Is) :-
    bond_addr(0, 1, BC), bond_addr(2, 3, BN),
    grid_load(0, GridOff, GC), grid_load(2, GridOff, GN),
    set_leaf(2, SLN0), set_leaf(0, SLC0),
    (   nb_getval(rd_site_layout, sl(_, _, _, _))
    ->  SLN = [local_get(2), call(44) | SLN0], SLC = [local_get(0), call(44) | SLC0]
    ;   SLN = SLN0, SLC = SLC0 ),
    append([ [ local_get(3), global_get(3), i32_ge_u, br_if(1),
               local_get(2), local_get(3), call(38), local_get(0), i32_eq ],
             [ if(Back) ],
             [ local_get(3), i32_const(1), i32_add, local_set(3), br(0) ] ], Inner),
    dirb(3, DB3), dirb(1, DB1),
    wide_cells_at(2, 0, XNC), wide_cells_at(0, 2, XCN),
    append([BN, XNC, GN, GC, DB3, [call(37), f64_store(0)]], Back),
    append([ [ local_get(1), global_get(3), i32_ge_u, br_if(1),
               local_get(0), local_get(1), call(38), local_set(2) ],
             BC, XCN, GC, GN, DB1, [ call(37), f64_store(0),
               i32_const(0), local_set(3), block([loop(Inner)]) ], SLN,
             [ local_get(1), i32_const(1), i32_add, local_set(1), br(0) ] ], Outer),
    append([ [ i32_const(0), local_set(1), block([loop(Outer)]) ], SLC ], Is).

% direct_init(): bond base, every bond and leaf, padding 0, internal nodes.
% locals 0 i, 1 end, 2 g, 3 d, 4 n
direct_init_body(GridOff, Is) :-
    taddr(0, TA), bond_addr(0, 3, BA), grid_load(0, GridOff, GI), grid_load(4, GridOff, GN), dirb(3, DB3),
    wide_cells_at(0, 4, X04),
    append([ [ local_get(3), global_get(3), i32_ge_u, br_if(1),
               local_get(0), local_get(3), call(38), local_set(4) ], BA, X04, GI, GN, DB3,
             [ call(37), f64_store(0), local_get(3), i32_const(1), i32_add, local_set(3), br(0) ] ], LB),
    ( nb_getval(rd_site_layout, sl(_, _, _, _)) -> SiteInit = [local_get(0), call(44)] ; SiteInit = [] ),
    append([ [ local_get(0), global_get(10), i32_ge_u, br_if(1),
               i32_const(0), local_set(3), block([loop(LB)]) ], SiteInit, TA,
             [ local_get(0), call(39), f64_store(0), local_get(0), i32_const(1), i32_add, local_set(0), br(0) ] ], L1),
    append([ [ local_get(0), local_get(1), i32_ge_u, br_if(1) ], TA, [ f64_const(0.0), f64_store(0),
             local_get(0), i32_const(1), i32_add, local_set(0), br(0) ] ], L2),
    L3 = [ local_get(0), i32_eqz, br_if(1),
           local_get(0), i32_const(1), i32_sub, local_tee(0), i32_const(3), i32_shl, global_get(8), i32_add,
           local_get(0), i32_const(5), i32_shl, global_get(8), i32_add, local_tee(2), f64_load(8),
           local_get(2), f64_load(16), f64_add, local_get(2), f64_load(24), f64_add,
           local_get(2), f64_load(32), f64_add, f64_store(0), br(0) ],
    Is = [ % bonds after the leaves: global 6 + 8 * 4^levels
           i32_const(8), global_get(13), i32_const(1), i32_shl, i32_shl, global_get(6), i32_add, global_set(36),
           i32_const(0), local_set(0), block([loop(L1)]),
           i32_const(1), global_get(13), i32_const(1), i32_shl, i32_shl, local_set(1),
           block([loop(L2)]),
           global_get(7), local_set(0), block([loop(L3)]) ].

% run_direct(n): n events. locals as the clocked kernel's, and 15 u (within
% the cell), 16 L, 17 scratch, 18 the bond's total
direct_run_body(GridOff, Body, StepPlain) :-
    direct_run_body0(GridOff, Body0, StepPlain0),
    fire_calls(Body0, Body), fire_calls(StepPlain0, StepPlain).
direct_run_body0(GridOff, Body, StepPlain) :-
    grid_load(2, GridOff, GA), grid_load(4, GridOff, GB), taddr(2, TI), bond_addr(2, 3, BA),
    dirb(3, DB3),
    % (wide cells: a change in a word past the first changes the pair totals
    % too: run locals 34 and 35)
    wide_flags(WFlags, WStore, WJ), wide_or(34, WI), wide_reset(34, WR34),
    append([ WFlags,
             [ local_get(2), i32_const(3), i32_shl, i32_const(0), i64_load(0), i64_store(GridOff),
               local_get(4), i32_const(3), i32_shl, i32_const(0), i64_load(8), i64_store(GridOff) ], WStore,
             [ local_get(8), i32_const(1), i32_add, local_set(8),
               i32_const(0), i64_load(8), local_get(7), i64_ne ], WJ, [ local_set(14) ] ], Fire),
    (   nb_getval(rd_site_layout, sl(_, RowsOff, _, Omax))
    ->  nb_getval(rd_site_es, ES),
        findall(E, ( between(1, Omax, E1), O is RowsOff + ES * (E1 - 1), O8 is O + 8,
                     (   nb_getval(rd_site_long, false)
                     ->  site_word(O8, GridOff, Word),
                         site_checked(Word,
                                      {GridOff}/[L, W]>>append([[local_get(2), i32_const(3), i32_shl], L,
                                                                [i64_store(GridOff), local_get(8), i32_const(1), i32_add, local_set(8)]], W),
                                      Store)
                     ;   site_long_write(O, 2, [local_get(8), i32_const(1), i32_add, local_set(8)], Store) ),
                     append(Store, [br(1)], Then),
                     E = [ local_get(15), local_get(12), f64_load(O), f64_sub, local_tee(15), f64_const(0.0), f64_lt,
                           if(Then) ] ), Walks),
        append(Walks, Walk),
        PastBonds = [ local_get(3), global_get(3), i32_ge_u,
                      if([ local_get(2), call(43), local_set(12), block(Walk), br(2) ]) ]
    ;   PastBonds = [ local_get(3), global_get(3), i32_ge_u, br_if(1) ] ),
    append([ PastBonds, BA,           % rounding: no bond
             [ f64_load(0), local_tee(18), local_get(15), f64_gt,
               if(Chosen),
               local_get(15), local_get(18), f64_sub, local_set(15),
               local_get(3), i32_const(1), i32_add, local_set(3), br(0) ] ], Bonds),
    append([ [ local_get(2), local_get(3), call(38), local_set(4) ], GB,
             [ local_set(7), local_get(6), local_get(7) ], DB3, [ local_get(15), call(1), if(Fire), br(2) ] ], Chosen),
    dirty_loop([local_get(31), call(40)], Partners),
    append([ [ global_get(8), f64_load(0), local_tee(16), f64_const(0.0), f64_le,   % nothing can happen
               if([ global_get(35), global_set(9), br(2) ]),
               global_get(9), call(27), local_get(16), f64_div, f64_add,
               local_tee(17), global_get(35), f64_gt, if([ global_get(35), global_set(9), br(2) ]),
               local_get(17), global_set(9),
               call(0), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(1.1102230246251565e-16), f64_mul,
               local_get(16), f64_mul, call(34), local_set(2) ],
             GA, [ local_set(6),
                   call(0), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(1.1102230246251565e-16), f64_mul ],
             TI, [ f64_load(0), f64_mul, local_set(15),
                   i32_const(0), local_set(14), i32_const(0), local_set(3) ], WR34,
                 [ block([loop(Bonds)]) ],
             GA, [ local_get(6), i64_ne ], WI, [ if([local_get(2), call(40)]),
                   local_get(14), if([local_get(4), call(40)]) ], Partners,
                 [ local_get(1), i32_const(1), i32_add, local_set(1) ] ], StepPlain),
    Exit = [ local_get(1), local_get(0), i32_ge_u, br_if(1) ],
    append([ Exit, StepPlain, [br(0)] ], Step),
    Body = [ block([loop(Step)]), local_get(8) ].

% Static worst case per event beyond the step: the exponential, two RNG
% calls, the walk down (8 levels), the bond loop (k), one neighbour, and two
% refreshes, each k times (a neighbour, two pair totals at most k times k
% neighbours and k pair totals, a leaf sum and a path of 8 levels) plus a
% leaf sum and a path.
direct_cost(ClockFns, PairTotal, Nbr, LeafSum, Refresh, Cost) :-
    ClockFns = [fn(_,_,Ln)|_], math_funcs([fn(_,_,Exp)|_]),
    nb_getval(rd_world_degree, K),
    maplist(instr_count, [Ln, Exp, PairTotal, Nbr, LeafSum, Refresh], [CL, CX, CP, CN, CS, CF]),
    next_instrs(NB), length(NB, LNB),
    exp1_body(E1), zig_slow_body(ZS), maplist(instr_count, [E1, ZS], [CE, CZ]),
    sum_next_pieces(NPre, NLoop, NPost), sum_update_pieces(UPre, ULoop),
    maplist(instr_count, [NPre, NLoop, NPost, UPre, ULoop], [CN0, CNL, CN1, CU0, CUL]),
    Path is CU0 + 8*CUL, Leaf is K*CS + Path,
    Ref is CF + K*(CN + CP + K*(CN + CP) + Leaf) + Leaf,
    Cost0 is CE + CZ + 3*LNB + 2*CL + CX + CN0 + CN1 + 8*CNL + CN + 2*Ref,
    % site reactions: each refresh stores k + 1 site rates (a row each: k
    % neighbours), and a site event finds its row and walks it
    (   nb_getval(rd_site_layout, sl(_, _, _, Omax)), site_direct_fns(0, [fn(_, _, RB), fn(_, _, SB)])
    ->  maplist(instr_count, [RB, SB], [CRB, CSB]), Row is CRB + K*CN,
        Cost is Cost0 + 2*(K + 1)*(CSB + Row) + Row + 12*Omax
    ;   Cost = Cost0 ).

%% ---------------------------------------------------------------------------
%% Per-state default clock rates.
%
transpose_lists([], []) :- !.
transpose_lists([[]|_], []) :- !.
transpose_lists(Ls, [Hs|Ts]) :- maplist([[H|T], H, T]>>true, Ls, Hs, Rs), transpose_lists(Rs, Ts).

% A cell's default clock mean is 1/(k * M_s), where M_s bounds its total
% outgoing hazard; any valid bound gives the same law for shape 1, but a loose
% one wastes events. M_s is computed per state, not per top-level alternative:
% for each alternative, the bits read by the clock clauses and by the A side
% of every rule unit are enumerated (bounded), and
%   M_s = max over B-alternatives of the sum over units of the largest row
%         total consistent with s.
% Classes become cl(Shape, Mean | default, M_s). States with M_s = 0 never act
% as A and are never scheduled. Over budget, the alternative keeps its
% per-alternative bound.

refine_clocks(none, _, _, _, _, _, none) :- !.
refine_clocks(clocks(Alts, Classes, Tables), Dispatch, Groups, TagW, NA, AltBounds,
              clocks(Alts1, Classes1, Tables)) :-
    GroupMaxes = [],
    NA1 is NA - 1,
    % (site reactions under the clocked kernel: each site class's bound per
    % key value, by alternative, for the classes' site bounds)
    nb_getval(rd_nv, NV0), site_alts(NV0, SiteAlts), nb_setval(rd_site_alts, SiteAlts),
    findall(ACls, ( between(0, NA1, AI),
                    nth0(AI, Alts, alt(OC, OIds)),
                    alt_group_indices(Dispatch, TagW, NA, AI, GIs),
                    % (an alternative's classes depend only on these inputs: they
                    % are looked up in the compile cache, lib/rd_cache.pl)
                    findall(G, ( member(GI, GIs), nth0(GI, Groups, G) ), AGs),
                    nb_getval(rd_dir_tagw, DTW), ( nb_current(rd_dir_bits, DBs) -> true ; DBs = false ),
                    nb_getval(rd_clock_degree, CDg),
                    % (latest-held keys: the bounds per key value too)
                    % (of the alternatives' bounds only this one's: refine_alt
                    % reads no other, and an edit that changes another's
                    % bound leaves this entry; and whether there are units of
                    % code, which caps a key's bound by the alternative's)
                    nb_getval(rd_nv, NV), nb_getval(rd_alt_bounds_v, ABV0),
                    ( ABV0 == none -> ABV = none ; nth0(AI, ABV0, ABV) ),
                    nth0(AI, AltBounds, AB), ( nb_getval(rd_code_regs, regs(_, _, _)) -> CR = code ; CR = none ),
                    % (and the alternative's site classes, if any)
                    site_alt_info(AI, SInfo), ( SInfo == none -> KVKey = NV-ABV ; KVKey = NV-ABV-SInfo ),
                    cached(refine(AI, OC, OIds, Classes, GIs, AGs, AB-CR, DTW, DBs, CDg, KVKey),
                           refine_alt(AI, OC, OIds, Classes, GIs, Groups, GroupMaxes, AltBounds, ACls), ACls) ), PerAlt),
    % (each alternative gives its distinct classes, in order of first
    % occurrence, and each key's index among them: the classes of every key
    % as terms would be the largest structure of the compile)
    findall(Cl, ( member(at(_, D, _), PerAlt), member(Cl, D) ), All0),
    list_to_set(All0, Classes1),
    % (each class's index from an assoc, not a search of the list)
    findall(Cl-I, nth0(I, Classes1, Cl), CIs0), keysort(CIs0, CIs1), first_per_key(CIs1, CIs), list_to_assoc(CIs, ClIx),
    maplist(alt_class_ids(ClIx), PerAlt, Alts1).

alt_class_ids(ClIx, at(Comps, D, LIs), alt(Comps, Ids)) :-
    maplist(class_id(ClIx), D, GD), GDT =.. [g|GD], maplist(global_id(GDT), LIs, Ids).
class_id(ClIx, V, I) :- get_assoc(V, ClIx, I).
global_id(GDT, L, I) :- L1 is L + 1, arg(L1, GDT, I).

% the distinct classes of a list of keys' classes, in order of first
% occurrence, and each key's index among them
vals_compact(Vals, D, LIs) :- empty_assoc(A), vals_compact(Vals, A, 0, [], DR, LIs), reverse(DR, D).
vals_compact([], _, _, DR, DR, []).
vals_compact([V|Vs], A0, N0, DR0, DR, [I|Is]) :-
    (   get_assoc(V, A0, I) -> A1 = A0, N1 = N0, DR1 = DR0
    ;   I = N0, put_assoc(V, A0, I, A1), N1 is N0 + 1, DR1 = [V|DR0] ),
    vals_compact(Vs, A1, N1, DR1, DR, Is).
first_per_key([], []).
first_per_key([K-V|T], [K-V|Out]) :- skip_key(T, K, T1), first_per_key(T1, Out).
skip_key([K2-_|T], K, T1) :- K2 == K, !, skip_key(T, K, T1).
skip_key(T, _, T).

alt_group_indices(none, _, _, _, [0]) :- !.
alt_group_indices(a(_, Labels), _, _, AI, [G]) :- !, nth0(AI, Labels, G).
alt_group_indices(ab(TagW, Labels), _, NA, AI, GIs) :- !,
    NA1 is NA - 1,
    findall(G, ( between(0, NA1, TB), I is (AI << TagW) \/ TB, nth0(I, Labels, G) ), GIs0),
    sort(GIs0, GIs).

% Per unit (unit_amax_on, below): A tests, its A-side components, and a
% table from the A-part index to the largest row total.
max_by_key([], []).
max_by_key([K-V|T], Out) :-
    ( T = [K2-V2|T2], K2 == K -> V3 is max(V, V2), max_by_key([K-V3|T2], Out) ; Out = [K-V|Out1], max_by_key(T, Out1) ).

um_contrib(um(MA, VA, ACs, Tab), A, C) :-
    (   A /\ MA =:= VA, a_index_of_word(ACs, A, 0, I), tab_get(Tab, I, C0) -> C = C0 ; C = 0.0 ).

% the A-part tuple of a word as one index (mixed radix over the components'
% effective radices, as a_index_of_key), or fail if a value is out of range
a_index_of_word([], _, I, I).
a_index_of_word([ac(O, Mask, R, CT, M)|Cs], A, I0, I) :-
    V is (A >> O) /\ Mask, V < R,
    ( CT == id -> X = V ; V1 is V + 1, arg(V1, CT, X) ),
    I1 is I0 + X * M,
    a_index_of_word(Cs, A, I1, I).

% a table of the largest row totals by A-part index: an array term (0.0
% where no row has that index) when small, else an assoc
tab_get(arr(T), I, C) :- I1 is I + 1, arg(I1, T, C).
tab_get(assoc(A), I, C) :- ( get_assoc(I, A, C0) -> C = C0 ; C = 0.0 ).

refine_alt(AI, OC, OIds, Classes, GIs, Groups, _GroupMaxes, AltBounds, at(Comps, D, LIs)) :-
    nb_getval(rd_dir_tagw, TagW), TM is (1 << TagW) - 1, NotTM is \TM,
    findall(r(O,W,kc(R)), member(k(a,O,W,R,_), OC), R1),
    % (a wide state's class reads word 0 alone, as every per-cell table
    % does: the bound of a class is then the largest over the other words)
    ( nb_getval(rd_words, 1) -> WEnd = inf ; WEnd = 64 ),
    findall(r(O,W,K), ( member(G, GIs), nth0(G, Groups, Us), member(u(t(MA,_,_,_),Cs,_,_,_,_), Us),
                        (   member(k(a,O,W,R,_,M), Cs), ( M == id -> K = kc(R) ; K = test )
                        ;   M1 is MA /\ NotTM, rd_dir:mask_runs(M1, Runs), member(O-W, Runs), K = test ),
                        ( WEnd == inf -> true ; O + W =< WEnd ) ), R2),
    % the clock clauses' ranges always; rule ranges narrowest first, within budget
    % (site reactions: the ranges of the alternative's site classes before
    % them, so that a class's site bound tells its states apart, as fixed
    % rock from a fixed sky that a site reaction turns to day)
    rd_dir:coalesce_ranges(R1, _),
    msort(R2, R2s), predsort([O, r(_,W1,_), r(_,W2,_)]>>(compare(O0, W1-x, W2-y), (O0 == (=) -> O = (<) ; O = O0)), R2s, R2w0),
    site_alt_info(AI, SInfo),
    (   SInfo = sa(_, SRs0, _)
    ->  include({WEnd}/[r(O3,W3,_)]>>( WEnd == inf -> true ; O3 + W3 =< WEnd ), SRs0, SRs), append(SRs, R2w0, R2w)
    ;   R2w = R2w0 ),
    choose_ranges(R2w, R1, Chosen),
    rd_dir:coalesce_ranges(Chosen, Comps0),
    foldl([k(_,_,_,R,_),P0,P1]>>(P1 is P0*R), Comps0, 1, Size),
    % (latest-held keys: an alternative some unit of which reads key
    % indicators is bounded for each key value as well, KVs)
    nb_getval(rd_nv, NV),
    (   NV > 1, \+ \+ ( member(G0, GIs), nth0(G0, Groups, Us0), member(U0, Us0), key_reading_unit(U0) )
    ->  NV1 is NV - 1, numlist(0, NV1, KVs)
    ;   KVs = [] ),
    (   Size =< 65536, Comps0 \== []
    ->  Comps = Comps0, S1 is Size - 1,
        % (the units' tables and the families' are kept by hashes of their
        % contents, and those made without a key value serve every value:
        % only the units that read key indicators differ)
        empty_assoc(UA0), alt_tables(Comps, AI, GIs, Groups, none, st(UA0, []), St1, BT, DTs, Base),
        kv_alt_tables(KVs, Comps, AI, GIs, Groups, Base, St1, KTs),
        % (the tables leave much garbage, and the classes of every key are
        % collected next: without a collection here the global stack grows
        % past 320 MB on Pipeline with hit points, and past the browser's
        % memory)
        garbage_collect,
        OIdT =.. [ids|OIds], ClassT =.. [classes|Classes],
        % (with units of code, whose bound does not depend on a's fields,
        % each key's bound is capped by its alternative's)
        ( nb_getval(rd_code_regs, regs(_, _, _)) -> nth0(AI, AltBounds, Cap), nb_setval(rd_key_cap, Cap) ; nb_setval(rd_key_cap, none) ),
        (   KVs \== [], nb_getval(rd_code_regs, regs(_, _, _))
        ->  nb_getval(rd_alt_bounds_v, ABV), nth0(AI, ABV, CapsV)
        ;   findall(none, member(_, KVs), CapsV) ),
        empty_assoc(VA),
        site_projection(SInfo, Comps, SiteP), nb_setval(rd_site_proj, SiteP),
        key_classes(0, S1, Comps, AI, OC, OIdT, ClassT, BT-KTs, DTs-CapsV, VA, 0, [], DR, LIs), reverse(DR, D)
    ;   Comps = OC, nth0(AI, AltBounds, B),
        alt_class_bound(GIs, Groups, B, BD1),
        (   KVs == [] -> BDK = BD1
        ;   nb_getval(rd_alt_bounds_v, ABV), nth0(AI, ABV, BsV),
            findall(BDv, ( member(V, KVs), nth0(V, BsV, Bv),
                           setup_call_cleanup(nb_setval(rd_kv, V), alt_class_bound(GIs, Groups, Bv, BDv), nb_setval(rd_kv, none)) ), BDs),
            BDK = kv(BD1, BDs) ),
        % (site reactions: the largest site bound of the alternative's)
        (   SInfo = sa(_, _, SEs) -> site_vec_max(SEs, SV), BDK1 = sb(BDK, SV) ; BDK1 = BDK ),
        findall(cl(Sh, Mn, BDK1), ( member(Id, OIds), nth0(Id, Classes, cl(Sh, Mn, _)) ), Vals),
        vals_compact(Vals, D, LIs) ).

% an alternative's class bound when its keys are not enumerated: B, or
% with r/6 B-DirectionBounds (each direction's groups' bound, capped by B)
alt_class_bound(GIs, Groups, B, BD1) :-
    (   nb_current(rd_dir_bits, true)
    ->  nb_getval(rd_clock_degree, K), K1 is K - 1,
        findall(BD, ( between(0, K1, D),
                      findall(S, ( member(G, GIs), nth0(G, Groups, Us), units_for_dir(D, Us, UsD),
                                   group_bound_cg(UsD, S) ), Ss),
                      max_list([0.0|Ss], BD0), BD is float(min(BD0, B)) ), DB),
        BD1 = B-DB
    ;   BD1 = B ).

% a unit whose rates read key or idle indicators (latest-held keys): a
% table unit with such outcomes, or a unit of code with a bound per key
% value (its leaf table bv)
key_reading_unit(U) :- keyed_unit(U), !.
key_reading_unit(u(_, [], 1, code(cspec(_, _, Leaves, _), _), _, _)) :-
    ( memberchk(leaf(bv, _, _), Leaves) -> true ; memberchk(leaf(bv, _, _, _), Leaves) ).

% each key's class, cl(Shape, Mean, Bound) (with r/6, Bound-DirectionBounds),
% numbered in order of first occurrence (DR, newest first) as the keys are
% visited in order
% (latest-held keys: KTs holds the tables for each key value, BT-DTs for
% each, and CapsV each value's cap, and the class's bound is kv(BndD,
% [BndD for each key value]))
key_classes(Key, S1, _, _, _, _, _, _, _, _, _, DR, DR, []) :- Key > S1, !.
key_classes(Key, S1, Comps, AI, OC, OIdT, ClassT, BT-KTs, DTs-CapsV, VA0, N0, DR0, DR, [I|Is]) :-
    rd_dir:key_word(Comps, Key, 0, A0), A is A0 \/ AI,
    old_class_t(OC, OIdT, A, ClassT, Sh, Mn),
    nb_getval(rd_key_cap, Cap),
    key_bound(BT, DTs, Key, Cap, BndD0),
    (   KTs == [] -> BndD = BndD0
    ;   kv_key_bounds(KTs, CapsV, Key, BDs),
        BndD = kv(BndD0, BDs) ),
    nb_getval(rd_site_proj, SiteP),
    (   SiteP == none -> V = cl(Sh, Mn, BndD)
    ;   site_vec_at(SiteP, A, SV), V = cl(Sh, Mn, sb(BndD, SV)) ),
    (   get_assoc(V, VA0, I) -> VA1 = VA0, N1 = N0, DR1 = DR0
    ;   I = N0, put_assoc(V, VA0, I, VA1), N1 is N0 + 1, DR1 = [V|DR0] ),
    Key1 is Key + 1,
    key_classes(Key1, S1, Comps, AI, OC, OIdT, ClassT, BT-KTs, DTs-CapsV, VA1, N1, DR1, DR, Is).

% (plain loops: a lambda is copied at every call, and these run for every
% key of every alternative and each key value)
kv_key_bounds([], [], _, []).
kv_key_bounds([BTv-DTsv|KTs], [CapV|CapsV], Key, [BDv|BDs]) :-
    key_bound(BTv, DTsv, Key, CapV, BDv), kv_key_bounds(KTs, CapsV, Key, BDs).
cap_list([], _, []).
cap_list([X|Xs], Cap, [Y|Ys]) :- Y is min(X, Cap), cap_list(Xs, Cap, Ys).

% a key's bound from its family tables, capped by Cap (none: no cap), with
% r/6 Bound-DirectionBounds
key_bound(BT, DTs, Key, Cap, BndD) :-
    ft_value(BT, Key, Bnd0),
    ( DTs == none -> DB0 = none ; ft_values(DTs, Key, DB0) ),
    (   Cap == none -> Bnd = Bnd0, DB = DB0
    ;   Bnd is min(Bnd0, Cap), ( DB0 == none -> DB = none ; cap_list(DB0, Cap, DB) ) ),
    ( DB == none -> BndD = Bnd ; BndD = Bnd-DB ).

% the sum of the units' largest row totals consistent with A (a plain
% predicate: it runs for every key of every alternative)
ums_sum([], _, S, S).
ums_sum([UM|UMs], A, S0, S) :- um_contrib(UM, A, C), S1 is S0 + C, ums_sum(UMs, A, S1, S).

% The family tables of an alternative's groups and of each direction's
% (a predicate of its own, so that the units' tables are garbage once it
% returns and the keys are enumerated with only the families' tables alive).
% A family is a list of groups, each a list of unit hashes; each distinct
% unit (or a direction's rows of it) is tabulated once, over the components
% it reads, as it is first met, and its largest row totals (unit_amax_on)
% are garbage as soon as its table is made: those of every unit of every
% group of every direction are never alive together.
% (Base: none, or b(HGroups, DirFams) the unit hashes of the tables made
% without a key value, which a unit that reads no indicator keeps at every
% value: its table is not made again)
alt_tables(Comps, AI, GIs, Groups, Base, st(UA0, FM0), st(UA, FM), BT, DTs, b(HGroups, DirFams)) :-
    CompT =.. [comps|Comps],
    (   Base == none -> group_hashes(GIs, Groups, Comps, CompT, AI, UA0, UA1, HGroups)
    ;   Base = b(HGroups0, DirFams0), group_hashes_v(GIs, Groups, HGroups0, Comps, CompT, AI, UA0, UA1, HGroups) ),
    (   nb_current(rd_dir_bits, true)
    ->  nb_getval(rd_clock_degree, K), K1 is K - 1, numlist(0, K1, Ds),
        (   Base == none -> foldl(dir_family(GIs, Groups, HGroups, Comps, CompT, AI), Ds, DirFams, UA1, UA)
        ;   foldl(dir_family_v(GIs, Groups, HGroups, Comps, CompT, AI), Ds, DirFams0, DirFams, UA1, UA) )
    ;   UA = UA1, DirFams = none ),
    family_tables(CompT, UA, [HGroups], FM0, Memo, [BT]),
    ( DirFams == none -> DTs = none, FM = Memo ; family_tables(CompT, UA, DirFams, Memo, FM, DTs) ).

% the tables for each key value (rd_kv), each made with the units' and
% families' tables of the alternative's tables without a key value at hand
% (those of the units that read no key indicator, and of the families of
% only such units, are the same at every value). The units' and families'
% tables made for one value are kept for the next: a unit reading key k has
% one table at value k and another at every other value, and a family
% whose units read none of the keys of two values has the same table at
% both.
kv_alt_tables([], _, _, _, _, _, _, []).
kv_alt_tables([V|Vs], Comps, AI, GIs, Groups, Base, St0, [BTv-DTsv|KTs]) :-
    setup_call_cleanup(nb_setval(rd_kv, V), alt_tables(Comps, AI, GIs, Groups, Base, St0, St1, BTv, DTsv, _), nb_setval(rd_kv, none)),
    kv_alt_tables(Vs, Comps, AI, GIs, Groups, Base, St1, KTs).

group_hashes_v([], _, [], _, _, _, UA, UA, []).
group_hashes_v([G|GIs], Groups, [HG0|HGs0], Comps, CompT, AI, UA0, UA, [HG|HGs]) :-
    nth0(G, Groups, Us),
    unit_hashes_v(Us, HG0, Comps, CompT, AI, UA0, UA1, HG),
    group_hashes_v(GIs, Groups, HGs0, Comps, CompT, AI, UA1, UA, HGs).
unit_hashes_v([], [], _, _, _, UA, UA, []).
unit_hashes_v([U|Us], [H0|H0s], Comps, CompT, AI, UA0, UA, [H|Hs]) :-
    ( key_reading_unit(U) -> unit_tab(U, Comps, CompT, AI, UA0, UA1, H) ; H = H0, UA1 = UA0 ),
    unit_hashes_v(Us, H0s, Comps, CompT, AI, UA1, UA, Hs).
dir_family_v(GIs, Groups, HGroups, Comps, CompT, AI, D, Fam0, Fam, UA0, UA) :-
    dir_groups_v(GIs, HGroups, Fam0, Groups, D, Comps, CompT, AI, UA0, UA, Fam).
dir_groups_v([], [], [], _, _, _, _, _, UA, UA, []).
dir_groups_v([G|GIs], [HG|HGs], [HD0|HD0s], Groups, D, Comps, CompT, AI, UA0, UA, [HD|HDs]) :-
    nth0(G, Groups, Us),
    dir_units_v(Us, HG, HD0, D, Comps, CompT, AI, UA0, UA1, HD),
    dir_groups_v(GIs, HGs, HD0s, Groups, D, Comps, CompT, AI, UA1, UA, HDs).
dir_units_v([], [], _, _, _, _, _, UA, UA, []).
dir_units_v([U|Us], [H0|H0s], HD0, D, Comps, CompT, AI, UA0, UA, Hs) :-
    (   unit_passes_dir(D, U)
    ->  HD0 = [Hb|HD1],
        (   key_reading_unit(U)
        ->  unit_rows_dir(D, U, UD),
            ( UD = u(_, _, _, Rows, _, _), arg(4, U, Rows0), Rows == Rows0 -> H = H0, UA1 = UA0
            ; unit_tab(UD, Comps, CompT, AI, UA0, UA1, H) )
        ;   H = Hb, UA1 = UA0 ),
        Hs = [H|Hs1]
    ;   UA1 = UA0, Hs = Hs1, HD1 = HD0 ),
    dir_units_v(Us, H0s, HD1, D, Comps, CompT, AI, UA1, UA, Hs1).

% each group's unit hashes, the units tabulated into UA
group_hashes([], _, _, _, _, UA, UA, []).
group_hashes([G|GIs], Groups, Comps, CompT, AI, UA0, UA, [HG|HGs]) :-
    nth0(G, Groups, Us),
    unit_hashes(Us, Comps, CompT, AI, UA0, UA1, HG),
    group_hashes(GIs, Groups, Comps, CompT, AI, UA1, UA, HGs).
unit_hashes([], _, _, _, UA, UA, []).
unit_hashes([U|Us], Comps, CompT, AI, UA0, UA, [H|Hs]) :-
    unit_tab(U, Comps, CompT, AI, UA0, UA1, H),
    unit_hashes(Us, Comps, CompT, AI, UA1, UA, Hs).
% (a unit is known by the hash of its largest row totals over the chosen
% components, which units that differ only in B or in their outcomes share)
unit_tab(U, Comps, CompT, AI, UA0, UA, H) :-
    unit_amax_on(Comps, U, UM), variant_sha1(UM, H),
    (   get_assoc(H, UA0, _) -> UA = UA0
    ;   unit_space(CompT, UM, S), space_table(CompT, AI, S, unit(UM), T),
        put_assoc(H, UA0, ut(S, T), UA) ).

% direction D's family: the units of each group its bonds pass, with their
% rows for D (a unit that does not key on the direction bits is itself)
dir_family(GIs, Groups, HGroups, Comps, CompT, AI, D, Fam, UA0, UA) :-
    dir_groups(GIs, HGroups, Groups, D, Comps, CompT, AI, UA0, UA, Fam).
dir_groups([], [], _, _, _, _, _, UA, UA, []).
dir_groups([G|GIs], [HG|HGs], Groups, D, Comps, CompT, AI, UA0, UA, [HD|HDs]) :-
    nth0(G, Groups, Us),
    dir_units(Us, HG, D, Comps, CompT, AI, UA0, UA1, HD),
    dir_groups(GIs, HGs, Groups, D, Comps, CompT, AI, UA1, UA, HDs).
dir_units([], [], _, _, _, _, UA, UA, []).
dir_units([U|Us], [H0|H0s], D, Comps, CompT, AI, UA0, UA, Hs) :-
    (   unit_passes_dir(D, U)
    ->  unit_rows_dir(D, U, UD),
        ( UD = u(_, _, _, Rows, _, _), arg(4, U, Rows0), Rows == Rows0 -> H = H0, UA1 = UA0
        ; unit_tab(UD, Comps, CompT, AI, UA0, UA1, H) ),
        Hs = [H|Hs1]
    ;   UA1 = UA0, Hs = Hs1 ),
    dir_units(Us, H0s, D, Comps, CompT, AI, UA1, UA, Hs1).

% The bound of a family of groups (each a list of unit hashes, the units of
% one dispatch group) for every key of the chosen components: the largest of
% 0.0 and the group sums of the units' largest row totals consistent with
% the key, each summed in unit order from 0.0 (as ums_sum, so the values
% are the same floats). A unit depends only on the components its tests and
% A components touch; its contributions are tabulated over those (a few),
% each group's sums over the union of its units' components, and the
% family's maxima over the union of its groups', so that a key costs one
% lookup instead of a pass over every unit of every group.
% ft(Digits, Table): Digits d(Stride, Radix, Mult) give a key's index in
% Table, the sum of ((Key // Stride) mod Radix) * Mult.
% (directions whose families are the same, as the even or the odd ones of
% the Moore world often are, share one table)
family_tables(_, _, [], Memo, Memo, []).
family_tables(CompT, UA, [F|Fs], FM0, FM, [T|Ts]) :-
    variant_sha1(F, H),
    (   memberchk(H-T0, FM0) -> T = T0, FM1 = FM0
    ;   family_table(CompT, UA, F, T), FM1 = [H-T|FM0] ),
    family_tables(CompT, UA, Fs, FM1, FM, Ts).

family_table(CompT, UA, HGroups, ft(Ds, Tab)) :-
    findall(GS-HG, ( member(HG, HGroups), group_space(HG, UA, GS) ), GSs0), sort(GSs0, GSs),
    findall(J, ( member(S-_, GSs), member(J, S) ), Js0), sort(Js0, FS),
    % (each group's table is made, taken into the family's maxima and
    % dropped, so that one group's table is alive at a time)
    child_mults(FS, CompT, 1, FMs), space_size(FS, CompT, P),
    length(L, P), maplist(=(0.0), L), Tab =.. [t|L],
    family_groups(GSs, UA, CompT, FS, FMs, P, Tab),
    space_digits(CompT, FS, 1, Ds).

family_groups([], _, _, _, _, _, _).
family_groups([S-HG|GSs], UA, CompT, FS, FMs, P, Tab) :-
    maplist(unit_table(UA), HG, Cs),
    accumulate(CompT, S, Cs, sum, T),
    add_child(CompT, FS, FMs, S, T, max, P, Tab),
    family_groups(GSs, UA, CompT, FS, FMs, P, Tab).

unit_table(UA, H, ut(US, UT)) :- get_assoc(H, UA, ut(US, UT)).

ft_values([], _, []).
ft_values([F|Fs], Key, [V|Vs]) :- ft_value(F, Key, V), ft_values(Fs, Key, Vs).
ft_value(ft(Ds, Tab), Key, V) :- ft_index(Ds, Key, 0, I), I1 is I + 1, arg(I1, Tab, V).
ft_index([], _, I, I).
ft_index([d(St, R, M)|Ds], Key, I0, I) :- I1 is I0 + ((Key // St) mod R) * M, ft_index(Ds, Key, I1, I).

space_digits(_, [], _, []).
space_digits(CompT, [J|Js], M, [d(St, R, M)|Ds]) :-
    arg(J, CompT, k(_, _, _, R, St)), M1 is M * R, space_digits(CompT, Js, M1, Ds).

% the components (indices in CompT) whose bits a unit reads: its tests
% (within the chosen bits) and its A components
unit_space(CompT, um(MA, _, FACs, _), S) :-
    acs_mask(FACs, MA, D),
    functor(CompT, _, N),
    findall(J, ( between(1, N, J), arg(J, CompT, k(_, O, W, _, _)), (((1 << W) - 1) << O) /\ D =\= 0 ), S).
acs_mask([], D, D).
acs_mask([ac(O, Mask, _, _, _)|Fs], D0, D) :- D1 is D0 \/ (Mask << O), acs_mask(Fs, D1, D).
group_space(HG, UA, S) :-
    findall(J, ( member(H, HG), get_assoc(H, UA, ut(US, _)), member(J, US) ), S0), sort(S0, S).

% A unit's table over the space of components S (mixed radix, the first
% least significant): its contribution for the word of each index, kept
% sparse, sp(Entries) with an entry Index1-C (Index1 the index plus 1) for
% each positive contribution in order of index. Only those are ever read
% (add_child), and a unit that reads every chosen component would
% otherwise hold a float for each of up to 65,536 keys: the units of
% Pipeline's runner held 200 MB.
space_table(CompT, AI, S, unit(U), sp(Ps)) :-
    findall(J-k(O, R), ( member(J, S), arg(J, CompT, k(_, O, _, R, _)) ), JOs),
    foldl([_-k(_, R), P0, P1]>>(P1 is P0 * R), JOs, 1, P), P1 is P - 1,
    unit_values(0, P1, JOs, AI, U, Ps).

unit_values(I, P1, _, _, _, []) :- I > P1, !.
unit_values(I, P1, JOs, AI, U, Ps) :-
    space_word(JOs, I, 1, AI, A), um_contrib(U, A, V),
    I1 is I + 1,
    ( V > 0.0 -> Ps = [I1-V|Ps1] ; Ps = Ps1 ),
    unit_values(I1, P1, JOs, AI, U, Ps1).

space_word([], _, _, A, A).
space_word([_-k(O, R)|JOs], I, M, A0, A) :-
    D is (I // M) mod R, A1 is A0 \/ (D << O), M1 is M * R,
    space_word(JOs, I, M1, A1, A).

% accumulate(+CompT, +U, +Children, +Op, -Acc): a table over the space of
% components U from tables over subspaces of it, ut(S, T), taken in order:
% sum, each entry 0.0 plus the children's values at it, in order; max, the
% largest of 0.0 and theirs. Only a child's positive entries are visited,
% each spread over the components of U it does not name; adding or taking
% the maximum with 0.0 changes nothing, so the values are the same floats
% as a pass over every entry.
accumulate(CompT, U, Children, Op, Acc) :-
    child_mults(U, CompT, 1, UMs),
    space_size(U, CompT, P),
    length(L, P), maplist(=(0.0), L), Acc =.. [t|L],
    add_children(Children, CompT, U, UMs, Op, P, Acc).

% (plain recursion; nb_setarg/3, unlike setarg/3, leaves nothing on the
% trail, and each replaced value is garbage)
add_children([], _, _, _, _, _, _).
add_children([ut(S, T)|Cs], CompT, U, UMs, Op, P, Acc) :-
    add_child(CompT, U, UMs, S, T, Op, P, Acc),
    add_children(Cs, CompT, U, UMs, Op, P, Acc).

space_size([], _, 1).
space_size([J|Js], CompT, P) :- space_size(Js, CompT, P0), arg(J, CompT, k(_, _, _, R, _)), P is P0 * R.

% (a child that covers the whole space is combined entry by entry in one
% pass, any other by visiting its positive entries; plain
% recursion rather than forall/2, which costs several times as much per
% entry)
% (a unit's table is sparse, sp(Entries), a group's dense)
add_child(_, U, _, S, T, Op, _, Acc) :-
    S == U, !,
    ( T = sp(Ps) -> zip_sparse(Ps, Op, Acc) ; zip_child(Op, 1, T, Acc) ).
add_child(CompT, U, UMs, S, T, Op, _, Acc) :-
    findall(R-M, ( member(J, S), arg(J, CompT, k(_, _, _, R, _)), memberchk(J-M, UMs) ), SDs),
    findall(R-M, ( member(J, U), \+ memberchk(J, S), arg(J, CompT, k(_, _, _, R, _)), memberchk(J-M, UMs) ), RDs),
    findall(Off, rest_offset(RDs, 0, Off), Offs),
    (   T = sp(Ps) -> spread_sparse(Ps, SDs, Offs, Op, Acc)
    ;   functor(T, _, NT), sparse_child(1, NT, T, SDs, Offs, Op, Acc) ).

spread_sparse([], _, _, _, _).
spread_sparse([I1-C|Ps], SDs, Offs, Op, Acc) :-
    I is I1 - 1, sub_base(SDs, I, 1, 0, B), B1 is B + 1, spread_at(Offs, B1, C, Op, Acc),
    spread_sparse(Ps, SDs, Offs, Op, Acc).
zip_sparse([], _, _).
zip_sparse([K-C|Ps], Op, Acc) :-
    arg(K, Acc, X), acc_op(Op, X, C, Y), nb_setarg(K, Acc, Y),
    zip_sparse(Ps, Op, Acc).

sparse_child(I1, NT, _, _, _, _, _) :- I1 > NT, !.
sparse_child(I1, NT, T, SDs, Offs, Op, Acc) :-
    arg(I1, T, C),
    (   C > 0.0
    ->  I is I1 - 1, sub_base(SDs, I, 1, 0, B), B1 is B + 1, spread_at(Offs, B1, C, Op, Acc)
    ;   true ),
    I2 is I1 + 1, sparse_child(I2, NT, T, SDs, Offs, Op, Acc).

spread_at([], _, _, _, _).
spread_at([Off|Offs], B1, C, Op, Acc) :-
    K is B1 + Off, arg(K, Acc, X), acc_op(Op, X, C, Y), nb_setarg(K, Acc, Y),
    spread_at(Offs, B1, C, Op, Acc).

% the entries of a child over the whole space, combined with the
% accumulator's in place (positive ones only, as above)
zip_child(Op, K, T, Acc) :-
    (   arg(K, T, C)
    ->  ( C > 0.0 -> arg(K, Acc, X), acc_op(Op, X, C, Y), nb_setarg(K, Acc, Y) ; true ),
        K1 is K + 1, zip_child(Op, K1, T, Acc)
    ;   true ).



acc_op(sum, X, C, Y) :- Y is X + C.
acc_op(max, X, C, Y) :- Y is max(X, C).

rest_offset([], O, O).
rest_offset([R-M|RDs], O0, O) :- R1 is R - 1, between(0, R1, D), O1 is O0 + D * M, rest_offset(RDs, O1, O).

sub_base([], _, _, B, B).
sub_base([R-M|SDs], I, SM, B0, B) :-
    D is (I // SM) mod R, B1 is B0 + D * M, SM1 is SM * R, sub_base(SDs, I, SM1, B1, B).

child_mults([], _, _, []).
child_mults([J|Js], CompT, M, [J-M|Ms]) :- arg(J, CompT, k(_, _, _, R, _)), M1 is M * R, child_mults(Js, CompT, M1, Ms).

% the units that direction D's bonds can use, each keeping only the rows
% for D where it keys on the direction bits
units_for_dir(D, Us, UsD) :-
    include(unit_passes_dir(D), Us, Us1), maplist(unit_rows_dir(D), Us1, UsD).
% A key component of B may hold some of the direction bits (b >> Sh, three
% bits) or all of them: after merging, a unit can key on only the lowest
% (the orthogonal and diagonal directions of a case shared by the four
% orthogonal ones), or on a range that reaches below them. For each such
% component, a row is kept if its digit is the class of some raw value
% whose direction bits agree with D's (exact for a component within the
% direction bits; for one that reaches outside them, a class may mix
% directions, and keeping its rows keeps the bound a bound).
unit_rows_dir(D, u(T, Comps, Size, Rows, Progs, Os), u(T, Comps, Size, Rows1, Progs, Os)) :-
    rd_analyze:dir_shift(Sh), DEnd is Sh + 3, DW is D << Sh,
    findall(f(St, E, Is),
            ( member(k(b, O, W, R, St, M), Comps), O < DEnd, O + W > Sh,
              rd_units:eff_radix(R, M, E),
              CM is (((1 << W) - 1) << O) /\ (7 << Sh),
              R1 is R - 1,
              findall(I, ( between(0, R1, V), (V << O) /\ CM =:= DW /\ CM,
                           ( M = map(Cls, _) -> nth0(V, Cls, I) ; I = V ) ), Is0),
              sort(Is0, Is) ),
            Fs),
    (   Fs == [] -> Rows1 = Rows
    ;   include(dir_row(Fs), Rows, Rows1) ).
dir_row(Fs, Key-_) :- forall(member(f(St, E, Is), Fs), ( X is (Key // St) mod E, memberchk(X, Is) )).

% a unit applies to direction D's bonds unless its test on b's direction bits
% excludes D
unit_passes_dir(D, u(t(_, _, MB, VB), _, _, _, _, _)) :-
    rd_analyze:dir_shift(Sh), DM is 7 << Sh,
    ((D << Sh) xor VB) /\ MB /\ DM =:= 0.

% A refined class's bound: a number, or Bound-DirBounds for r/6 (each
% direction's bound, so that classes whose directions differ stay apart).
% (With site reactions under the clocked kernel, sb(Bound, SiteBounds):
% the class's bond bound as above, and its site bound for each key value.)
class_bound(sb(BD, _), B) :- !, class_bound(BD, B).
class_bound(kv(BD, _), B) :- !, class_bound(BD, B).
class_bound(B-_, B) :- !.
class_bound(B, B).
class_dirb(cl(S, M, sb(BD, _)), DB) :- !, class_dirb(cl(S, M, BD), DB).
class_dirb(cl(S, M, kv(BD, _)), DB) :- !, class_dirb(cl(S, M, BD), DB).
class_dirb(cl(_, _, _-DB), DB) :- !.
class_dirb(_, none).
% a class's bound for each key value (latest-held keys), each as
% class_bound/2 and class_dirb/2 read it; none when one bound serves all
class_key_bounds(cl(S, M, sb(BD, _)), BDs) :- !, class_key_bounds(cl(S, M, BD), BDs).
class_key_bounds(cl(_, _, kv(_, BDs)), BDs) :- !.
class_key_bounds(_, none).
% a class's site bound for each key value (none without site reactions)
class_site_bounds(cl(_, _, sb(_, SV)), SV) :- !.
class_site_bounds(_, none).
% the bond bound of a class, its site bounds aside (rd_ir, ir_check_bounds)
class_bond_bound(sb(BD, _), BD) :- !.
class_bond_bound(BD, BD).

%% Per-class site bounds (spec/rate-budget.md, recommendation 8).
%
% Under the clocked kernel a cell attempts its site reactions at a rate M_s
% of its own, beside its bonds' bound, and a site attempt fires outcome c
% with probability s(x, n; c) / M_s. Any M_s at least the cell's total site
% rate, sum_c s(x, n; c) for every neighbor count n, keeps that exact; the
% module's largest row total (one M_s for every cell) is one such bound,
% and a class's largest row total is another. A clock class gets the
% largest total over the site classes its states can be in, for each key
% value (with latest-held keys the rows are tabulated per corner of the
% indicators, and value v sets them: idle at v = 0, key k at v = k + 2),
% so a class whose states have no site reaction attempts none.
%
% site_alts(+NV, -SiteAlts): none without asynchronous site rates, else
% AI-sa(KnownMask, Ranges, Entries) for each alternative with site
% classes: the bits the site classes read, their ranges (r(O, W, kc(R)),
% offered to the clock classes' refinement) and, for each site class with
% rows, its word SA (the read bits, and the tag) and its bounds by key value.
site_alts(NV, SiteAlts) :-
    (   nb_current(rd_site, Site-_), Site = site(_, _, _, Rows, _, _, _, Inds, classes(ClassAlts, _), _), Rows \== []
    ->  nb_getval(rd_dir_tagw, TagW), TM is (1 << TagW) - 1,
        ( nb_current(rd_key_names, KNs) -> true ; KNs = [] ),
        findall(C-(Cn-T), ( member(row(C, Ns, Os), Rows),
                            ( Inds == [] -> Cn = 0 ; last(Ns, Cn) ),
                            foldl([_-X, A0, A1]>>( number(X) -> A1 is A0 + X ; X = x(U, _), A1 is A0 + U ), Os, 0.0, T0),
                            T is float(T0) ), CTs0),
        msort(CTs0, CTs1), group_pairs_by_key(CTs1, ByC),
        NV1 is NV - 1,
        findall(AI-sa(SK, SRs, Es),
                ( member(ca(AI, Comps, Base, Size), ClassAlts),
                  foldl([k(_,O,W,_,_), K0, K1]>>(K1 is K0 \/ (((1 << W) - 1) << O)), Comps, TM, SK),
                  findall(r(O,W,kc(R)), member(k(_,O,W,R,_), Comps), SRs),
                  findall(SA-Vec, ( member(C-CnTs, ByC), C >= Base, C < Base + Size, Key is C - Base,
                                    rd_dir:key_word(Comps, Key, 0, SA0), SA is SA0 \/ AI,
                                    findall(B, ( between(0, NV1, V),
                                                 max_or_zero(T1, ( member(Cn1-T1, CnTs), site_corner_at(NV, V, Inds, KNs, Cn1) ), B) ), Vec) ),
                          Es) ),
                SiteAlts)
    ;   SiteAlts = none ).

% whether corner Cn (bit j: indicator j of Inds) is the one key value V
% sets (any corner when one value covers every state of the keys)
site_corner_at(1, _, _, _, _) :- !.
site_corner_at(_, V, Inds, KNs, Cn) :-
    forall(nth0(J, Inds, I),
           ( ( I == '$idle' -> On = (V =:= 0) ; nth0(G, KNs, I), On = (V =:= G + 2) ),
             B is (Cn >> J) /\ 1, ( call(On) -> B =:= 1 ; B =:= 0 ) )).

max_or_zero(X, G, Max) :- ( aggregate_all(max(X), G, M0) -> Max = M0 ; Max = 0.0 ).

% an alternative's site classes (none: no site reaction in the model; an
% alternative with none, sa(0, [], []))
site_alt_info(AI, Info) :-
    nb_current(rd_site_alts, SAs), SAs \== none, !,
    ( memberchk(AI-Info0, SAs) -> Info = Info0 ; Info = sa(0, [], []) ).
site_alt_info(_, none).

% the clock classes' chosen components against the site classes': a key
% word A and a site class SA can share a state when they agree on the bits
% both read (and the tag), so a key's site bound is the largest over the
% site classes agreeing with it there (sp(Shared, Assoc, Zero): the largest
% bounds by the shared bits)
site_projection(none, _, none) :- !.
site_projection(sa(SK, _, Es), Comps, sp(Sh, A, Zero)) :-
    nb_getval(rd_dir_tagw, TagW), TM is (1 << TagW) - 1,
    covered_mask(Comps, CK), Sh is SK /\ (CK \/ TM),
    nb_getval(rd_nv, NV), length(Zero, NV), maplist(=(0.0), Zero),
    findall(P-Vec, ( member(SA-Vec, Es), P is SA /\ Sh ), Ps0), msort(Ps0, Ps1), group_pairs_by_key(Ps1, Ps),
    findall(P-Max, ( member(P-Vecs, Ps), site_vec_max(Vecs, Max) ), PMs),
    list_to_assoc(PMs, A).
site_vec_at(sp(Sh, A, Zero), W, Vec) :-
    P is W /\ Sh, ( get_assoc(P, A, Vec0) -> Vec = Vec0 ; Vec = Zero ).
% the largest bound of each key value over entries (SA-Vec) or vectors
site_vec_max(Es, Max) :-
    nb_getval(rd_nv, NV), length(Zero, NV), maplist(=(0.0), Zero),
    foldl([E, M0, M1]>>( ( E = _-V -> true ; V = E ), maplist([X, Y, Z]>>(Z is max(X, Y)), M0, V, M1) ), Es, Zero, Max).

% Add rule ranges (narrowest first) while the enumeration stays within budget.
% (at most 65,536 keys; 4,096 in a model with units of code, whose
% bounds do not depend on a's fields: the per-key tables of a model large
% enough to need code took the compile past its stack, and a bound over
% fewer keys is looser, still valid)
% (a range met before changes nothing, chosen or not: the coalesced
% components are those of the set of ranges, so repeats are dropped first;
% every unit of every group gives its ranges, Pipeline's thousands, mostly
% repeats)
choose_ranges(Rs0, Acc, Out) :-
    ( nb_current(rd_code_regs, regs(_, _, _)) -> Max = 4096 ; Max = 65536 ),
    list_to_set(Rs0, Rs),
    choose_ranges(Rs, Max, Acc, Out).
choose_ranges([], _, Acc, Acc).
choose_ranges([R|Rs], Max, Acc, Out) :-
    rd_dir:coalesce_ranges([R|Acc], Cs),
    comps_radix_product(Cs, 1, Size),
    ( Size =< Max -> choose_ranges(Rs, Max, [R|Acc], Out) ; choose_ranges(Rs, Max, Acc, Out) ).
comps_radix_product([], P, P).
comps_radix_product([k(_,_,_,X,_)|Cs], P0, P) :- P1 is P0 * X, comps_radix_product(Cs, P1, P).

% A unit's contribution as a function of the chosen bits: its A components
% fully inside the chosen ranges are looked up, the others maximized over;
% A tests on bits outside the chosen ranges are assumed to pass.
% (a unit of code: its bound, whatever a's fields)
unit_amax_on(Comps, u(t(MA,VA,_,_), [], _, code(CS, _), _, _), um(MA1, VA1, [], arr(t(B)))) :- !,
    rd_analyze:code_bound(CS, B),
    covered_mask(Comps, CM), MA1 is MA /\ CM, VA1 is VA /\ CM.
unit_amax_on(Comps, u(t(MA,VA,_,_), UComps, _, Rows, _, _), um(MA1, VA1, FACs, Tab)) :-
    covered_mask(Comps, CM),
    MA1 is MA /\ CM, VA1 is VA /\ CM,
    findall(I-C, ( nth0(I, UComps, C), C = k(a,O,W,_,_,_), Mk is ((1 << W) - 1) << O, Mk /\ CM =:= Mk ), ICs),
    pairs_values(ICs, ACs),
    fast_acs(ACs, 1, FACs, NT),
    findall(Ix-T, ( member(Key-Os, Rows), a_index_of_key(ACs, FACs, Key, 0, Ix),
                    os_total(Os, 0.0, T) ), Ps0),
    msort(Ps0, Ps1), max_by_key(Ps1, Ps),
    (   NT =< 65536
    ->  length(L, NT), fill_tab(Ps, 0, L), T0 =.. [t|L], Tab = arr(T0)
    ;   list_to_assoc(Ps, A0), Tab = assoc(A0) ).

fast_acs([], M, [], M).
fast_acs([k(_,O,W,R,_,Mp)|Cs], M0, [ac(O, Mask, R, CT, M0)|Fs], M) :-
    Mask is (1 << W) - 1,
    rd_units:eff_radix(R, Mp, E),
    ( Mp = map(Cls, _) -> CT =.. [cls|Cls] ; CT = id ),
    M1 is M0 * E, fast_acs(Cs, M1, Fs, M).

a_index_of_key([], [], _, I, I).
a_index_of_key([k(_,_,_,R,St,Mp)|Cs], [ac(_,_,_,_,M)|Fs], Key, I0, I) :-
    rd_units:eff_radix(R, Mp, E), X is (Key // St) mod E,
    I1 is I0 + X * M, a_index_of_key(Cs, Fs, Key, I1, I).

os_total([], T, T).
os_total([o(R,_,_,_)|Os], T0, T) :- rd_analyze:rate_mass(R, U), T1 is T0 + U, os_total(Os, T1, T).

fill_tab([], _, L) :- maplist(=(0.0), L).
fill_tab([Ix-T|Ps], I, [X|L]) :-
    (   Ix =:= I -> X = T, Ps1 = Ps ; X = 0.0, Ps1 = [Ix-T|Ps] ),
    I1 is I + 1, fill_tab(Ps1, I1, L).

covered_mask(Comps, M) :- foldl([k(_,O,W,_,_),M0,M1]>>(M1 is M0 \/ (((1 << W) - 1) << O)), Comps, 0, M).

% the old class of word A (the ids and classes as terms, read by arg/3: it
% runs for every key of every alternative)
old_class_t(OC, OIdT, A, ClassT, Sh, Mn) :-
    (   oc_key(OC, A, 0, Key)
    ->  K1 is Key + 1, arg(K1, OIdT, Id), I1 is Id + 1, arg(I1, ClassT, cl(Sh, Mn, _))
    ;   Sh = 1.0, Mn = default ).
oc_key([], _, K, K).
oc_key([k(S,O,W,R,St)|Cs], A, K0, K) :-
    (   S == a -> V is (A >> O) /\ ((1 << W) - 1), V < R, K1 is K0 + V*St
    ;   K1 = K0 ),
    oc_key(Cs, A, K1, K).

%% Site classes (rd_site): functions after all the others, called by name
%% (call(site_fn(F)), numbered when the module is put together):
%% site_class(code) -> the class of a site's state (0: none), site_inc(code)
%% -> a neighbour's increment of the row index, and, with copy programs,
%% site_copy(word, old) -> the outcome word with the open fields copied from
%% the old state (and the copy bits cleared).
site_class_fns(Fns) :-
    (   nb_current(rd_site_classes, sc(ClsAlts, IncAlts, IncOff, Copies, CT))
    ->  CT = ct(_, TagW, Alts), length(Alts, NA),
        findall(AI-B, ( nth0(AI, Alts, _),
                        (   memberchk(ca(AI, Comps, Base, Size), ClsAlts)
                        ->  site_key(Comps, Key), append(Key, [ local_tee(1), i32_const(Size), i32_ge_u, if([i32_const(0), return]),
                                                                local_get(1), i32_const(Base), i32_add, return ], B)
                        ;   B = [i32_const(0), return] ) ), CBs),
        findall(AI-B, ( member(ca(AI, Comps, Base, Size), IncAlts),
                        site_key(Comps, Key),
                        append(Key, [ local_tee(1), i32_const(Size), i32_ge_u, if([i32_const(0), return]),
                                      local_get(1), i32_const(Base), i32_add, i32_const(2), i32_shl, i32_load(IncOff), return ], B) ), IBs),
        tag_switch(TagW, NA, CBs, ClassBody),
        tag_switch(TagW, NA, IBs, IncBody),
        Fns0 = [ site_fn(class)-fn(10, [i32], ClassBody), site_fn(inc)-fn(10, [i32], IncBody) ],
        (   Copies == [] -> Fns = Fns0
        ;   \+ nb_getval(rd_site_long, false)
        ->  site_copyl_body(Copies, CLBody), Fns = [ site_fn(copyl)-fn(20, [], CLBody) | Fns0 ]
        ;   signed64(\ (32767 << 48), Clear),
            findall(B, ( member(Ops, Copies),
                         findall(I, ( member(cp(S, D, W), Ops), Mask is (1 << W) - 1,
                                      I = [ local_get(1), i64_const(S), i64_shr_u, i64_const(Mask), i64_and,
                                            i64_const(D), i64_shl, i64_or ] ), Is),
                         append([[local_get(0), i64_const(Clear), i64_and] | Is], B0), append(B0, [return], B) ), CpBodies),
            length(Copies, NCp), numlist(1, NCp, Ls),
            switch([local_get(0), i64_const(48), i64_shr_u, i64_const(32767), i64_and, i32_wrap_i64, br_table([0|Ls], 0)],
                   [[local_get(0), return] | CpBodies], Sw),
            append(Sw, [local_get(0)], CopyBody),
            Fns = [ site_fn(copy)-fn(19, [], CopyBody) | Fns0 ] )
    ;   Fns = [] ).

% the key of a class from the code in local 0 (the components' strides)
site_key([], [i32_const(0)]) :- !.
site_key(Comps, KI) :-
    findall(I, ( member(k(a,O,W,_,St), Comps), word0(O, W), Mask is (1 << W) - 1,
                 ( O =:= 0 -> Sh = [] ; Sh = [i64_const(O), i64_shr_u] ),
                 ( St =:= 1 -> Mu = [] ; Mu = [i32_const(St), i32_mul] ),
                 append([[local_get(0)], Sh, [i64_const(Mask), i64_and, i32_wrap_i64], Mu], I) ), [I0|Is]),
    foldl([X, A0, A]>>append([A0, X, [i32_add]], A), Is, I0, KI).

% a switch on the code's top-level tag (local 0) to the bodies AI-Body, each
% ending in return; a tag with no body gives 0
tag_switch(TagW, NA, ABs, Is) :-
    (   TagW =:= 0 -> ( memberchk(0-B, ABs) -> Is = B ; Is = [i32_const(0)] )
    ;   TM is (1 << TagW) - 1, Span is 1 << TagW, S1 is Span - 1,
        findall(B, ( between(0, NA, AI), ( AI < NA, memberchk(AI-B0, ABs) -> B = B0 ; B = [i32_const(0), return] ) ), Bodies),
        findall(L, ( between(0, S1, I), ( I < NA -> L = I ; L = NA ) ), Labels),
        switch([local_get(0), i64_const(TM), i64_and, i32_wrap_i64, br_table(Labels, NA)], Bodies, Sw),
        append(Sw, [i32_const(0)], Is) ).

% site_long_write(+O, +SiteLocal, +After, -Is): the long entry at O in the
% row at local 12 written at the site in SiteLocal (a state of more than 32
% bits): each word of the new state, its open fields copied from the old
% (site_fn(copyl)), into scratch (word 0 at 0, the others where an
% outcome's are, rd_wide), then to the grid; through the entry's bond
% fix-ups first if it has any (site_fix_entry; a fix-up may repair word 0
% in scratch), and with bit 63 of its program bits (a key processed) the
% site's latched taps released. After runs once it is written. Local 9 is
% scratch (the program bits).
site_long_write(O, S, After, Is) :-
    nb_getval(rd_site_long, WO), nb_getval(rd_words, K), nb_getval(rd_grid_off, GridOff), K1 is K - 1,
    O8 is O + 8,
    ( nb_current(rd_site_classes, sc(_, _, _, Cps, _)), Cps \== [] -> Copies = true ; Copies = false ),
    findall(I, ( between(0, K1, Wd), LO is O + WO + 8 * Wd,
                 ( Wd =:= 0 -> SO = 0 ; nb_getval(rd_wide, wide(XC, _, _)), SO is XC + 8 * (Wd - 1) ),
                 (   Copies == true
                 ->  Cp = [ local_get(9), i64_const(48), i64_shr_u, i64_const(32767), i64_and, i32_wrap_i64,
                            i32_const(Wd), local_get(S), call(site_fn(copyl)), i64_or ]
                 ;   Cp = [] ),
                 append([[i32_const(0), local_get(12), i64_load(LO)], Cp, [i64_store(SO)]], I) ), Iss),
    append(Iss, Words),
    wide_store(S, c, WS),
    (   nb_current(rd_site_inds, Inds), member(Ind, Inds), Ind \== '$idle'
    ->  nb_getval(rd_kappa_slot, KS),
        KA = [i32_const(KS), i32_load(0), local_get(S), i32_const(2), i32_shl, i32_add],
        unlatch_store(KA, Rel),
        Key = [local_get(9), i64_const(0), i64_lt_s, if(Rel)]
    ;   Key = [] ),
    append([ [local_get(S), i32_const(3), i32_shl, i32_const(0), i64_load(0), i64_store(GridOff)], WS, Key, After ], Store),
    (   nb_current(rd_site_progs, Ps), Ps \== []
    ->  Pg = [local_get(9), i64_const(32), i64_shr_u, i64_const(65535), i64_and],
        append([ Pg, [ i64_eqz, if(Store, Fix) ] ], Write),
        append([ [ local_get(S), global_set(37), i32_const(-1), global_set(38), i32_const(0), i64_load(0) ], Pg,
                 [ f64_const(-1.0), call(site_fn(attempt)), if(Store) ] ], Fix)
    ;   Write = Store ),
    append([ [local_get(12), i64_load(O8), local_set(9)], Words, Write ], Is).

% site_copyl(cp, w, site) -> the bits copy program cp puts in word w of a
% long entry's new state from the old state at site (0 for program 0)
site_copyl_body(Copies, Body) :-
    nb_getval(rd_grid_off, GridOff), nb_getval(rd_words, K), K1 is K - 1,
    findall(B, ( member(Ops, Copies),
                 findall(If, ( between(0, K1, Wd),
                               findall(I, ( member(cp(F1, T1, W1), Ops), copy_segment(F1, W1, T1, F, W, T), T // 64 =:= Wd,
                                            FW is F // 64, FS is F mod 64, TS is T mod 64, Mask is (1 << W) - 1,
                                            ( FW =:= 0 -> SW = [local_get(2), i32_const(3), i32_shl] ; plane_addr(2, FW, SW) ),
                                            append([SW, [i64_load(GridOff), i64_const(FS), i64_shr_u, i64_const(Mask), i64_and,
                                                         i64_const(TS), i64_shl, i64_or]], I) ), Is),
                               append([[i64_const(0)] | Is], V),
                               append([[local_get(1), i32_const(Wd), i32_eq, if(Ret)]], If), append(V, [return], Ret) ), Ifs),
                 append(Ifs, B0), append(B0, [i64_const(0), return], B) ), Bodies),
    length(Copies, NCp), numlist(1, NCp, Ls),
    switch([local_get(0), br_table([0|Ls], 0)], [[i64_const(0), return] | Bodies], Sw),
    append(Sw, [i64_const(0)], Body).

% the outcome word at RowsOff + O8 in the row at local 12, its open fields
% copied from the state of the site in local 2
site_word(O8, GridOff, Is) :-
    (   nb_current(rd_site_classes, sc(_, _, _, Copies, _)), Copies \== []
    ->  Is = [ local_get(12), i64_load(O8), local_get(2), i32_const(3), i32_shl, i64_load(GridOff), call(site_fn(copy)) ]
    ;   Is = [ local_get(12), i64_load(O8) ] ).

% the functions with the site class functions after them, and the calls to
% those numbered
with_site_fns(Funcs, Out) :-
    site_class_fns(SFs), length(Funcs, N0),
    findall(F-N, ( nth0(I, SFs, F-_), N is N0 + I ), Map),
    findall(Fn, member(_-Fn, SFs), Fns), append(Funcs, Fns, All),
    maplist(site_calls_fn(Map), All, Out).
site_calls_fn(Map, fn(T, L, B0), fn(T, L, B1)) :- site_calls(Map, B0, B1).

% call(site_fn(F)) numbered, given Map: Name-Index
site_calls(Map, I, J) :-
    (   I == call(site_fn(attempt)) -> J = call(1)
    ;   I = call(site_fn(F)) -> memberchk(site_fn(F)-N, Map), J = call(N)
    ;   is_list(I) -> maplist(site_calls(Map), I, J)
    ;   compound(I), I =.. [Op|As], memberchk(Op, [block, loop, if]) -> maplist(site_calls(Map), As, Bs), J =.. [Op|Bs]
    ;   J = I ).
