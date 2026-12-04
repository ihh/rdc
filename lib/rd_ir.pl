:- module(rd_ir, [ ir_dispatch/5,      % +Mode, +Dispatch, +Placed, +Tail, -Prog
                   ir_group/3,         % +Mode, +PlacedUnits, -Units
                   ir_lower/2,         % +Stmts, -Instrs
                   ir_lower_expr/2,    % +Expr, -Instrs
                   ir_unit_shape/2,    % +Unit, -shape(NP, NB, NA, NF, MaxRow)
                   ir_units/2,         % +Prog, -Units (in program order)
                   ir_hazard/5,        % +Prog, +A, +B, +Domain, -H
                   ir_hazard_tree/5,   % +Prog, +A, +B, +Domain, -Tree
                   eval_hazard/2,      % +Tree, -H
                   ir_bounds_reset/0,
                   ir_check_bounds/5   % +Prog, +TagW, +ClockSpec, +AltBounds, +M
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
address, r6 the count; in pair_total r6 is the sum. Units of code (the
code lowering, lib/rd_lower.pl) use registers from r32: their paths' i32
values, then f64 values, then two i64 registers per path of an arm for
its outputs.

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
  exit                                 leave the unit (or the innermost
                                       scope)
  scope(Body)                          a scope inside a unit (a path of a
                                       unit of code): exit leaves it
  exit_unless(Cond)                    exit the scope unless Cond (an i32)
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
                              totals, f64), ltab(Base, i32|f64, P) (a leaf
                              table of a unit of code, P entries, a power
                              of two, the index masked to it)
  ent(Type, Off)              a field of the current entry (at r4 + Off)
  mem(Op, Off, Addr)          a load from memory (Op e.g. f64_load)
  glob(G)                     a global of the kernel (the time, the
                              piecewise-linear segment and the time in it)
  trig(sin|cos, M)            sin(M w t), cos(M w t) at the current time,
                              which the kernel keeps (harmonic mode)
  call(F, Args)               an intrinsic: 0 the uniform generator, 23 a
                              time-dependent rate at the current time
  ind(I)                      a key or idle indicator of a's site now
                              ('$key'(K) or '$idle', an f64 0 or 1: the
                              game layer sets them between ticks)
  ranged(R, E)                E, a field whose code is below R in every
                              legal state (for the analyses)
  pmap(Src, Off, W, Packed, Mode)
                              a port's carried code: 4 bits of the packed
                              constant at the field's value; 15 means the
                              outcome cannot happen (attempt returns 0,
                              enumerate lists the outcome with rate 0)
  do(Stmts, E)                Stmts, then E
*/

:- discontiguous ir_unit/3.
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(rd_wasm, [instr_count/2]).
:- use_module(library(assoc)).
:- use_module(library(pairs)).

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

% A unit of code (the code lowering, lib/rd_lower.pl): its tests, the key of
% its split fields, and a switch on it to the arm of their values, which
% runs each of its paths: if the path's conditions hold (and no earlier path
% gave its answer), draw its rate and fire its outcome. The unit offers
% the mass B, its bound: in attempt, u >= B skips it (u less B), and u
% below B that no path's draw takes ends the attempt with nothing, so each
% outcome still fires with probability rate / M and M covers B
% (a unit of code is in every dispatch group it can run in: its statements
% are made once per mode and shared, a global variable's value, which
% nb_getval/2 returns without copying)
ir_unit(Mode, PU, unit(PU, Mode, Body)) :-
    PU = pu(u(_, [], 1, code(_, _), _, _), RB, _, _, _, _),
    memo_key(unit, Mode, RB, Key), nb_current(Key, Body0), !, Body = Body0.
ir_unit(Mode, PU, unit(PU, Mode, Body)) :-
    PU = pu(u(_, [], 1, code(_, _), _, _), RB, _, _, _, _),
    memo_key(unit, Mode, RB, Key), !,
    code_unit_body(Mode, PU, Body0), nb_setval(Key, Body0), nb_getval(Key, Body).
code_unit_body(Mode, PU, Body) :-
    PU = pu(u(t(MA,VA,MB,VB), [], 1, code(cspec(SC, Arms, Leaves, B), _), _, _), _, _, _, _, _), !,
    maplist([k(S,O,W,R,St), k(S,O,W,R,St,id)]>>true, SC, Comps),
    key_expr(Comps, KE),
    foldl([k(_,_,_,R,_), P0, P1]>>(P1 is P0 * R), SC, 1, KeySpace),
    length(Arms, NA), K1 is KeySpace - 1,
    findall(L, ( between(0, K1, K), ( nth0(L0, Arms, K-_) -> L = L0 ; L = NA ) ), Labels),
    maplist(code_arm(Mode, Leaves), Arms, ArmStmts),
    BF is float(B),
    (   Mode == attempt, memberchk(leaf(bv, f64, BVs, BVBase), Leaves)
    ->  % (latest-held keys: the unit's bound for the key value of a's site)
        length(BVs, BVP),
        Skip = [if(op(f64_ge, [reg(2), tee(6, tload(ltab(BVBase, f64, BVP), keyv))]), [set(2, op(f64_sub, [reg(2), reg(6)])), exit])],
        Null = [ret(c(i32, 0))]
    ;   Mode == attempt
    ->  Skip = [if(op(f64_ge, [reg(2), c(f64, BF)]), [set(2, op(f64_sub, [reg(2), c(f64, BF)])), exit])], Null = [ret(c(i32, 0))]
    ;   Skip = [], Null = [] ),
    append([[guard(a, MA, VA), guard(b, MB, VB), key(KE, none)], Skip, [switch(reg(3), Labels, NA, ArmStmts)], Null], Body).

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
        (   Mode == attempt, rd_codegen:keyed_unit(U)
        ->  thinned(Fire0, reg(6), Fire)
        ;   timed_unit(U), \+ rd_codegen:vector_unit(U)
        ->  thinned(Fire0, ent(f64, 0), Fire)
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

code_arm(Mode, Leaves, _-arm(Ps, _), Stmts) :-
    length(Ps, NP), NP1 is NP - 1, numlist(0, NP1, Js),
    findall(J1, ( member(p(_, _, _, _, _, _, Ds, _), Ps), member(d(_, J1, _), Ds) ), Checked0), sort(Checked0, Checked),
    maplist(code_path(Mode, Leaves, Checked), Js, Ps, Stmtss), append(Stmtss, Stmts).

% one path (the J-th of its arm): its flag cleared, then in a scope its
% steps (a register set, or a guard that leaves the scope when it fails),
% its flag set and its outputs in two i64 registers of its own, a check of
% each earlier path that could give the same answer (leave if it did), and
% the draw (or the listing, or the sum)
code_path(Mode, Leaves, Checked, J, p(Steps0, CE0, DE0, RE0, _, Es, Ds0, Flag0), [set(Flag, c(i32, 0)), scope(Body)]) :-
    code_regs(Leaves, Steps0-CE0-DE0-RE0-Ds0-Flag0, Steps-CE1-DE1-RE-Ds-reg(Flag)),
    % (outputs in registers when a later path checks them)
    (   ( Ds \== [] ; ord_memberchk(J, Checked) )
    ->  out_regs(J, RC, RD), CE = reg(RC), DE = reg(RD), Outs = [set(RC, CE1), set(RD, DE1)]
    ;   CE = CE1, DE = DE1, Outs = [] ),
    maplist([S0, S]>>( S0 = let(reg(R), E) -> S = set(R, E) ; S0 = guard(C), S = exit_unless(C) ), Steps, StepStmts),
    findall(if(reg(F1), [if(Same, [exit])]),
            ( member(d(reg(F1), J1, R1), Ds), out_regs(J1, RC1, RD1),
              conj([op(i64_eq, [reg(RC1), CE]), op(i64_eq, [reg(RD1), DE]), op(f64_eq, [R1, RE])], Same) ), Checks),
    (   Mode == attempt
    ->  Fire = [ store(i64_store, 0, c(i32, 0), CE), store(i64_store, 8, c(i32, 0), DE),
                 effect(gain, Es), effect(all_gain, Es), effect(unlatch, Es), effect(remove, Es),
                 effect(swap, Es), effect(reset, Es), ret(c(i32, 1)) ],
        Then = [draw(RE, Fire)]
    ;   Mode == enumerate
    ->  rd_codegen:enum_entry(ES), nb_getval(rd_words, K), DO is 8 + 8 * K,
        Then = [ set(7, op(i32_add, [reg(2), op(i32_mul, [reg(6), c(i32, ES)])])), store(f64_store, 0, reg(7), RE),
                 store(i64_store, 8, reg(7), CE), store(i64_store, DO, reg(7), DE),
                 set(6, op(i32_add, [reg(6), c(i32, 1)])) ]
    ;   Then = [set(6, op(f64_add, [reg(6), RE]))] ),
    append([StepStmts, [set(Flag, c(i32, 1))], Outs, Checks, Then], Body).

% the i64 registers of the J-th path's outputs (after the i32 and f64 ones)
out_regs(J, RC, RD) :- nb_getval(rd_code_regs, regs(NI, NF, _)), RC is 32 + NI + NF + 2 * J, RD is RC + 1.

% a path's registers as locals (i32 from 32, f64 after the i32 ones of the
% module's largest arm: rd_code_regs) and its leaf tables at their places
code_regs(Leaves, T0, T) :-
    nb_getval(rd_code_regs, regs(NI, _, _)),
    code_regs1(Leaves, NI, T0, T).
code_regs1(Leaves, NI, T0, T) :-
    (   T0 = rr(i32, K) -> R is 32 + K, T = reg(R)
    ;   T0 = rr(f64, K) -> R is 32 + NI + K, T = reg(R)
    ;   T0 = ltab(Id, Ty) -> memberchk(leaf(Id, Ty, Vs, Base), Leaves), length(Vs, P), T = ltab(Base, Ty, P)
    ;   compound(T0) -> T0 =.. [F|As], maplist(code_regs1(Leaves, NI), As, Bs), T =.. [F|Bs]
    ;   T = T0 ).

conj([C], C) :- !.
conj([C|Cs], op(i32_and, [C, R])) :- conj(Cs, R).


timed_unit(U) :- rd_codegen:unit_timed(U).

% the row total (attempt's skip) and an entry's rate, now: a constant, the
% value and slope of the current segment (piecewise-linear mode), or a
% harmonic sum (harmonic mode)
rate_exprs(Mode, pu(U, RB, TB, _, Stride, _), Total, Rate) :-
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
    ;   Mode == attempt, rd_codegen:keyed_unit(U)
    ->  % (latest-held keys: the row's total for the key value of a's site,
        % and each outcome's mass for it, r6: its expression's bound at
        % that value, rd_vmass_off, or its rate when constant)
        rd_codegen:kv_unit(RB, NU, VMB, _), nb_getval(rd_nv, NV),
        Total = tload(vtotals(TB, NU, VMB), reg(3)),
        EI = ent(i32, 28),
        Rate = tee(6, op(select, [ ent(f64, 0),
                                   tload(vmass, op(i32_add, [op(i32_mul, [EI, c(i32, NV)]), keyv])),
                                   op(i32_eqz, [EI]) ]))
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
comp_expr(k(Src, Off, W, R, St, M), E) :-
    class_expr(M, ranged(R, field(Src, Off, W, i32)), C), stride_expr(St, C, E).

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
% (a unit with key indicators: against the mass the walk drew, its bound
% for the key value, in r6)
thinned(Fire, Bound, [ if(tee(7, ent(i32, 28)),
                   [ if(op(f64_le, [ call(23, [reg(7), glob(9)]),
                                     op(f64_mul, [ op(f64_mul, [ op(f64_convert_i64_u, [op(i64_shr_u, [call(0, []), c(i64, 11)])]),
                                                                 c(f64, 1.1102230246251565e-16) ]),
                                                   Bound ]) ]),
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
    maplist({D}/[A, C]>>lower_arm(A, D, C), Arms, Codes),   % (arms only return or exit by ret)
    append(SelIs, [br_table(Labels, Default)], Selector),
    rd_codegen:switch(Selector, Codes, Is).
% (a unit of code is encoded to bytes as soon as it is lowered: a clause
% whose patterns match many pairs of tags is copied into every dispatch
% group it can run in, and as instruction lists its copies were the
% module's largest terms)
lower_stmt(unit(PU, Mode, Body), _, [block(Is)]) :- !,
    (   PU = pu(u(_, _, _, code(_, _), _, _), RB, _, _, _, _)
    ->  memo_key(code, Mode, RB, Key),
        (   nb_current(Key, Is) -> true
        ;   lower_stmts(Body, 0, Is0), rd_wasm:encode_body(Is0, Is1), nb_setval(Key, Is1), Is = Is1 )
    ;   lower_stmts(Body, 0, Is) ).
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
lower_stmt(scope(Ss), _, [block(Is)]) :- !, lower_stmts(Ss, 0, Is).
lower_stmt(exit_unless(C), D, Is) :- !, ir_lower_expr(C, CIs), append(CIs, [i32_eqz, br_if(D)], Is).
lower_stmt(ret(E), _, Is) :- !, ir_lower_expr(E, EIs), append(EIs, [return], Is).
lower_stmt(value(E), _, Is) :- !, ir_lower_expr(E, Is).
lower_stmt(effect(K, P), _, Is) :- !, effect_instrs(K, P, Is).
lower_stmt(S, _, _) :- throw(rd(unknown_ir_statement, S)).

% (an arm of a switch is encoded to bytes as soon as it is lowered, with
% its static count: the same bytes, and the dispatch's instruction lists
% are never all alive at once; not in a profiled build, rd_codegen)
lower_arm(A, D, C) :-
    lower_stmts(A, D, C0),
    ( nb_current(rd_encode_arms, true) -> rd_wasm:encode_body(C0, C) ; C = C0 ).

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
ir_lower_expr(ranged(_, E), Is) :- !, ir_lower_expr(E, Is).
ir_lower_expr(fr(_, _, E), Is) :- !, ir_lower_expr(E, Is).
ir_lower_expr(keyv, [local_get(L)]) :- !, nb_getval(rd_keyv_local, L).
ir_lower_expr(ind(I), Is) :- !, once(rd_texpr:texpr_wasm(I, 0, Is)).
ir_lower_expr(do(Ss, E), Is) :- !, lower_stmts(Ss, 0, SIs), ir_lower_expr(E, EIs), append(SIs, EIs, Is).
ir_lower_expr(E, _) :- throw(rd(unknown_ir_expression, E)).

load_op(f64, Off, f64_load(Off)).
load_op(i64, Off, i64_load(Off)).
load_op(i32, Off, i32_load(Off)).

% (each clause cut: indexing on the first argument does not tell them
% apart, and a choice point left per load kept the whole dispatch's
% instructions alive through the module's writing)
tload_instrs(cmap(Base, 1, _), [i32_load8_u(Base)]) :- !.
tload_instrs(cmap(Base, 2, _), [i32_const(1), i32_shl, i32_load16_u(Base)]) :- !.
tload_instrs(dtab(Base, _), [i32_const(2), i32_shl, i32_load(Base)]) :- !.
tload_instrs(totals(TB), [i32_const(3), i32_shl, f64_load(TB)]) :- !.
tload_instrs(vmass, [i32_const(3), i32_shl, f64_load(VMB)]) :- !, nb_getval(rd_vmass_off, VMB).
% (a row's total for the class of the key value of a's site: its byte at VMB)
tload_instrs(vtotals(TB, NU, VMB), [i32_const(NU), i32_mul, local_get(L), i32_load8_u(VMB), i32_add, i32_const(3), i32_shl, f64_load(TB)]) :- !,
    nb_getval(rd_keyv_local, L).
tload_instrs(ltab(Base, i32, P), [i32_const(P1), i32_and, i32_const(2), i32_shl, i32_load(Base)]) :- !, P1 is P - 1.
tload_instrs(ltab(Base, f64, P), [i32_const(P1), i32_and, i32_const(3), i32_shl, f64_load(Base)]) :- P1 is P - 1.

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
% (a unit of code: its prefix is its tests, key and skip; past the skip it
% runs the switch and the costliest arm, every path's steps, checks and
% draw and one fire, counted as its fire, which at most one unit reaches
% in an attempt)
ir_unit_shape(unit(PU, _, Body), shape(NP, 0, 0, NF, 1)) :-
    arg(1, PU, u(_, _, _, code(_, _), _, _)), append(Prefix, [switch(Sel, _, _, Arms)|Post], Body), !,
    ir_lower(Prefix, PIs), instr_count(PIs, NP),
    ir_lower_expr(Sel, SIs), instr_count(SIs, NSel), length(Arms, NArms),
    ir_lower(Post, QIs), instr_count(QIs, NPost),
    findall(C, ( member(Arm, Arms), arm_cost(Arm, C) ), Cs), max_list([0|Cs], CMax),
    NF is NSel + 1 + NArms + 1 + CMax + NPost.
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

% an arm: every path's steps, checks and draw (or listing), and the
% costliest fire
arm_cost(Arm, C) :-
    findall(FC, ( member(scope(B), Arm), member(draw(_, Fire), B), ir_lower(Fire, FI), instr_count(FI, FC) ), FCs),
    max_list([0|FCs], F), sum_list(FCs, SF),
    ir_lower(Arm, AI), instr_count(AI, CA), C is CA - SF + F.

% the longest straight path through a fire (a switch runs one program)
fire_worst(Fire, NF) :-
    ir_lower(Fire, Is), rd_codegen:worst_path(Is, NF).

%% ---------------------------------------------------------------------------
%% Rate bounds: interval analysis over the IR
%
% The hazard of a program for abstract inputs is the largest total rate an
% attempt can offer: the sum, over the units it can run, of the largest
% total of the rates its walk can draw, and at a switch the largest over
% the arms the selector can reach. A cell is abstracted by the bits of its
% word 0 that are known, w(Mask, Value) (w(0, 0): nothing known; other
% words are never known). An integer expression is abstracted by the set
% of values it can take, or top: a field by the values its unknown bits
% allow (top past 12 unknown bits), a table load by the image of its index
% set (a class map, a derived key's table), sums and products elementwise
% (top past 65,536 values). A guard whose known bits disagree excludes its
% unit. A walk's row is chosen by the key, so its hazard is the largest row
% total over the key's set (every row when the key is top): the interval
% of a table load is the table's exact maximum over the indices it can
% read.
%
% Rates within a row share the current time t. In the peak domain a row's
% total is the largest value its summed rate takes over t (the harmonic
% peak, the largest knot of a piecewise-linear row, else the sum of the
% bounds); in the plain domain each rate is an interval of its own and a
% row's total is the sum of their upper ends. The two agree on
% constant-rate rows.

%!  ir_hazard(+Prog, +A, +B, +Domain, -H) is det.
ir_hazard(Prog, A, B, Dom, H) :- stmts_hazard(Prog, in(A, B), Dom, 0.0, H).

% (units of code are summed apart: the units an input passes have guards
% that agree on their common bits, so their mass is at most the largest
% sum over such sets, found by splitting on the bits two guards disagree
% on (agree_max/2); units of code are not merged, and r/6 makes one for
% each direction, whose guards on b's direction bits exclude each other)
stmts_hazard(Ss, In, Dom, H0, H) :-
    partition(code_unit_stmt, Ss, Codes, Others),
    stmts_hazard1(Others, In, Dom, H0, H1),
    (   Codes == [] -> H = H1
    ;   findall(T-HU, ( member(unit(PU, _, Body), Codes), unit_hazard(Body, PU, In, Dom, none, HU),
                        PU = pu(u(T, _, _, _, _, _), _, _, _, _, _) ), THs),
        (   THs == [] -> H = H1
        ;   % (the units with one guard together; then the largest sum
            % over the inputs, by splitting on a bit two guards disagree on)
            pairs_keys(THs, Ts0), sort(Ts0, Ts),
            findall(T-HS, ( member(T, Ts), aggregate_all(sum(X), ( member(T1-X, THs), T1 == T ), HS) ), TSs),
            nb_setval(rd_clique_budget, 4096),
            agree_max(TSs, HC),
            H is H1 + HC ) ).

stmts_hazard1([], _, _, H, H).


stmts_hazard1([S|Ss], In, Dom, H0, H) :- stmt_hazard(S, In, Dom, H0, H1), stmts_hazard1(Ss, In, Dom, H1, H).

% ir_hazard_tree(+Prog, +A, +B, +Domain, -Tree): ir_hazard/5 as a tree of
% the same operations in the same order, whose leaves are the units' row
% maxima (rows_max/4), and eval_hazard(+Tree, -H) its value. The walk over
% the program (guards, keys and dispatch, none of which depends on a key
% value) is made once, and the tree evaluated for each key value of a
% cursor's key state (rd_kv), where each leaf reads that value's rows: the
% same floats as ir_hazard/5 at each value.
ir_hazard_tree(Prog, A, B, Dom, T) :- stmts_tree(Prog, in(A, B), Dom, num(0.0), T).

stmts_tree(Ss, In, Dom, H0, H) :-
    partition(code_unit_stmt, Ss, Codes, Others),
    stmts_tree1(Others, In, Dom, H0, H1),
    (   Codes == [] -> H = H1
    ;   code_unit_trees(Codes, In, Dom, THs),
        (   THs == [] -> H = H1
        ;   pairs_keys(THs, Ts0), sort(Ts0, Ts),
            maplist(tests_sum(THs), Ts, TSs),
            nb_setval(rd_clique_budget, 4096),
            agree_tree(TSs, HC),
            H = add(H1, HC) ) ).
stmts_tree1([], _, _, H, H).
stmts_tree1([S|Ss], In, Dom, H0, H) :- stmt_tree(S, In, Dom, H0, H1), stmts_tree1(Ss, In, Dom, H1, H).
% (loops, not findall: a leaf holds its unit, which a findall would copy)
code_unit_trees([], _, _, []).
code_unit_trees([unit(PU, _, Body)|Cs], In, Dom, THs) :-
    (   unit_tree(Body, PU, In, Dom, none, HU)
    ->  PU = pu(u(T, _, _, _, _, _), _, _, _, _, _), THs = [T-HU|THs1]
    ;   THs = THs1 ),
    code_unit_trees(Cs, In, Dom, THs1).
tests_sum(THs, T, T-aggsum(Xs)) :- tests_trees(THs, T, Xs).
tests_trees([], _, []).
tests_trees([T1-X|THs], T, Xs) :- ( T1 == T -> Xs = [X|Xs1] ; Xs = Xs1 ), tests_trees(THs, T, Xs1).
arm_trees([], _, _, _, []).
arm_trees([I|Is], Arms, In, Dom, HAs) :-
    ( nth0(I, Arms, Arm), stmts_tree(Arm, In, Dom, num(0.0), HA) -> HAs = [HA|HAs1] ; HAs = HAs1 ),
    arm_trees(Is, Arms, In, Dom, HAs1).

agree_tree(TSs, H) :-
    (   member(T1-_, TSs), member(T2-_, TSs), disagree_bit(T1, T2, Side, Bit), nb_getval(rd_clique_budget, N), N > 0
    ->  N1 is N - 1, nb_setval(rd_clique_budget, N1),
        include(not_needs(Side, Bit, 1), TSs, L0), include(not_needs(Side, Bit, 0), TSs, L1),
        agree_tree(L0, H0), agree_tree(L1, H1), H = max2(H0, H1)
    ;   pairs_values(TSs, Xs), H = fold0(Xs) ).

stmt_tree(switch(Sel, Labels, Default, Arms), In, Dom, H0, H) :- !,
    abs_expr(Sel, In, V),
    length(Labels, NL),
    (   V == top -> findall(I, ( member(I, Labels) ; I = Default ), Is0)
    ;   findall(I, ( member(J, V), ( J >= 0, J < NL -> nth0(J, Labels, I) ; I = Default ) ), Is0) ),
    sort(Is0, Is),
    arm_trees(Is, Arms, In, Dom, HAs),
    ( HAs == [] -> H = H0 ; H = add(H0, maxlist(HAs)) ).
stmt_tree(unit(PU, _, Body), In, Dom, H0, H) :- !,
    ( unit_tree(Body, PU, In, Dom, none, HU) -> H = add(H0, HU) ; H = H0 ).
stmt_tree(_, _, _, H, H).

unit_tree([], _, _, _, _, num(0.0)).
unit_tree([S|Ss], PU, In, Dom, K0, HU) :-
    (   S = guard(Src, M, V)
    ->  guard_may_pass(Src, M, V, In), unit_tree(Ss, PU, In, Dom, K0, HU)
    ;   S = key(E, Check)
    ->  abs_expr(E, In, K1),
        ( Check = below(N), K1 \== top -> include([X]>>(X < N), K1, K) ; K = K1 ),
        unit_tree(Ss, PU, In, Dom, K, HU)
    ;   ( S = walk(_, _, _) ; S = set(6, op(f64_add, [reg(6), tload(totals(_), reg(3))])) ; S = switch(reg(3), _, _, _) )
    ->  HU = leaf(PU, Dom, K0)
    ;   unit_tree(Ss, PU, In, Dom, K0, HU) ).

eval_hazard(num(X), X).
eval_hazard(add(A, B), H) :- eval_hazard(A, HA), eval_hazard(B, HB), H is HA + HB.
eval_hazard(max2(A, B), H) :- eval_hazard(A, HA), eval_hazard(B, HB), H is max(HA, HB).
eval_hazard(maxlist(Ts), H) :- eval_hazards(Ts, Hs), max_list(Hs, H).
eval_hazard(aggsum(Ts), H) :- eval_hazards(Ts, Hs), aggregate_all(sum(X), member(X, Hs), H).
eval_hazard(fold0(Ts), H) :- eval_hazards(Ts, Hs), fold0(Hs, 0.0, H).
eval_hazard(leaf(PU, Dom, K), H) :- rows_max(PU, Dom, K, H).
eval_hazards([], []).
eval_hazards([T|Ts], [H|Hs]) :- eval_hazard(T, H), eval_hazards(Ts, Hs).
fold0([], H, H).
fold0([X|Xs], A0, H) :- A1 is A0 + X, fold0(Xs, A1, H).

code_unit_stmt(unit(pu(u(_, _, _, code(_, _), _, _), _, _, _, _, _), _, _)).

% the largest sum of a set of guarded bounds whose guards can all pass:
% split on a bit two guards disagree on (the units that do not need it set,
% and those that do not need it clear); past 4,096 splits, the sum
agree_max(TSs, H) :-
    (   member(T1-_, TSs), member(T2-_, TSs), disagree_bit(T1, T2, Side, Bit), nb_getval(rd_clique_budget, N), N > 0
    ->  N1 is N - 1, nb_setval(rd_clique_budget, N1),
        include(not_needs(Side, Bit, 1), TSs, L0), include(not_needs(Side, Bit, 0), TSs, L1),
        agree_max(L0, H0), agree_max(L1, H1), H is max(H0, H1)
    ;   foldl([_-X, A0, A1]>>(A1 is A0 + X), TSs, 0.0, H) ).

disagree_bit(t(MA1,VA1,MB1,VB1), t(MA2,VA2,MB2,VB2), Side, Bit) :-
    (   DA is (VA1 xor VA2) /\ MA1 /\ MA2, DA =\= 0 -> Side = a, Bit is lsb(DA)
    ;   DB is (VB1 xor VB2) /\ MB1 /\ MB2, DB =\= 0 -> Side = b, Bit is lsb(DB) ).

% a unit does not need bit Bit of the side to be V
not_needs(Side, Bit, V, t(MA,VA,MB,VB)-_) :-
    ( Side == a -> M = MA, X = VA ; M = MB, X = VB ),
    \+ ( (M >> Bit) /\ 1 =:= 1, (X >> Bit) /\ 1 =:= V ).



stmt_hazard(switch(Sel, Labels, Default, Arms), In, Dom, H0, H) :- !,
    abs_expr(Sel, In, V),
    length(Labels, NL),
    (   V == top -> findall(I, ( member(I, Labels) ; I = Default ), Is0)
    ;   findall(I, ( member(J, V), ( J >= 0, J < NL -> nth0(J, Labels, I) ; I = Default ) ), Is0) ),
    sort(Is0, Is),
    findall(HA, ( member(I, Is), nth0(I, Arms, Arm), stmts_hazard(Arm, In, Dom, 0.0, HA) ), HAs),
    ( HAs == [] -> H = H0 ; max_list(HAs, HM), H is H0 + HM ).
stmt_hazard(unit(PU, _, Body), In, Dom, H0, H) :- !,
    ( unit_hazard(Body, PU, In, Dom, none, HU) -> H is H0 + HU ; H = H0 ).
stmt_hazard(_, _, _, H, H).

% fails when a guard excludes the unit
unit_hazard([], _, _, _, _, 0.0).
unit_hazard([S|Ss], PU, In, Dom, K0, HU) :-
    (   S = guard(Src, M, V)
    ->  guard_may_pass(Src, M, V, In), unit_hazard(Ss, PU, In, Dom, K0, HU)
    ;   S = key(E, Check)
    ->  abs_expr(E, In, K1),
        ( Check = below(N), K1 \== top -> include([X]>>(X < N), K1, K) ; K = K1 ),
        unit_hazard(Ss, PU, In, Dom, K, HU)
    ;   ( S = walk(_, _, _) ; S = set(6, op(f64_add, [reg(6), tload(totals(_), reg(3))])) ; S = switch(reg(3), _, _, _) )
    ->  rows_max(PU, Dom, K0, HU)
    ;   unit_hazard(Ss, PU, In, Dom, K0, HU) ).

guard_may_pass(Src, M, V, in(A, B)) :-
    ( Src == a -> w(KM, KV) = A ; w(KM, KV) = B ),
    Lo is (1 << 64) - 1, M0 is M /\ Lo /\ KM,
    (KV xor V) /\ M0 =:= 0.

% the largest row total over the keys K (none: no key; top: every row)
rows_max(PU, Dom, K, H) :-
    unit_rowsums(PU, Dom, Assoc, Max),
    (   ( K == top ; K == none ; Assoc == all ) -> H = Max
    ;   findall(T, ( member(X, K), get_assoc(X, Assoc, T) ), Ts),
        ( Ts == [] -> H = 0.0 ; max_list(Ts, H) ) ).

% (memoized per domain and key value: rd_kv, the value of a cursor's key
% state whose bounds are taken, or none)
:- dynamic rowsum_memo/4.
ir_bounds_reset :- retractall(rowsum_memo(_, _, _, _)), memo_reset.

% the global variables holding a compile's shared statements and encoded
% units of code (forgotten at the start of each compile)
memo_key(Kind, Mode, RB, Key) :-
    format(atom(Key), 'rd_memo_~w_~w_~w', [Kind, Mode, RB]),
    ( nb_current(rd_memo_keys, Ks) -> true ; Ks = [] ),
    ( memberchk(Key, Ks) -> true ; nb_setval(rd_memo_keys, [Key|Ks]) ).
memo_reset :-
    ( nb_current(rd_memo_keys, Ks) -> forall(member(K, Ks), nb_delete(K)) ; true ),
    nb_setval(rd_memo_keys, []).

% (each unit's row totals once per domain, keyed by its row index's address)
unit_rowsums(pu(U, RB, _, _, _, _), Dom0, Assoc, Max) :-
    ( nb_current(rd_kv, KV), KV \== none -> Dom = Dom0-KV ; Dom = Dom0 ),
    (   rowsum_memo(RB, Dom, Assoc, Max) -> true
    ;   U = u(_, _, _, code(CS, _), _, _)
    ->  % (a unit of code offers its bound B whatever the key: ir_unit/3;
        % with latest-held keys, its bound for the key value)
        rd_analyze:code_bound(CS, B), Assoc = all, Max is float(B), assertz(rowsum_memo(RB, Dom, Assoc, Max))
    ;   U = u(_, _, _, Rows, _, _),
        findall(K-T, ( member(K-Os, Rows), row_total(Dom0, Os, T) ), KTs),
        list_to_assoc(KTs, Assoc),
        pairs_values(KTs, Ts), ( Ts == [] -> Max = 0.0 ; max_list(Ts, Max) ),
        assertz(rowsum_memo(RB, Dom, Assoc, Max)) ).

row_total(peak, Os, T) :- rd_units:row_peak(Os, T).
row_total(plain, Os, T) :- rd_analyze:mass_sum(Os, 0.0, T).

% abstract integer expressions: an ordered set of values, or top
abs_expr(c(_, V), _, [V]) :- integer(V), !.
abs_expr(field(Src, Off, W, _), In, V) :- !, abs_field(Src, Off, W, In, V).
abs_expr(op(i64_and, [in(Src), c(_, M)]), In, V) :- M > 0, M /\ (M + 1) =:= 0, !,   % (a low mask: the tag)
    W is msb(M) + 1, abs_field(Src, 0, W, In, V).
abs_expr(op(i32_wrap_i64, [X]), In, V) :- !, abs_expr(X, In, V).
abs_expr(op(Op, [X, Y]), In, V) :- memberchk(Op, [i32_add, i32_mul, i32_shl, i32_or]), !,
    abs_expr(X, In, VX), abs_expr(Y, In, VY), abs_binop(Op, VX, VY, V).
abs_expr(tload(T, X), In, V) :- !, abs_expr(X, In, VX), abs_table(T, X, VX, V).
% (an input is a legal state, and a legal state's field holds a code below
% its radix)
abs_expr(ranged(R, X), In, V) :- !, abs_expr(X, In, VX), ( VX == top -> V = top ; include([Y]>>(Y < R), VX, V) ).
abs_expr(_, _, top).

abs_field(Src, Off, W, in(A, B), V) :-
    ( Src == a -> w(KM, KV) = A ; w(KM, KV) = B ),
    (   Off + W > 64 -> V = top
    ;   FM is ((1 << W) - 1) << Off, U is FM /\ \KM,
        (   popcount(U) > 12 -> V = top
        ;   Base is KV /\ FM /\ KM, bits_of(U, Bits),
            findall(X, ( subset_bits(Bits, S), X is (Base \/ S) >> Off ), Xs), sort(Xs, V) ) ).

bits_of(0, []) :- !.
bits_of(U, [B|Bs]) :- B is U /\ (-U), U1 is U xor B, bits_of(U1, Bs).
subset_bits([], 0).
subset_bits([B|Bs], S) :- subset_bits(Bs, S0), ( S = S0 ; S is S0 \/ B ).

abs_binop(_, top, _, top) :- !.
abs_binop(_, _, top, top) :- !.
abs_binop(Op, VX, VY, V) :-
    length(VX, NX), length(VY, NY),
    (   NX * NY > 65536 -> V = top
    ;   findall(Z, ( member(X, VX), member(Y, VY), binop(Op, X, Y, Z) ), Zs), sort(Zs, V) ).
binop(i32_add, X, Y, Z) :- Z is X + Y.
binop(i32_mul, X, Y, Z) :- Z is X * Y.
binop(i32_shl, X, Y, Z) :- Z is X << Y.
binop(i32_or, X, Y, Z) :- Z is X \/ Y.

% a table load: the image of the index set (an index past a class map's
% classes reads 0, as the map's padding does)
abs_table(cmap(_, _, Cls), X, VX, V) :- !,
    length(Cls, NC), CT =.. [c|Cls],
    (   VX == top
    ->  (   ( X = field(_, _, W, _) ; X = ranged(_, field(_, _, W, _)) )
        ->  N is 1 << W, ( N > NC -> Pad = [0] ; Pad = [] ), append(Cls, Pad, All), sort(All, V)
        ;   V = top )
    ;   findall(C, ( member(I, VX), ( I >= 0, I < NC -> I1 is I + 1, arg(I1, CT, C) ; C = 0 ) ), Cs), sort(Cs, V) ).
abs_table(dtab(_, Vs), _, VX, V) :- !,
    (   VX == top -> sort(Vs, V)
    ;   VT =.. [v|Vs], length(Vs, NV),
        findall(C, ( member(I, VX), I >= 0, I < NV, I1 is I + 1, arg(I1, VT, C) ), Cs), sort(Cs, V) ).
abs_table(_, _, _, top).

%!  ir_check_bounds(+Prog, +TagW, +ClockSpec, +AltBounds, +M) is det.
%   The per-state clock bounds (rd_codegen refine_clocks: each key of an
%   alternative's chosen components, the A bits they cover known) and, with
%   r/6, each direction's bound (b's direction bits known as well), against
%   the hazard of the pair program in the plain domain, the largest of 0.0
%   and it. An alternative whose components were too many to enumerate
%   keeps its alternative's bound (and M's cap), checked likewise. The
%   refinement maximizes over a derived key component as over a field of
%   b (rd_codegen, refine_alt), where the analysis knows the terms a's
%   known fields add: with a derived component on a's fields the analysis
%   may be tighter. Prints a summary; any other difference is an error.
ir_check_bounds(_, _, none, _, M) :- !,
    format(user_error, "ir check: M = ~w; no clocks~n", [M]).
ir_check_bounds(Prog, TagW, clocks(Alts, Classes, _), AltBounds, M) :-
    TagM is (1 << TagW) - 1,
    ClT =.. [cls|Classes],
    ( nb_current(rd_dir_bits, true) -> rd_analyze:dir_shift(Sh), nb_getval(rd_clock_degree, K) ; Sh = none, K = 0 ),
    ( sub_stmt(Prog, unit(pu(u(_, Cs, _, _, _, _), _, _, _, _, _), _, _)), member(dk(Ts, _, _, _), Cs), memberchk(t(a, _, _, _, _), Ts)
    -> Derived = true ; Derived = false ),
    findall(R, ( nth0(AI, Alts, alt(Comps, Ids)), nth0(AI, AltBounds, AB),
                 check_alt(Prog, TagM, AI, Comps, Ids, ClT, AB, M, Sh, K, Derived, R) ), Rs),
    aggregate_all(sum(N), member(r(N, _, _, _), Rs), NK),
    aggregate_all(sum(N), member(r(_, N, _, _), Rs), NBad),
    aggregate_all(sum(N), member(r(_, _, N, _), Rs), NTight),
    aggregate_all(count, member(r(_, _, _, fallback), Rs), NFall),
    format(user_error, "ir check: M = ~w; clock bounds of ~D keys checked (~D alternatives at their alternative's bound): ~D tighter (derived keys on a), ~D differ~n",
           [M, NK, NFall, NTight, NBad]),
    ( NBad =:= 0 -> true ; rd_load:rd_error(ir_bounds_differ, NBad) ).

check_alt(Prog, TagM, AI, Comps, Ids, ClT, AB, M, Sh, K, Derived, r(NK, NBad, NTight, Kind)) :-
    foldl([k(_, O, W, _, _), M0, M1]>>( M1 is M0 \/ (((1 << W) - 1) << O) ), Comps, TagM, KM),
    % (the alternative's bound for every key, when its comps were not refined)
    ir_hazard(Prog, w(TagM, AI), w(0, 0), plain, HA0), HA is float(min(max(0.0, HA0), M)),
    % (a key whose bits give another alternative's tag is no state of
    % this one: it has a class, never used)
    % (latest-held keys: a class bound kv(Bnd, Bnds) is checked as Bnd, and
    % each key value's bound with the analysis at that value, rd_kv, and
    % the alternative's bound at that value)
    % (with site reactions a class's bound also holds its site bounds,
    % which the pair program does not bound: they are set aside)
    findall(Bad, ( nth0(Key, Ids, Id), Id1 is Id + 1, arg(Id1, ClT, cl(_, _, Bnd00)), rd_codegen:class_bond_bound(Bnd00, Bnd0),
                   rd_dir:key_word(Comps, Key, 0, A0), A is A0 \/ AI, A /\ TagM =:= AI,
                   (   Bnd0 = kv(Bnd, Bnds)
                   ->  nb_getval(rd_alt_bounds_v, ABV), nth0(AI, ABV, ABs),
                       findall(B1, ( check_key(Prog, KM, A, TagM, AI, Key, Bnd, HA, AB, M, Sh, K, Derived, B1)
                                   ; nth0(V, Bnds, BndV), nth0(V, ABs, ABv),
                                     setup_call_cleanup(nb_setval(rd_kv, V),
                                         ( ir_hazard(Prog, w(TagM, AI), w(0, 0), plain, HAv0), HAv is float(min(max(0.0, HAv0), M)),
                                           check_key(Prog, KM, A, TagM, AI, Key, BndV, HAv, ABv, M, Sh, K, Derived, B1) ),
                                         nb_setval(rd_kv, none)) ), B1s),
                       (   member(Bad, B1s), Bad = bad(_, _, _) -> true
                       ;   memberchk(tighter, B1s) -> Bad = tighter
                       ;   memberchk(fallback, B1s) -> Bad = fallback
                       ;   Bad = refined )
                   ;   check_key(Prog, KM, A, TagM, AI, Key, Bnd0, HA, AB, M, Sh, K, Derived, Bad) ) ), Ks),
    length(Ks, NK),
    include(==(tighter), Ks, Tight), length(Tight, NTight),
    include([X]>>(X = bad(_, _, _)), Ks, Bads), length(Bads, NBad),
    ( Bads = [B1|_] -> format(user_error, "ir check: alternative ~w key differs: ~q~n", [AI, B1]),
      ( getenv('RDC_IR_DEBUG', _) -> B1 = bad(BK, _, _), rd_dir:key_word(Comps, BK, 0, BA0), BA is BA0 \/ AI,
        format(user_error, "comps ~q a ~16r~n", [Comps, BA]),
        forall(( sub_stmt(Prog, unit(PU, _, Body)), PU = pu(u(T,UC,_,_,_,O),_,_,_,_,_) ),
               ( findall(D-HU, ( between(0, 3, D), rd_analyze:dir_shift(Sh1), DM1 is 7 << Sh1, DV1 is D << Sh1,
                                 ( unit_hazard(Body, PU, in(w(KM, BA), w(DM1, DV1)), plain, none, HU) -> true ; HU = x ) ), HUs),
                 format(user_error, "  unit ~q ~q ~q: ~q~n", [O, T, UC, HUs]) ))
      ; true ) ; true ),
    ( memberchk(fallback, Ks) -> Kind = fallback ; Kind = refined ).

check_key(Prog, KM, A, TagM, AI, Key, Bnd, HA, AB, _M, Sh, K, Derived, Bad) :-
    key_bounds(Prog, w(KM, A), Sh, K, H, HDs),
    (   bound_is(Bnd, H, HDs) -> Bad = refined
    ;   alt_bound_is(Bnd, Prog, w(TagM, AI), HA, AB, Sh, K) -> Bad = fallback
    ;   Derived == true, bound_below(Bnd, H, HDs) -> Bad = tighter
    ;   Bad = bad(Key, Bnd, H-HDs) ).

key_bounds(Prog, A, Sh, K, H, HDs) :-
    ir_hazard(Prog, A, w(0, 0), plain, H0), H is max(0.0, H0),
    (   Sh == none -> HDs = none
    ;   K1 is K - 1, DM is 7 << Sh,
        findall(HD, ( between(0, K1, D), DV is D << Sh, ir_hazard(Prog, A, w(DM, DV), plain, HD0), HD is max(0.0, HD0) ), HDs) ).

bound_is(B-DBs, H, HDs) :- !, B =:= H, HDs \== none, maplist([X, Y]>>(X =:= Y), DBs, HDs).
bound_is(B, H, none) :- B =:= H.

bound_below(B-DBs, H, HDs) :- !, H =< B, HDs \== none, maplist([X, Y]>>(Y =< X), DBs, HDs).
bound_below(B, H, none) :- H =< B.

alt_bound_is(B-DBs, Prog, A, _, AB, Sh, K) :- !,
    B =:= AB, K1 is K - 1, DM is 7 << Sh,
    findall(HD, ( between(0, K1, D), DV is D << Sh, ir_hazard(Prog, A, w(DM, DV), plain, HD0), HD is float(min(max(0.0, HD0), AB)) ), HDs),
    maplist([X, Y]>>(X =:= Y), DBs, HDs).
alt_bound_is(B, _, _, _, AB, _, _) :- B =:= AB.
