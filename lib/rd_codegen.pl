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
:- use_module(rd_type).
:- use_module(rd_units).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(aggregate)).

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
    plan_units(IR, Opts, plan(Dispatch, Groups, Bound), PlanStats),
    ( memberchk(profile(true), Opts) -> Profile = true ; Profile = false ),
    tables_base(TB),
    layout_groups(Groups, TB, Placed, End),
    (   Profile == true
    ->  ProfOff is (End + 7) // 8 * 8, prof_bins(NBins),
        GridOff0 is ProfOff + 4*NBins + 32
    ;   ProfOff = 0, GridOff0 = End ),
    GridOff is (GridOff0 + 7) // 8 * 8,
    Pages is GridOff // 65536 + 1,
    findall(Bs, (member(G, Placed), member(PU, G), unit_data(PU, Bs)), DataLists),
    append(DataLists, TableBytes),
    dirs_bytes(DirBytes), dirs_base(DB),
    dispatch_code(attempt, Dispatch, Placed, [i32_const(0)], AttemptBody0),
    dispatch_code(enumerate, Dispatch, Placed, [local_get(6)], EnumBody),
    run_body(GridOff, Bound, Profile, ProfOff, RunBody, StepPlain),
    (   Profile == true -> instrument(AttemptBody0, AttemptBody) ; AttemptBody = AttemptBody0 ),
    Types = [ func([], [i64]), func([i64,i64,f64],[i32]), func([i64,i64,i32],[i32]),
              func([i32],[i32]), func([i32,i32,i32],[]), func([i64],[]),
              func([],[i32]), func([],[f64]) ],
    next_instrs(NextBody),
    Funcs = [ fn(0, [i64], NextBody),
              fn(1, [i32,i32,i32,f64], AttemptBody),
              fn(2, [i32,i32,i32,i32,i32], EnumBody),
              fn(3, [i32,i32,i32,i32,i32,i64,i64,i32,i64,i32,i32,i32,i32], RunBody),
              fn(4, [], [ local_get(0), global_set(1), local_get(1), global_set(2),
                          local_get(2), global_set(4),
                          i32_const(4), local_get(2), i32_const(1), i32_shl, i32_add, global_set(3) ]),
              fn(5, [], [ local_get(0), global_set(0) ]),
              fn(6, [], [ i32_const(GridOff) ]),
              fn(7, [], [ f64_const(Bound) ]),
              fn(6, [], [ i32_const(W) ]),
              fn(6, [], [ i32_const(ProfOff) ]) ],
    Globals = [ global(i64, true, i64_const(0x853C49E6748FEA9B)),
                global(i32, true, i32_const(0)), global(i32, true, i32_const(0)),
                global(i32, true, i32_const(4)), global(i32, true, i32_const(0)),
                global(i32, true, i32_const(0)) ],
    Exports = [ export(memory, memory, 0), export(attempt, func, 1), export(enumerate, func, 2),
                export(run, func, 3), export(configure, func, 4), export(seed, func, 5),
                export(grid_ptr, func, 6), export(bound, func, 7), export(state_bits, func, 8),
                export(prof_ptr, func, 9) ],
    Data = [ data(DB, DirBytes), data(TB, TableBytes) ],
    wasm_module_bytes(module(Types, Funcs, mem(Pages), Globals, Exports, Data), Bytes),
    certificate(Dispatch, Placed, StepPlain, Cert),
    length(Bytes, CodeBytes),
    TableBytesN is End - TB,
    ct_json(CT, TypeJson),
    ct_count(CT, NStates),
    length(Cases, NCases),
    maplist(case_meta, Cases, CaseMeta),
    findall(GM, (member(G, Placed), group_meta(G, GM)), GroupMeta),
    prof_bins(NB),
    Meta = _{ format: "rd-wasm-v2", state_bits: W, states: NStates, bound: Bound,
              grid_offset: GridOff, initial_pages: Pages, cases: NCases,
              module_bytes: CodeBytes, table_bytes: TableBytesN,
              profile: Profile, profile_offset: ProfOff, profile_bins: NB,
              plan: PlanStats, groups: GroupMeta,
              certificate: Cert, cell_type: TypeJson, case_info: CaseMeta }.

%% ---------------------------------------------------------------------------
%% Table layout. Per unit: row index (u32 x Size+1, absolute addresses), row
%% totals (f64 x Size), outcomes (Stride bytes: f64 rate, i64 C, i64 D, and an
%% i32 copy-program index when the unit has several programs).

% pu(Unit, RowBase, TotBase, OutBase, Stride, MaxRow)
layout_groups(Groups, Off0, Placed, End) :- foldl(layout_group, Groups, Placed, Off0, End).
layout_group(Units, PUs, Off0, Off) :- foldl(layout_unit, Units, PUs, Off0, Off).

layout_unit(U, pu(U, RB, TB, OB, Stride, MaxRow), Off0, Off) :-
    U = u(_, _, Size, Rows, Progs, _),
    RB = Off0,
    TB is (RB + 4*(Size+1) + 7) // 8 * 8,
    OB is TB + 8*Size,
    ( Progs = [_] -> Stride = 24 ; Stride = 32 ),
    aggregate_all(sum(L), (member(_-Os, Rows), length(Os, L)), NOut),
    aggregate_all(max(L), (member(_-Os, Rows), length(Os, L)), MaxRow0),
    ( var(MaxRow0) -> MaxRow = 0 ; MaxRow = MaxRow0 ),
    Off is OB + Stride*NOut.

unit_data(pu(u(_,_,Size,Rows,_,_), RB, TB, OB, Stride, _), Bytes) :-
    row_index(0, Size, Rows, OB, Stride, Index),
    maplist(u32_bytes, Index, IB0), append(IB0, IB),
    Pad is TB - (RB + 4*(Size+1)), length(PadBytes, Pad), maplist(=(0), PadBytes),
    row_totals(0, Size, Rows, Totals),
    maplist(f64_bytes, Totals, TB0), append(TB0, TotBytes),
    findall(Bs, ( member(_-Os, Rows), member(o(R,Cb,Db,P), Os),
                  f64_bytes(R, RBs), u64_bytes(Cb, CBs), u64_bytes(Db, DBs),
                  ( Stride =:= 32 -> u64_bytes(P, PBs) ; PBs = [] ),
                  append([RBs, CBs, DBs, PBs], Bs) ), OBs0),
    append(OBs0, OBytes),
    append([IB, PadBytes, TotBytes, OBytes], Bytes).

% Total hazard of each row, summed in scan order (so the skip test u >= total
% agrees with scanning the row).
row_totals(K, Size, _, []) :- K >= Size, !.
row_totals(K, Size, Rows, [T|Ts]) :-
    ( Rows = [K-Os|Rows1] -> foldl([o(R,_,_,_),A0,A1]>>(A1 is A0+R), Os, 0.0, T) ; T = 0.0, Rows1 = Rows ),
    K1 is K+1, row_totals(K1, Size, Rows1, Ts).

row_index(K, Size, Rows, Addr, Stride, [Addr|Rest]) :-
    K =< Size,
    (   K =:= Size -> Rest = []
    ;   ( Rows = [K-Os|Rows1] -> length(Os, L) ; L = 0, Rows1 = Rows ),
        Addr1 is Addr + Stride*L, K1 is K+1,
        row_index(K1, Size, Rows1, Addr1, Stride, Rest) ).

dirs_bytes(Bytes) :-
    Dirs = [ [1-0, -1-0, 0-1, 0-(-1)],
             [1-0, -1-0, 0-1, 0-(-1), 1-(-1), -1-1],
             [1-0, -1-0, 0-1, 0-(-1), 1-1, 1-(-1), -1-1, -1-(-1)] ],
    findall(B, ( member(Ds, Dirs), length(Ds, N), P is 8-N, length(Pad, P),
                 maplist(=(0-0), Pad), append(Ds, Pad, Ds8),
                 member(X-Y, Ds8), member(V, [X,Y]),
                 V32 is V /\ 0xFFFFFFFF, u32_bytes(V32, B4), member(B, B4) ), Bytes).

%% ---------------------------------------------------------------------------
%% Dispatch on the top-level tags (A, or A and B): one br_table selects the
%% group; an illegal tag combination takes the default branch and fires nothing.

dispatch_code(Mode, none, [G], Tail, Body) :- !,
    group_code(Mode, G, B0), append(B0, Tail, Body).
dispatch_code(Mode, D, Placed, Tail, Body) :-
    ( D = a(TagW, Labels) -> Sel = [local_get(0), i64_const(TM), i64_and, i32_wrap_i64]
    ; D = ab(TagW, Labels),
      Sel = [local_get(0), i64_const(TM), i64_and, i32_wrap_i64, i32_const(TagW), i32_shl,
             local_get(1), i64_const(TM), i64_and, i32_wrap_i64, i32_or] ),
    TM is (1 << TagW) - 1,
    length(Placed, NG),
    maplist({Mode,Tail}/[G, C]>>(group_code(Mode, G, B0), append([B0, Tail, [return]], C)), Placed, Codes),
    append(Sel, [br_table(Labels, NG)], Selector),
    switch(Selector, Codes, Sw),
    append(Sw, Tail, Body).

% switch(+Selector, +Bodies, -Instrs): Selector leaves an index on the stack
% and ends in a br_table over 0..n-1 (n = default); each body runs, then
% falls out to the end of the switch.
switch(Selector, Bodies, [block(Out)]) :-
    length(Bodies, N),
    foldl({N}/[B, I-In, I1-[block(In)|B1]]>>( Depth is N - 1 - I, append(B, [br(Depth)], B1), I1 is I+1 ),
          Bodies, 0-Selector, _-Out).

group_code(Mode, PUs, Code) :-
    maplist(unit_code(Mode), PUs, Cs), append(Cs, Code).

%% ---------------------------------------------------------------------------
%% Code for one unit
%
% attempt locals:   0 a, 1 b, 2 u, 3 key, 4 p, 5 end, 6 total
% enumerate locals: 0 a, 1 b, 2 out, 3 key, 4 p, 5 end, 6 n, 7 addr

unit_code(Mode, PU, [block(Body)]) :-
    unit_pieces(Mode, PU, pieces(Prefix, LoopPre, Fire, LoopPost)),
    append([LoopPre, [if(Fire)], LoopPost], Loop0),
    ( Mode == attempt -> Loop = Loop0 ; append([LoopPre, Fire, LoopPost], Loop) ),
    append(Prefix, [loop(Loop)], Body).

unit_pieces(Mode, pu(u(t(MA,VA,MB,VB),Comps,Size,_,Progs,_), RB, TB, _, Stride, _),
            pieces(Prefix, LoopPre, Fire, LoopPost)) :-
    test_instrs(0, MA, VA, TA), test_instrs(1, MB, VB, TBi),
    key_instrs(Comps, KI0),
    % Memory safety for arbitrary (even illegal) state codes.
    foldl([k(_,_,W,_,_),P0,P1]>>(P1 is P0 << W), Comps, 1, Span),
    (   Span =< Size -> KI = KI0
    ;   append(KI0, [local_tee(3), i32_const(Size), i32_ge_u, br_if(0), local_get(3)], KI) ),
    RB4 is RB + 4,
    Row = [ local_get(3), i32_const(2), i32_shl, local_tee(4), i32_load(RB4), local_set(5),
            local_get(4), i32_load(RB), local_set(4) ],
    % Row-total skip: if u >= the row's total, nothing in this row fires.
    Skip = [ local_get(2), local_get(3), i32_const(3), i32_shl, f64_load(TB), local_tee(6),
             f64_ge, if([ local_get(2), local_get(6), f64_sub, local_set(2), br(1) ]) ],
    ( Mode == attempt -> Pre = Skip ; Pre = [] ),
    append([TA, TBi, KI, [local_set(3)], Pre, Row], Prefix),
    Advance = [ local_get(4), i32_const(Stride), i32_add, local_set(4), br(0) ],
    (   Mode == attempt
    ->  LoopPre = [ local_get(4), local_get(5), i32_ge_u, br_if(1),
                    local_get(2), local_get(4), f64_load(0), f64_sub, local_tee(2),
                    f64_const(0.0), f64_lt ],
        maplist(fire_attempt, Progs, FireBodies)
    ;   LoopPre = [ local_get(4), local_get(5), i32_ge_u, br_if(1),
                    local_get(2), local_get(6), i32_const(24), i32_mul, i32_add, local_set(7),
                    local_get(7), local_get(4), f64_load(0), f64_store(0) ],
        maplist(fire_enumerate, Progs, FireBodies0),
        FireBodies = FireBodies0 ),
    (   FireBodies = [F1] -> Fire0 = F1
    ;   length(FireBodies, NP), NP1 is NP - 1, numlist(0, NP1, Ls),
        switch([local_get(4), i32_load(24), br_table(Ls, NP1)], FireBodies, Fire0) ),
    (   Mode == attempt -> Fire = Fire0
    ;   append(Fire0, [local_get(6), i32_const(1), i32_add, local_set(6)], Fire) ),
    LoopPost = Advance.

fire_attempt(Copies, Body) :-
    copy_instrs(Copies, c, CC), copy_instrs(Copies, d, CD),
    append([ [i32_const(0), local_get(4), i64_load(8)], CC,
             [i64_store(0), i32_const(0), local_get(4), i64_load(16)], CD,
             [i64_store(8), i32_const(1), return] ], Body).

fire_enumerate(Copies, Body) :-
    copy_instrs(Copies, c, CC), copy_instrs(Copies, d, CD),
    append([ [local_get(7), local_get(4), i64_load(8)], CC,
             [i64_store(8), local_get(7), local_get(4), i64_load(16)], CD,
             [i64_store(16)] ], Body).

test_instrs(_, 0, _, []) :- !.
test_instrs(L, M, V, [local_get(L), i64_const(M), i64_and, i64_const(V), i64_ne, br_if(0)]).

key_instrs([], [i32_const(0)]).
key_instrs([K|Ks], Is) :-
    key_comp_instrs(K, I0),
    foldl([KC,A0,A]>>(key_comp_instrs(KC, I1), append([A0, I1, [i32_add]], A)), Ks, I0, Is).

key_comp_instrs(k(Src, Off, W, _, St), Is) :-
    src_local(Src, L), Mask is (1 << W) - 1,
    ( Off =:= 0 -> Sh = [] ; Sh = [i64_const(Off), i64_shr_u] ),
    ( St =:= 1 -> Mul = [] ; Mul = [i32_const(St), i32_mul] ),
    append([[local_get(L)], Sh, [i64_const(Mask), i64_and, i32_wrap_i64], Mul], Is).

src_local(a, 0).
src_local(b, 1).

copy_instrs(Copies, Dst, Is) :-
    findall(I, ( member(cp(Src, SO, W, Dst1, DO), Copies), Dst1 == Dst,
                 src_local(Src, L), Mask is (1 << W) - 1,
                 ( SO =:= 0 -> S1 = [] ; S1 = [i64_const(SO), i64_shr_u] ),
                 ( DO =:= 0 -> S2 = [] ; S2 = [i64_const(DO), i64_shl] ),
                 append([[local_get(L)], S1, [i64_const(Mask), i64_and], S2, [i64_or]], I) ), Iss),
    append(Iss, Is).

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

control(br(_)). control(br_if(_)). control(br_table(_,_)). control(return). control(call(1)).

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
run_body(GridOff, Bound, Profile, ProfOff, Body, StepPlain) :-
    dirs_base(DB),
    Scale is Bound * 2.0 ** -53,
    Exit = [ local_get(1), local_get(0), i32_ge_u, br_if(1) ],
    % Division-free bond selection. Draw 1: x = (lo32 * W) >> 32, y = (hi32 * H) >> 32.
    % Draw 2: direction = (lo32 * deg) >> 32 and u = M * (r >> 11) * 2^-53. The
    % direction's bits overlap only u's 21 least significant bits, so any
    % outcome probability moves by less than 2^-32 relative. Multiply-shift
    % bias is below W/2^32 per value. Periodic wrap by compare-and-subtract.
    StepPlain = [
             call(0), local_tee(9), i64_const(0xFFFFFFFF), i64_and,
             global_get(1), i64_extend_i32_u, i64_mul, i64_const(32), i64_shr_u, i32_wrap_i64,
             local_set(10),
             local_get(9), i64_const(32), i64_shr_u,
             global_get(2), i64_extend_i32_u, i64_mul, i64_const(32), i64_shr_u, i32_wrap_i64,
             local_set(11),
             call(0), local_tee(9), i64_const(0xFFFFFFFF), i64_and,
             global_get(3), i64_extend_i32_u, i64_mul, i64_const(32), i64_shr_u, i32_wrap_i64,
             local_set(3),
             local_get(11), global_get(1), i32_mul, local_get(10), i32_add, local_set(2),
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
             i32_add, local_set(4),
             local_get(2), i32_const(3), i32_shl, i64_load(GridOff), local_set(6),
             local_get(4), i32_const(3), i32_shl, i64_load(GridOff), local_set(7),
             local_get(6), local_get(7),
             local_get(9), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(Scale), f64_mul,
             call(1),
             if([ local_get(2), i32_const(3), i32_shl, i32_const(0), i64_load(0), i64_store(GridOff),
                  local_get(4), i32_const(3), i32_shl, i32_const(0), i64_load(8), i64_store(GridOff),
                  local_get(8), i32_const(1), i32_add, local_set(8) ]),
             local_get(1), i32_const(1), i32_add, local_set(1) ],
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
    Body = [ global_get(1), global_get(2), i32_mul, local_set(5),
             block([ loop(Step) ]),
             local_get(8) ].

%% ---------------------------------------------------------------------------
%% Resource certificate, computed on the emitted instructions.
%
% Worst case for one attempt(): every case passes its tests and scans its
% longest row without firing, then one outcome fires (the costliest fire).
% Per-iteration and per-case costs are static instruction counts.

certificate(Dispatch, Placed, StepPlain, Cert) :-
    ( Dispatch == none -> DCost = 0 ; Dispatch = a(_,_) -> DCost = 6 ; DCost = 12 ),
    aggregate_all(max(W), ( member(G, Placed), foldl(unit_cost, G, 0-0, Scan-MaxFire),
                            W is DCost + Scan + MaxFire + 2 ), Worst0),
    ( var(Worst0) -> Worst = 2 ; Worst = Worst0 ),
    instr_count(StepPlain, S0), next_instrs(NB), length(NB, LNB),
    Step is S0 + 2*LNB + 5,         % two RNG calls, loop exit test and back edge
    Total is Worst + Step,
    aggregate_all(max(M), (member(G, Placed), member(pu(_,_,_,_,_,M), G)), MaxRow0),
    ( var(MaxRow0) -> MaxRow = 0 ; MaxRow = MaxRow0 ),
    Cert = _{ unit: "wasm instructions executed (static count)",
              attempt_worst_case: Worst,
              per_attempt_overhead: Step,
              total_worst_case_per_attempt: Total,
              max_outcomes_per_row: MaxRow,
              runtime_recursion: 0, heap_allocation_per_attempt: 0,
              scratch_bytes: 16 }.

% Non-firing units stop at the row-total skip (prefix only); at most one unit
% scans a row, and it either fires or exits after MaxRow iterations.
unit_cost(PU, S0-F0, S-F) :-
    PU = pu(_,_,_,_,_,MaxRow),
    unit_pieces(attempt, PU, pieces(Prefix, LoopPre, Fire, LoopPost)),
    instr_count(Prefix, NP), instr_count(LoopPre, NB), instr_count(LoopPost, NA),
    worst_path(Fire, NF),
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

group_meta(PUs, _{ units: NU, unit_sizes: Sizes, origins: Os }) :-
    length(PUs, NU),
    findall(S, member(pu(u(_,_,S,_,_,_),_,_,_,_,_), PUs), Sizes),
    findall(O, member(pu(u(_,_,_,_,_,O),_,_,_,_,_), PUs), Os).

case_meta(case(Id,I,Line,_,KCs,Rows,Copies,info(Desc,KN,DN)), D) :-
    foldl([kc(_,_,_,R,_),P0,P1]>>(P1 is P0*R), KCs, 1, Size),
    aggregate_all(max(L), (member(_-Os, Rows), length(Os, L)), MaxRow),
    length(Rows, NR), length(Copies, NC), length(KCs, NK),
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
