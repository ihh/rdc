:- module(rd_ir, [ ir_dispatch/5,      % +Mode, +Dispatch, +Placed, +Tail, -Prog
                   ir_group/3,         % +Mode, +PlacedUnits, -Units
                   ir_lower/2,         % +Stmts, -Instrs
                   ir_lower_expr/2,    % +Expr, -Instrs
                   ir_unit_shape/2,    % +Unit, -shape(NP, NB, NA, NF, MaxRow)
                   ir_units/2          % +Prog, -Units (in program order)
                 ]).

/** <module> The pair program as an IR: a small register machine.

The attempt function of a module (and its enumerate and pair_total
variants) is a program for a register machine with no calls and no
unbounded loops. It is built here from the planned units (rd_units,
rd_codegen layout_groups) and lowered to WebAssembly by ir_lower/2. The
lowering is exact: the instructions are those the code generator wrote
before the IR existed, byte for byte, which the byte-identity check over
the bundled models confirms (spec/rdc-spec.tex, "The pair IR").

Registers are numbered as the locals of the function they lower to. In
attempt: r0 = a, r1 = b (word 0 of each cell, i64), r2 = u (f64), r3 the
key, r4 the current entry's address, r5 the row's end, r6 a scratch f64
(the row total), r7 and up scratch. In enumerate r2 is the output
address, r6 the count; in pair_total r6 is the sum.

Statements (a program is a list of them):

  switch(Sel, Labels, Default, Arms)   Sel an i32 expression; arm
                                       nth0(I, Labels) runs (Default if Sel
                                       is past the labels), then control
                                       continues after the switch
  unit(PU, Mode, Body)                 a scope: exit leaves it. PU is the
                                       placed unit (its tables), for the
                                       analyses
  guard(Src, Mask, Val)                exit the unit unless Src /\ Mask == Val
                                       (Src a or b, all its words)
  key(Expr, Check)                     r3 := Expr; Check = below(N): exit the
                                       unit if r3 >= N
  row(RB)                              r4 := index[r3], r5 := index[r3 + 1]
                                       (the row index table at RB)
  walk(Stride, MaxRow, Body)           for r4 from r4 below r5 by Stride: Body
                                       (at most MaxRow times)
  draw(Rate, Fire)                     r2 := r2 - Rate; if r2 < 0, Fire
  if(Cond, Then)                       Cond an i32
  set(R, Expr)                         register R := Expr
  store(Op, Off, Addr, Expr)           memory[Addr + Off] := Expr (Op the
                                       width, e.g. i64_store; Off wide(c|d,
                                       W): the scratch of word W of a wide
                                       outcome)
  exit                                 leave the unit
  ret(Expr)                            return Expr from the function
  value(Expr)                          the function's result, at its end
  effect(Kind, Prog)                   a side effect of firing an outcome on
                                       the kernel's state (terminal meters,
                                       cursors, bond partners, clocks): see
                                       effect_instrs/3

Expressions:

  c(Type, V)                  constant (Type i32, i64, f64)
  reg(R)                      register
  tee(R, E)                   R := E, and its value
  in(Src)                     word 0 of a (r0) or b (r1)
  field(Src, Off, W, Type)    bits Off .. Off + W - 1 of the cell, as Type
  op(Op, Args)                an ALU operation (a WebAssembly opcode: add,
                              sub, mul, and, or, shifts, comparisons,
                              conversions, select)
  tload(Table, Index)         a table entry: cmap(Base, Bytes, Classes) (a
                              class map), dtab(Base, Values) (a derived
                              key's per-field table), totals(Base) (row
                              totals, f64)
  ent(Type, Off)              a field of the current entry (at r4 + Off)
  mem(Op, Off, Addr)          a load from memory (Op e.g. f64_load)
  glob(G)                     a global of the kernel (the time, the
                              piecewise-linear segment and the time in it)
  trig(sin|cos, M)            sin(M w t), cos(M w t) at the current time,
                              which the kernel keeps (harmonic mode)
  call(F, Args)               an intrinsic: 0 the uniform generator, 23 a
                              time-dependent rate at the current time
  pmap(Src, Off, W, Packed, Mode)
                              a port's carried code: 4 bits of the packed
                              constant at the field's value; 15 means the
                              outcome cannot happen (attempt returns 0,
                              enumerate lists the outcome with rate 0)
  do(Stmts, E)                Stmts, then E
*/

:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(rd_wasm, [instr_count/2]).

%% ---------------------------------------------------------------------------
%% Building the IR from the planned units

%!  ir_dispatch(+Mode, +Dispatch, +Placed, +Tail, -Prog) is det.
%   Mode attempt, enumerate or total; Dispatch none | a(TagW, Labels) |
%   ab(TagW, Labels); Placed the placed groups; Tail the expression the
%   function returns after a group (open: none, control falls through).
ir_dispatch(Mode, none, [G], Tail, Prog) :- !,
    ir_group(Mode, G, Ss),
    ( Tail == open -> Prog = Ss ; append(Ss, [value(Tail)], Prog) ).
ir_dispatch(Mode, D, Placed, Tail, Prog) :-
    dispatch_sel(D, Sel, Labels),
    length(Placed, NG),
    maplist(ir_arm(Mode, Tail), Placed, Arms),
    (   Tail == open -> Prog = [switch(Sel, Labels, NG, Arms)]
    ;   Prog = [switch(Sel, Labels, NG, Arms), value(Tail)] ).

ir_arm(Mode, Tail, G, Arm) :-
    ir_group(Mode, G, Ss),
    ( Tail == open -> Arm = Ss ; append(Ss, [ret(Tail)], Arm) ).

% the tag of a (and of b), as the index of the dispatch
dispatch_sel(a(TagW, Labels), op(i32_wrap_i64, [op(i64_and, [in(a), c(i64, TM)])]), Labels) :-
    TM is (1 << TagW) - 1.
dispatch_sel(ab(TagW, Labels),
             op(i32_or, [op(i32_shl, [op(i32_wrap_i64, [op(i64_and, [in(a), c(i64, TM)])]), c(i32, TagW)]),
                         op(i32_wrap_i64, [op(i64_and, [in(b), c(i64, TM)])])]), Labels) :-
    TM is (1 << TagW) - 1.

ir_group(Mode, PUs, Units) :- maplist(ir_unit(Mode), PUs, Units).

% pair_total: the unit's row total for (a, b) added to r6; a unit whose
% outcomes carry ports through computed copies walks its row and adds the
% rate of each outcome whose copies are valid for (a, b)
ir_unit(total, PU, unit(PU, total, Body)) :-
    PU = pu(U, RB, _, _, Stride, MaxRow),
    U = u(t(MA,VA,MB,VB), Comps, Size, _, Progs, _),
    member(P0, Progs), memberchk(mp(_,_,_,_,_,_,_), P0), !,
    key_stmt(Comps, Size, Key),
    maplist(prog_valid(7), Progs, Valids),
    prog_select(Valids, Valid),
    append(Valid, [if(reg(7), [set(6, op(f64_add, [reg(6), ent(f64, 0)]))])], WBody),
    Body = [guard(a, MA, VA), guard(b, MB, VB), Key, row(RB), walk(Stride, MaxRow, WBody)].
ir_unit(total, PU, unit(PU, total, Body)) :- !,
    PU = pu(U, _, TB, _, _, _),
    U = u(t(MA,VA,MB,VB), Comps, Size, _, _, _),
    key_stmt(Comps, Size, Key),
    Body = [guard(a, MA, VA), guard(b, MB, VB), Key, set(6, op(f64_add, [reg(6), tload(totals(TB), reg(3))]))].
ir_unit(Mode, PU, unit(PU, Mode, Body)) :-
    PU = pu(U, RB, _, _, Stride, MaxRow),
    U = u(t(MA,VA,MB,VB), Comps, Size, _, Progs, _),
    nb_getval(rd_words, NW), XB is Stride - 16 * (NW - 1),
    key_stmt(Comps, Size, Key),
    rate_exprs(Mode, PU, Total, Rate0),
    (   Mode == attempt, member(P0, Progs), memberchk(mp(_,_,_,_,_,_,_), P0)
    ->  % (rates counted only where the copies are valid: r16)
        maplist(prog_valid(16), Progs, Vs), prog_select(Vs, VSel),
        Rate = op(f64_mul, [Rate0, op(f64_convert_i32_u, [do(VSel, reg(16))])]),
        Pre = []
    ;   Rate = Rate0,
        (   Mode == attempt
        ->  Pre = [if(op(f64_ge, [reg(2), tee(6, Total)]), [set(2, op(f64_sub, [reg(2), reg(6)])), exit])]
        ;   Pre = [] ) ),
    (   Mode == attempt
    ->  maplist(fire_attempt(XB), Progs, Fires),
        prog_select(Fires, Fire0),
        (   timed_unit(U), \+ rd_codegen:vector_unit(U)
        ->  thinned(Fire0, Fire)
        ;   Fire = Fire0 ),
        WBody = [draw(Rate, Fire)]
    ;   maplist(fire_enumerate(XB), Progs, Fires),
        prog_select(Fires, Fire0),
        append(Fire0, [set(6, op(i32_add, [reg(6), c(i32, 1)]))], Fire),
        rd_codegen:enum_entry(ES),
        (   timed_unit(U), \+ rd_codegen:vector_unit(U)
        ->  % (a time-dependent outcome lists its rate now; r8 its expression)
            LRate = op(select, [ent(f64, 0), call(23, [tee(8, ent(i32, 28)), glob(9)]), op(i32_eqz, [reg(8)])])
        ;   LRate = Rate ),
        WBody = [ set(7, op(i32_add, [reg(2), op(i32_mul, [reg(6), c(i32, ES)])])),
                  store(f64_store, 0, reg(7), LRate) | Fire ] ),
    append([[guard(a, MA, VA), guard(b, MB, VB), Key], Pre, [row(RB), walk(Stride, MaxRow, WBody)]], Body).

timed_unit(U) :- rd_codegen:unit_timed(U).

% the row total (attempt's skip) and an entry's rate, now: a constant, the
% value and slope of the current segment (piecewise-linear mode), or a
% harmonic sum (harmonic mode)
rate_exprs(Mode, pu(U, _, TB, _, Stride, _), Total, Rate) :-
    ( Mode == attempt -> Tmp = 7 ; Tmp = 8 ),
    (   rd_codegen:pl_unit(U)
    ->  TotW is Stride - 32, TB8 is TB + 8,
        Total = op(f64_add, [ mem(f64_load, TB, tee(7, op(i32_add, [op(i32_mul, [reg(3), c(i32, TotW)]), glob(21)]))),
                              op(f64_mul, [mem(f64_load, TB8, reg(7)), glob(16)]) ]),
        Rate = op(f64_add, [ mem(f64_load, 32, tee(Tmp, op(i32_add, [reg(4), glob(21)]))),
                             op(f64_mul, [mem(f64_load, 40, reg(Tmp)), glob(16)]) ])
    ;   rd_codegen:harmonic_unit(U)
    ->  nb_getval(rd_harmonics, HK), TotW is 8*(2*HK + 1),
        numlist(1, HK, Ms),
        foldl({TB}/[M, A0, A]>>( sc_exprs(M, SM, CM), OB is TB + 16*M - 8, OC is OB + 8,
                                 A = op(f64_add, [op(f64_add, [A0, op(f64_mul, [mem(f64_load, OB, reg(7)), SM])]),
                                                  op(f64_mul, [mem(f64_load, OC, reg(7)), CM])]) ),
              Ms, mem(f64_load, TB, tee(7, op(i32_mul, [reg(3), c(i32, TotW)]))), Total),
        foldl([M, A0, A]>>( sc_exprs(M, SM, CM), OB is 16 + 16*M, OC is OB + 8,
                            A = op(f64_add, [op(f64_add, [A0, op(f64_mul, [ent(f64, OB), SM])]),
                                             op(f64_mul, [ent(f64, OC), CM])]) ),
              Ms, ent(f64, 0), Rate)
    ;   Total = tload(totals(TB), reg(3)),
        Rate = ent(f64, 0) ).

% sin(m W t), cos(m W t), which the kernel keeps
sc_exprs(M, trig(sin, M), trig(cos, M)).

% one program's code, or a switch on the entry's program index (+24)
prog_select([P], P) :- !.
prog_select(Ps, [switch(ent(i32, 24), Ls, NP1, Ps)]) :-
    length(Ps, NP), NP1 is NP - 1, numlist(0, NP1, Ls).

% the key: the components summed, each a field (through its class map),
% or a derived component (a sum of per-field tables, through its class
% map), times its stride; checked against the table's size when the
% largest key the components can form is past it
key_stmt(Comps, Size, key(E, Check)) :-
    key_expr(Comps, E),
    rd_codegen:comps_span(Comps, Span),
    ( Span =< Size -> Check = none ; Check = below(Size) ).

key_expr([], c(i32, 0)).
key_expr([K|Ks], E) :-
    comp_expr(K, E0),
    foldl([KC, A0, A]>>( comp_expr(KC, E1), A = op(i32_add, [A0, E1]) ), Ks, E0, E).

comp_expr(dk(Ts, _, St, M), E) :- !,
    maplist([t(Src, Off, W, Vs, Base), T]>>( T = tload(dtab(Base, Vs), field(Src, Off, W, i32)) ), Ts, [T0|Tss]),
    foldl([T1, A0, A]>>( A = op(i32_add, [A0, T1]) ), Tss, T0, Sum),
    class_expr(M, Sum, C), stride_expr(St, C, E).
comp_expr(k(Src, Off, W, _, St, M), E) :-
    class_expr(M, field(Src, Off, W, i32), C), stride_expr(St, C, E).

class_expr(map(Cls, _, Base, Bytes), X, tload(cmap(Base, Bytes, Cls), X)) :- !.
class_expr(_, X, X).
stride_expr(1, X, X) :- !.
stride_expr(St, X, op(i32_mul, [X, c(i32, St)])).

% an outcome's computed copies all valid for (a, b): register V, 1 or 0
prog_valid(V, Copies, [set(V, c(i32, 1)) | Ss]) :-
    findall(set(V, op(i32_and, [op(i64_ne, [op(i64_and, [op(i64_shr_u, [c(i64, PS), op(i64_shl, [op(i64_and, [S, c(i64, Mask)]), c(i64, 2)])]),
                                                       c(i64, 15)]), c(i64, 15)]), reg(V)])),
            ( member(mp(Src, SO, W, _, _, _, Packed), Copies), Mask is (1 << W) - 1, rd_codegen:signed64(Packed, PS),
              ( SO =:= 0 -> S = in(Src) ; S = op(i64_shr_u, [in(Src), c(i64, SO)]) ) ), Ss).

% Firing: the outcome's words of C and D (stored word plus copies) to
% scratch 0 and 8, its further words, its effects, and 1
fire_attempt(XB, Copies, Body) :-
    copy_expr(Copies, c, attempt, 0, ent(i64, 8), CE),
    copy_expr(Copies, d, attempt, 0, ent(i64, 16), DE),
    extra_words(attempt, XB, Copies, XW),
    Effects = [ effect(bond_check, Copies), effect(gain, Copies), effect(all_gain, Copies), effect(unlatch, Copies),
                effect(remove, Copies), effect(swap, Copies), effect(reset, Copies), effect(bond_write, Copies) ],
    append([ [store(i64_store, 0, c(i32, 0), CE), store(i64_store, 8, c(i32, 0), DE)], XW, Effects, [ret(c(i32, 1))] ], Body).

% a time-dependent outcome: the stored rate is its bound U; the chosen
% outcome fires with probability r(now) / U, else nothing happens
% (r7 its expression index, 0 for a constant rate)
thinned(Fire, [ if(tee(7, ent(i32, 28)),
                   [ if(op(f64_le, [ call(23, [reg(7), glob(9)]),
                                     op(f64_mul, [ op(f64_mul, [ op(f64_convert_i64_u, [op(i64_shr_u, [call(0, []), c(i64, 11)])]),
                                                                 c(f64, 1.1102230246251565e-16) ]),
                                                   ent(f64, 0) ]) ]),
                        [ret(c(i32, 0))]) ]) | Fire ]).

fire_enumerate(XB, Copies, Body) :-
    copy_expr(Copies, c, enumerate, 0, ent(i64, 8), CE),
    copy_expr(Copies, d, enumerate, 0, ent(i64, 16), DE),
    extra_words(enumerate, XB, Copies, XW),
    nb_getval(rd_words, K), DO is 8 + 8 * K,
    append([store(i64_store, 8, reg(7), CE), store(i64_store, DO, reg(7), DE)], XW, Body).

% word Wd of output Dst: Base plus each copy into it, shifted into place
copy_expr(Copies, Dst, Mode, Wd, Base, E) :-
    findall(X, ( member(cp(Src, SO1, W1, Dst1, DO1), Copies), Dst1 == Dst,
                 rd_codegen:copy_segment(SO1, W1, DO1, SO, W, DO0), DO0 // 64 =:= Wd,
                 DO is DO0 mod 64,
                 F0 = field(Src, SO, W, i64),
                 % (a wide state with r/6: B's word 0 carries the direction in
                 % bits 61..63; a copy of a whole state leaves them out)
                 (   Src == b, SO < 64, SO + W > 61, nb_current(rd_dir_bits, true), \+ nb_getval(rd_words, 1)
                 ->  DM is ((1 << W) - 1) /\ \ ((7 << 61) >> SO), F = op(i64_and, [F0, c(i64, DM)])
                 ;   F = F0 ),
                 shifted(DO, F, X) ), Xs),
    findall(X, ( member(mp(Src, SO, W, Dst1, DO, _, Packed), Copies), Dst1 == Dst, Wd =:= 0,
                 ( SO + W =< 64, DO + W =< 64 -> true ; rd_load:rd_error(port_outside_word_0, mp(Src, SO, W, Dst, DO)) ),
                 shifted(DO, pmap(Src, SO, W, Packed, Mode), X) ), Ys),
    append(Xs, Ys, Zs),
    foldl([Z, A0, A]>>( A = op(i64_add, [A0, Z]) ), Zs, Base, E).

shifted(0, F, F) :- !.
shifted(DO, F, op(i64_shl, [F, c(i64, DO)])).

% wide cells: an outcome's words past the first (at XB in its entry, C's
% then D's), each its stored word plus the copies into it; attempt writes
% them to the scratch words, enumerate after word 0 of C and of D
extra_words(Mode, XB, Copies, Ss) :-
    nb_getval(rd_words, K),
    (   K =:= 1 -> Ss = []
    ;   K1 is K - 1,
        findall(S, ( between(1, K1, Wd), member(Dst-Base, [c-0, d-1]),
                     LO is XB + 8 * (Base * K1 + Wd - 1),
                     copy_expr(Copies, Dst, Mode, Wd, ent(i64, LO), E),
                     (   Mode == attempt
                     ->  S = store(i64_store, wide(Dst, Wd), c(i32, 0), E)
                     ;   SO is 8 + 8 * (Base * K + Wd),
                         S = store(i64_store, SO, reg(7), E) ) ), Ss) ).

%% ---------------------------------------------------------------------------
%% Lowering to WebAssembly

%!  ir_lower(+Stmts, -Instrs) is det.
ir_lower(Ss, Is) :- lower_stmts(Ss, 0, Is).

lower_stmts([], _, []).
lower_stmts([S|Ss], D, Is) :-
    lower_stmt(S, D, I0), lower_stmts(Ss, D, I1), append(I0, I1, Is).

% D: the depth of the current code below the innermost unit's block
lower_stmt(switch(Sel, Labels, Default, Arms), D, Is) :- !,
    ir_lower_expr(Sel, SelIs),
    maplist({D}/[A, C]>>lower_stmts(A, D, C), Arms, Codes),   % (arms only return or exit by ret)
    append(SelIs, [br_table(Labels, Default)], Selector),
    rd_codegen:switch(Selector, Codes, Is).
lower_stmt(unit(_, _, Body), _, [block(Is)]) :- !, lower_stmts(Body, 0, Is).
lower_stmt(guard(Src, M, V), _, Is) :- !, rd_codegen:src_local(Src, L), rd_codegen:test_instrs(L, M, V, Is).
lower_stmt(key(E, Check), _, Is) :- !,
    ir_lower_expr(E, EIs),
    (   Check = below(Size)
    ->  append(EIs, [local_tee(3), i32_const(Size), i32_ge_u, br_if(0), local_get(3), local_set(3)], Is)
    ;   append(EIs, [local_set(3)], Is) ).
lower_stmt(row(RB), _, [ local_get(3), i32_const(2), i32_shl, local_tee(4), i32_load(RB4), local_set(5),
                         local_get(4), i32_load(RB), local_set(4) ]) :- !,
    RB4 is RB + 4.
lower_stmt(walk(Stride, _, Body), D, [loop(Is)]) :- !,
    D1 is D + 1,
    lower_stmts(Body, D1, BIs),
    append([ [local_get(4), local_get(5), i32_ge_u, br_if(D1)], BIs,
             [local_get(4), i32_const(Stride), i32_add, local_set(4), br(0)] ], Is).
lower_stmt(draw(Rate, Fire), D, Is) :- !,
    ir_lower_expr(Rate, RIs), D1 is D + 1, lower_stmts(Fire, D1, FIs),
    append([[local_get(2)], RIs, [f64_sub, local_tee(2), f64_const(0.0), f64_lt, if(FIs)]], Is).
lower_stmt(if(C, T), D, Is) :- !,
    ir_lower_expr(C, CIs), D1 is D + 1, lower_stmts(T, D1, TIs), append(CIs, [if(TIs)], Is).
lower_stmt(set(R, E), _, Is) :- !, ir_lower_expr(E, EIs), append(EIs, [local_set(R)], Is).
lower_stmt(store(Op, wide(Dst, Wd), A, E), D, Is) :- !,     % (the scratch words of wide outcomes)
    nb_getval(rd_wide, wide(XC, XD, _)),
    ( Dst == c -> SO is XC + 8 * (Wd - 1) ; SO is XD + 8 * (Wd - 1) ),
    lower_stmt(store(Op, SO, A, E), D, Is).
lower_stmt(store(Op, Off, A, E), _, Is) :- !,
    ir_lower_expr(A, AIs), ir_lower_expr(E, EIs), St =.. [Op, Off], append([AIs, EIs, [St]], Is).
lower_stmt(exit, D, [br(D)]) :- !.
lower_stmt(ret(E), _, Is) :- !, ir_lower_expr(E, EIs), append(EIs, [return], Is).
lower_stmt(value(E), _, Is) :- !, ir_lower_expr(E, Is).
lower_stmt(effect(K, P), _, Is) :- !, effect_instrs(K, P, Is).
lower_stmt(S, _, _) :- throw(rd(unknown_ir_statement, S)).

%!  ir_lower_expr(+Expr, -Instrs) is det.
ir_lower_expr(c(i32, V), [i32_const(V)]) :- !.
ir_lower_expr(c(i64, V), [i64_const(V)]) :- !.
ir_lower_expr(c(f64, V), [f64_const(V)]) :- !.
ir_lower_expr(reg(R), [local_get(R)]) :- !.
ir_lower_expr(tee(R, E), Is) :- !, ir_lower_expr(E, EIs), append(EIs, [local_tee(R)], Is).
ir_lower_expr(in(Src), [local_get(L)]) :- !, rd_codegen:src_local(Src, L).
ir_lower_expr(field(Src, Off, W, i64), Is) :- !, rd_codegen:field_i64(Src, Off, W, Is).
ir_lower_expr(field(Src, Off, W, i32), Is) :- !, rd_codegen:field_i32(Src, Off, W, Is).
ir_lower_expr(op(Op, Args), Is) :- !,
    maplist(ir_lower_expr, Args, AIss), append(AIss, AIs), append(AIs, [Op], Is).
ir_lower_expr(tload(T, X), Is) :- !, ir_lower_expr(X, XIs), tload_instrs(T, TIs), append(XIs, TIs, Is).
ir_lower_expr(ent(T, Off), [local_get(4), L]) :- !, load_op(T, Off, L).
ir_lower_expr(mem(Op, Off, A), Is) :- !, ir_lower_expr(A, AIs), L =.. [Op, Off], append(AIs, [L], Is).
ir_lower_expr(glob(G), [global_get(G)]) :- !.
ir_lower_expr(trig(F, M), Is) :- !, rd_codegen:harm_sc(M, SM, CM), ( F == sin -> Is = SM ; Is = CM ).
ir_lower_expr(call(F, Args), Is) :- !,
    maplist(ir_lower_expr, Args, AIss), append(AIss, AIs), append(AIs, [call(F)], Is).
ir_lower_expr(pmap(Src, SO, W, Packed, Mode), Is) :- !,
    ( Mode == enumerate -> Cannot = [local_get(7), f64_const(0.0), f64_store(0)] ; Cannot = [i32_const(0), return] ),
    rd_codegen:src_local(Src, L), Mask is (1 << W) - 1, rd_codegen:signed64(Packed, PS),
    ( SO =:= 0 -> S1 = [] ; S1 = [i64_const(SO), i64_shr_u] ),
    append([ [local_get(L)], S1, [ i64_const(Mask), i64_and, i64_const(2), i64_shl, local_set(19),
             i64_const(PS), local_get(19), i64_shr_u, i64_const(15), i64_and, local_tee(19),
             i64_const(15), i64_eq, if(Cannot), local_get(19) ] ], Is).
ir_lower_expr(do(Ss, E), Is) :- !, lower_stmts(Ss, 0, SIs), ir_lower_expr(E, EIs), append(SIs, EIs, Is).
ir_lower_expr(E, _) :- throw(rd(unknown_ir_expression, E)).

load_op(f64, Off, f64_load(Off)).
load_op(i64, Off, i64_load(Off)).
load_op(i32, Off, i32_load(Off)).

tload_instrs(cmap(Base, 1, _), [i32_load8_u(Base)]).
tload_instrs(cmap(Base, 2, _), [i32_const(1), i32_shl, i32_load16_u(Base)]).
tload_instrs(dtab(Base, _), [i32_const(2), i32_shl, i32_load(Base)]).
tload_instrs(totals(TB), [i32_const(3), i32_shl, f64_load(TB)]).

% The effects of firing an outcome, run after its words are written: the
% bond partners' checks (and the legality of outputs with computed copies),
% meters (gain/2 to the terminal at a, all_gain/2), the latched taps
% released, cursors removed or swapped, clocks reset, and the partners
% written. Each is the kernel's service, in the code generator.
effect_instrs(bond_check, Copies, BC) :-
    rd_codegen:bondfix_instrs(Copies, check, BC0),
    ( memberchk(mp(_,_,_,_,_,_,_), Copies) -> rd_codegen:legal_outputs_check(LC), append(LC, BC0, BC1) ; BC1 = BC0 ),
    (   rd_codegen:bond_prog(Copies), nb_getval(rd_dirty_off, DO), DO \== none
    ->  BC = [i32_const(DO), i32_const(0), i32_store(0) | BC1]
    ;   BC = BC1 ).
effect_instrs(gain, C, Is) :- rd_codegen:gain_instrs(C, Is).
effect_instrs(all_gain, C, Is) :- rd_codegen:all_gain_instrs(C, Is).
effect_instrs(unlatch, C, Is) :- rd_codegen:unlatch_instrs(C, Is).
effect_instrs(remove, C, Is) :- rd_codegen:remove_instrs(C, Is).
effect_instrs(swap, C, Is) :- rd_codegen:swap_instrs(C, Is).
effect_instrs(reset, C, Is) :- rd_codegen:reset_instrs(C, Is).
effect_instrs(bond_write, C, Is) :- rd_codegen:bondfix_instrs(C, write, Is).

%% ---------------------------------------------------------------------------
%% Inspecting the IR

%!  ir_units(+Prog, -Units) is det.
%   The unit statements of a program, in order (each group's in turn).
ir_units(Prog, Units) :- findall(U, ( sub_stmt(Prog, U), U = unit(_, _, _) ), Units).
sub_stmt(Ss, S) :- member(S0, Ss), ( S = S0 ; S0 = switch(_, _, _, Arms), member(A, Arms), sub_stmt(A, S) ).

%!  ir_unit_shape(+Unit, -Shape) is det.
%   Shape = shape(NP, NB, NA, NF, MaxRow) of an attempt or enumerate unit:
%   the instructions of its prefix (tests, key, skip, row), of the walk's
%   step before the fire (its exit test and the draw), of the step after
%   (the advance), of the costliest path through the fire, and the longest
%   row. The certificate is computed from these (rd_codegen, certificate/5).
ir_unit_shape(unit(PU, Mode, Body), shape(NP, NB, NA, NF, MaxRow)) :-
    PU = pu(_, _, _, _, _, MaxRow),
    append(Prefix, [walk(_, _, WBody)], Body), !,
    ir_lower(Prefix, PIs), instr_count(PIs, NP),
    NA = 5,
    (   Mode == attempt
    ->  WBody = [draw(Rate, Fire)],
        ir_lower_expr(Rate, RIs), instr_count(RIs, NR), NB is 4 + 1 + NR + 4,
        fire_worst(Fire, NF)
    ;   % (enumerate: the listing before the fire)
        WBody = [L1, L2 | Fire],
        ir_lower([L1, L2], LIs), instr_count(LIs, NL), NB is 4 + NL,
        fire_worst(Fire, NF) ).

% the longest straight path through a fire (a switch runs one program)
fire_worst(Fire, NF) :-
    ir_lower(Fire, Is), rd_codegen:worst_path(Is, NF).
