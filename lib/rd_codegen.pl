:- module(rd_codegen, [ ir_wasm/3,        % +IR, -Bytes, -Meta
                        ct_json/2         % +CT, -Dict
                      ]).

/** <module> Lower the residual IR to a self-contained WebAssembly module.

Memory layout (bytes):
    0..15     attempt() output: C at 0, D at 8 (i64)
    64..255   neighbour offsets: 3 topologies x 8 directions x (dx,dy) i32
    256..     per case: row index (u32 x (TableSize+1), absolute addresses)
              then outcomes (f64 rate, i64 CBits, i64 DBits) = 24 bytes each
    Grid      one i64 per site, at an 8-aligned offset after the tables

Exports
    attempt(a,b,u) -> fired     u in [0,M); writes C,D at 0 and 8
    enumerate(a,b,out) -> n     all outcomes for (a,b), 24 bytes each
    run(n) -> events            n uniformized attempts on the grid
    configure(w,h,topology)     topology 0 = von Neumann (4), 1 = hex (6), 2 = Moore (8)
    seed(s), grid_ptr(), bound(), state_bits(), memory

Sampling: one splitmix64 draw picks an oriented bond (site, direction)
uniformly by the high 32 bits times the bond count; a second draw gives
u = M * (r >> 11) * 2^-53. Cases are scanned in order and u is decremented by
each enabled outcome's rate; the first outcome that takes u below zero fires.
This is the rejection-uniformization scheme of the report, with M certified by
the analyser to bound the total outgoing hazard of every (A,B).
*/

:- use_module(rd_wasm).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(aggregate)).

tables_base(256).
dirs_base(64).

ir_wasm(ir(CT, W, Cases, Bound, _Stats), Bytes, Meta) :-
    tables_base(TB),
    layout_cases(Cases, TB, Placed, End),
    GridOff is (End + 7) // 8 * 8,
    Pages is GridOff // 65536 + 1,
    maplist(case_data, Placed, DataLists), append(DataLists, TableBytes),
    dirs_bytes(DirBytes), dirs_base(DB),
    CT = ct(_, TopTagW, TopAlts), length(TopAlts, NTop),
    a_groups(TopTagW, NTop, Placed, Groups),
    dispatch(attempt, TopTagW, Groups, [i32_const(0)], AttemptBody),
    dispatch(enumerate, TopTagW, Groups, [local_get(6)], EnumBody),
    run_body(GridOff, Bound, RunBody),
    Types = [ func([], [i64]), func([i64,i64,f64],[i32]), func([i64,i64,i32],[i32]),
              func([i32],[i32]), func([i32,i32,i32],[]), func([i64],[]),
              func([],[i32]), func([],[f64]) ],
    next_instrs(NextBody),
    Funcs = [ fn(0, [i64], NextBody),
              fn(1, [i32,i32,i32,f64], AttemptBody),
              fn(2, [i32,i32,i32,i32,i32], EnumBody),
              fn(3, [i32,i32,i32,i32,i32,i64,i64,i32,i64,i32,i32,i32], RunBody),
              fn(4, [], [ local_get(0), global_set(1), local_get(1), global_set(2),
                          local_get(2), global_set(4),
                          i32_const(4), local_get(2), i32_const(1), i32_shl, i32_add, global_set(3) ]),
              fn(5, [], [ local_get(0), global_set(0) ]),
              fn(6, [], [ i32_const(GridOff) ]),
              fn(7, [], [ f64_const(Bound) ]),
              fn(6, [], [ i32_const(W) ]) ],
    Globals = [ global(i64, true, i64_const(0x853C49E6748FEA9B)),
                global(i32, true, i32_const(0)), global(i32, true, i32_const(0)),
                global(i32, true, i32_const(4)), global(i32, true, i32_const(0)) ],
    Exports = [ export(memory, memory, 0), export(attempt, func, 1), export(enumerate, func, 2),
                export(run, func, 3), export(configure, func, 4), export(seed, func, 5),
                export(grid_ptr, func, 6), export(bound, func, 7), export(state_bits, func, 8) ],
    Data = [ data(DB, DirBytes), data(TB, TableBytes) ],
    wasm_module_bytes(module(Types, Funcs, mem(Pages), Globals, Exports, Data), Bytes),
    certificate(Groups, Placed, RunBody, Cert),
    length(Bytes, CodeBytes),
    TableBytesN is End - TB,
    ct_json(CT, TypeJson),
    ct_count(CT, NStates),
    length(Cases, NCases),
    maplist(case_meta, Placed, CaseMeta),
    Meta = _{ format: "rd-wasm-v1", state_bits: W, states: NStates, bound: Bound,
              grid_offset: GridOff, initial_pages: Pages, cases: NCases,
              module_bytes: CodeBytes, table_bytes: TableBytesN,
              certificate: Cert, cell_type: TypeJson, case_info: CaseMeta }.

%% ---------------------------------------------------------------------------
%% Table layout

% placed(Case, RowBase, OutBase, TableSize, Rows, MaxRow)
layout_cases([], Off, [], Off).
layout_cases([C|Cs], Off0, [placed(C, RB, OB, Size, MaxRow)|Ps], End) :-
    C = case(_,_,_,_,KCs,Rows,_,_),
    foldl([kc(_,_,_,R,_),S0,S1]>>(S1 is S0*R), KCs, 1, Size),
    RB = Off0,
    totals_base(RB, Size, TB),
    OB is TB + 8*Size,
    aggregate_all(sum(L), (member(_-Os, Rows), length(Os, L)), NOut),
    aggregate_all(max(L), (member(_-Os, Rows), length(Os, L)), MaxRow),
    Off2 is OB + 24*NOut,
    layout_cases(Cs, Off2, Ps, End).

case_data(placed(case(_,_,_,_,_,Rows,_,_), RB, OB, Size, _), Bytes) :-
    row_index(0, Size, Rows, OB, Index),
    maplist(u32_bytes, Index, IB0), append(IB0, IB),
    totals_base(RB, Size, TB),
    Pad is TB - (RB + 4*(Size+1)), length(PadBytes, Pad), maplist(=(0), PadBytes),
    row_totals(0, Size, Rows, Totals),
    maplist(f64_bytes, Totals, TB0), append(TB0, TotBytes),
    findall(Bs, ( member(_-Os, Rows), member(o(R,Cb,Db), Os),
                  f64_bytes(R, RBs), u64_bytes(Cb, CBs), u64_bytes(Db, DBs),
                  append([RBs, CBs, DBs], Bs) ), OBs0),
    append(OBs0, OBytes),
    % Data segments are contiguous: this case's bytes start at RB.
    append([IB, PadBytes, TotBytes, OBytes], Bytes).

% Layout per case: row index (u32 x Size+1), row totals (f64 x Size), outcomes.
totals_base(RB, Size, TB) :- TB is (RB + 4*(Size+1) + 7) // 8 * 8.

% Total hazard of each row, summed in scan order (so a skip test u >= total
% agrees with scanning the row).
row_totals(K, Size, _, []) :- K >= Size, !.
row_totals(K, Size, Rows, [T|Ts]) :-
    ( Rows = [K-Os|Rows1] -> foldl([o(R,_,_),A0,A1]>>(A1 is A0+R), Os, 0.0, T) ; T = 0.0, Rows1 = Rows ),
    K1 is K+1, row_totals(K1, Size, Rows1, Ts).

% Absolute start address of each key's outcome run, plus one end sentinel.
row_index(K, Size, Rows, Addr, [Addr|Rest]) :-
    K =< Size,
    (   K =:= Size -> Rest = []
    ;   ( Rows = [K-Os|Rows1] -> length(Os, L) ; L = 0, Rows1 = Rows ),
        Addr1 is Addr + 24*L, K1 is K+1,
        row_index(K1, Size, Rows1, Addr1, Rest) ).

dirs_bytes(Bytes) :-
    Dirs = [ [1-0, -1-0, 0-1, 0-(-1)],
             [1-0, -1-0, 0-1, 0-(-1), 1-(-1), -1-1],
             [1-0, -1-0, 0-1, 0-(-1), 1-1, 1-(-1), -1-1, -1-(-1)] ],
    findall(B, ( member(Ds, Dirs), length(Ds, N), P is 8-N, length(Pad, P),
                 maplist(=(0-0), Pad), append(Ds, Pad, Ds8),
                 member(X-Y, Ds8), member(V, [X,Y]),
                 V32 is V /\ 0xFFFFFFFF, u32_bytes(V32, B4), member(B, B4) ), Bytes).

%% ---------------------------------------------------------------------------
%% Specialization on A: br_table on A's top-level tag selects the group of
%% cases whose A tests are compatible with that alternative. Cases whose A
%% pattern is a variable appear in every group. An out-of-range tag (illegal
%% code) takes the default branch and fires nothing.

a_groups(0, _, Placed, [Placed]) :- !.
a_groups(TagW, N, Placed, Groups) :-
    TM is (1 << TagW) - 1,
    N1 is N - 1,
    findall(G, ( between(0, N1, I),
                 include({TM,I}/[placed(case(_,_,_,tests(MA,VA,_,_),_,_,_,_),_,_,_,_)]>>(
                             MA /\ TM =:= 0 ; VA /\ TM =:= I), Placed, G) ), Groups).

dispatch(Mode, 0, [G], Tail, Body) :- !,
    maplist(case_code(Mode), G, Bs), append(Bs, B0), append(B0, Tail, Body).
dispatch(Mode, TagW, Groups, Tail, Body) :-
    TM is (1 << TagW) - 1,
    length(Groups, N), N1 is N - 1, numlist(0, N1, Labels),
    Inner0 = [local_get(0), i64_const(TM), i64_and, i32_wrap_i64, br_table(Labels, N)],
    foldl({Mode,Tail}/[G, In, [block(In)|Code]]>>(
              maplist(case_code(Mode), G, Bs), append(Bs, B0),
              append([B0, Tail, [return]], Code)),
          Groups, Inner0, InnerN),
    Body = [block(InnerN)|Tail].

%% ---------------------------------------------------------------------------
%% Code for one case
%
% attempt locals:   0 a, 1 b, 2 u, 3 key, 4 p, 5 end
% enumerate locals: 0 a, 1 b, 2 out, 3 key, 4 p, 5 end, 6 n, 7 addr

case_code(Mode, placed(case(_,_,_,tests(MA,VA,MB,VB),KCs,_,Copies,_), RB, _, Size, _), [block(Body)]) :-
    test_instrs(0, MA, VA, TA), test_instrs(1, MB, VB, TBi),
    key_instrs(KCs, KI0),
    % Memory safety for arbitrary (even illegal) state codes: a key whose
    % masked components exceed their radix must not index past the table.
    foldl([kc(_,_,W,_,_),P0,P1]>>(P1 is P0 << W), KCs, 1, Span),
    (   Span =< Size -> KI = KI0
    ;   append(KI0, [local_tee(3), i32_const(Size), i32_ge_u, br_if(0), local_get(3)], KI) ),
    RB4 is RB + 4,
    Row = [ local_get(3), i32_const(2), i32_shl, local_tee(4), i32_load(RB4), local_set(5),
            local_get(4), i32_load(RB), local_set(4) ],
    copy_instrs(Copies, c, CC), copy_instrs(Copies, d, CD),
    totals_base(RB, Size, TB),
    % Row-total skip: if u >= the row's total hazard, no outcome of this row
    % fires; subtract the total and go to the next case without scanning.
    Skip = [ local_get(2), local_get(3), i32_const(3), i32_shl, f64_load(TB), local_tee(6),
             f64_ge, if([ local_get(2), local_get(6), f64_sub, local_set(2), br(1) ]) ],
    (   Mode == attempt
    ->  Fire = [ i32_const(0), local_get(4), i64_load(8) | CC1 ],
        append(CC, [i64_store(0), i32_const(0), local_get(4), i64_load(16) | CD1], CC1),
        append(CD, [i64_store(8), i32_const(1), return], CD1),
        Loop = [ local_get(4), local_get(5), i32_ge_u, br_if(1),
                 local_get(2), local_get(4), f64_load(0), f64_sub, local_tee(2),
                 f64_const(0.0), f64_lt, if(Fire),
                 local_get(4), i32_const(24), i32_add, local_set(4), br(0) ]
    ;   append([ [ local_get(2), local_get(6), i32_const(24), i32_mul, i32_add, local_set(7),
                   local_get(7), local_get(4), f64_load(0), f64_store(0),
                   local_get(7), local_get(4), i64_load(8) ], CC,
                 [ i64_store(8), local_get(7), local_get(4), i64_load(16) ], CD,
                 [ i64_store(16), local_get(6), i32_const(1), i32_add, local_set(6) ] ], Emit),
        append([ [local_get(4), local_get(5), i32_ge_u, br_if(1)], Emit,
                 [local_get(4), i32_const(24), i32_add, local_set(4), br(0)] ], Loop) ),
    ( Mode == attempt -> Pre = Skip ; Pre = [] ),
    append([TA, TBi, KI, [local_set(3)], Pre, Row, [loop(Loop)]], Body).

test_instrs(_, 0, _, []) :- !.
test_instrs(L, M, V, [local_get(L), i64_const(M), i64_and, i64_const(V), i64_ne, br_if(0)]).

key_instrs([], [i32_const(0)]).
key_instrs([K|Ks], Is) :-
    key_comp_instrs(K, I0),
    foldl([KC,A0,A]>>(key_comp_instrs(KC, I1), append([A0, I1, [i32_add]], A)), Ks, I0, Is).

key_comp_instrs(kc(Src, Off, W, _, St), Is) :-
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
%% splitmix64 and the simulation loop

next_instrs([ global_get(0), i64_const(0x9E3779B97F4A7C15), i64_add, global_set(0),
              global_get(0), local_tee(0), local_get(0), i64_const(30), i64_shr_u, i64_xor,
              i64_const(0xBF58476D1CE4E5B9), i64_mul, local_tee(0),
              local_get(0), i64_const(27), i64_shr_u, i64_xor,
              i64_const(0x94D049BB133111EB), i64_mul, local_tee(0),
              local_get(0), i64_const(31), i64_shr_u, i64_xor ]).

% run locals: 0 n, 1 i, 2 site, 3 dir, 4 j, 5 cells, 6 a, 7 b, 8 ev, 9 r, 10 x, 11 y, 12 dbase
run_body(GridOff, Bound, Body) :-
    dirs_base(DB),
    Scale is Bound * 2.0 ** -53,
    Body = [ global_get(1), global_get(2), i32_mul, local_set(5),
             block([ loop(Step) ]),
             local_get(8) ],
    Step = [ local_get(1), local_get(0), i32_ge_u, br_if(1),
             % oriented bond index = ((r >> 32) * (cells*deg)) >> 32
             call(0), i64_const(32), i64_shr_u,
             local_get(5), global_get(3), i32_mul, i64_extend_i32_u, i64_mul,
             i64_const(32), i64_shr_u, i32_wrap_i64, local_tee(2),
             global_get(3), i32_rem_u, local_set(3),
             local_get(2), global_get(3), i32_div_u, local_set(2),
             local_get(2), global_get(1), i32_rem_u, local_set(10),
             local_get(2), global_get(1), i32_div_u, local_set(11),
             global_get(4), i32_const(6), i32_shl, local_get(3), i32_const(3), i32_shl, i32_add,
             local_set(12),
             % j = ((y + dy + H) % H) * W + (x + dx + W) % W
             local_get(11), local_get(12), i32_load(DB+4), i32_add, global_get(2), i32_add,
             global_get(2), i32_rem_u, global_get(1), i32_mul,
             local_get(10), local_get(12), i32_load(DB), i32_add, global_get(1), i32_add,
             global_get(1), i32_rem_u, i32_add, local_set(4),
             local_get(2), i32_const(3), i32_shl, i64_load(GridOff), local_set(6),
             local_get(4), i32_const(3), i32_shl, i64_load(GridOff), local_set(7),
             local_get(6), local_get(7),
             call(0), i64_const(11), i64_shr_u, f64_convert_i64_u, f64_const(Scale), f64_mul,
             call(1),
             if([ local_get(2), i32_const(3), i32_shl, i32_const(0), i64_load(0), i64_store(GridOff),
                  local_get(4), i32_const(3), i32_shl, i32_const(0), i64_load(8), i64_store(GridOff),
                  local_get(8), i32_const(1), i32_add, local_set(8) ]),
             local_get(1), i32_const(1), i32_add, local_set(1),
             br(0) ].

%% ---------------------------------------------------------------------------
%% Resource certificate, computed on the emitted instructions.
%
% Worst case for one attempt(): every case passes its tests and scans its
% longest row without firing, then one outcome fires (the costliest fire).
% Per-iteration and per-case costs are static instruction counts.

certificate(Groups, Placed, RunBody, Cert) :-
    aggregate_all(max(W), ( member(G, Groups), foldl(case_cost, G, 0-0, Scan-MaxFire),
                            W is Scan + MaxFire + 8 ), Worst),
    run_step_cost(RunBody, Step), Total is Worst + Step,
    aggregate_all(max(M), member(placed(_,_,_,_,M), Placed), MaxRow0),
    ( var(MaxRow0) -> MaxRow = 0 ; MaxRow = MaxRow0 ),
    Cert = _{ unit: "wasm instructions executed (static count)",
              attempt_worst_case: Worst,
              per_attempt_overhead: Step,
              total_worst_case_per_attempt: Total,
              max_outcomes_per_row: MaxRow,
              runtime_recursion: 0, heap_allocation_per_attempt: 0,
              scratch_bytes: 16 }.

case_cost(P, S0-F0, S-F) :-
    P = placed(_,_,_,_,MaxRow),
    case_code(attempt, P, [block(Body)]),
    append(Prefix, [loop(Loop)], Body),
    instr_count(Prefix, NP),
    append(Before, [if(Fire)|After], Loop),
    instr_count(Before, NB), instr_count(After, NA),
    instr_count(Fire, NF),
    Iter is NB + 1 + NA,
    % Non-firing cases stop at the row-total skip (prefix only); at most one
    % case scans a row, and it either fires or exits after MaxRow iterations.
    S is S0 + 1 + NP,
    F is max(F0, 1 + MaxRow*Iter + 4 + NF).

run_step_cost(RunBody, N) :-
    member(block([loop(Step)]), RunBody), !,
    instr_count(Step, N).

case_meta(placed(case(Id,I,Line,_,KCs,Rows,Copies,info(Desc,KN,DN)), _, _, Size, MaxRow), D) :-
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
    foldl([H, K0, K1]>>(format(atom(H), '$~w', [K0]), K1 is K0+1), Hs, N0, N).

field_json(fld(Hs, Off, sub(CT)), _{ holes: Hs, offset: Off, sub: J }) :- ct_json(CT, J).
field_json(fld(Hs, Off, joint(W, Ts)), _{ holes: Hs, offset: Off, width: W, tuples: TS }) :-
    maplist([T, TSs]>>maplist([X,Y]>>format(string(Y),'~w',[X]), T, TSs), Ts, TS).
