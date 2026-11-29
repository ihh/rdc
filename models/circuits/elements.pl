% Circuit elements built from polymers (spec/circuits.md). Every element is
% a monomer whose ports (bond_dir/4) join it to its neighbors in a directed
% chain: an out port points at the next cell downstream and that cell's in
% port points back. A signal is a level held in each cell, 0 (low) or 1
% (high). It moves by one pair reaction: a cell takes the value its upstream
% partner sends through the bond, at rate hop. A wire cell that differs from
% its upstream partner is the front of an edge, so rising and falling edges
% both travel downstream one hop at a time, and never upstream, since only
% the downstream cell of a bond changes.
%
% Directions are those of the Moore world, clockwise from east (y down):
% 0 east, 1 south-east, 2 south, 3 south-west, 4 west, 5 north-west,
% 6 north, 7 north-east. Wires bend in all 8 directions, so two wires cross
% where one takes a diagonal step across the other's diagonal step. Gates,
% transistors and the perceptron's cells keep their ports orthogonal, which
% keeps their state counts small.
%
% The elements (In, Out and the like are ports; L, A, B levels):
%   w(In, Out, L)          a wire cell, ports may be null (a loose end)
%   inv(In, Out, L)        an inverter: holds its input, sends 1 - L
%   fan(In, OutA, OutB, L) a fan-out: one input, the same level on two outputs
%   gate(Op, InA, InB, Out, A, B)
%                          a two-input gate, Op one of nand, and, or, nor,
%                          xor, xnor; it holds both inputs and sends op(A, B)
%   tr(Kind, In, Ctl, Out, S, C)
%                          a transistor-like switch: the signal S passes when
%                          the control C opens it (nmos: C high, pmos: C
%                          low), and the output is low otherwise
%   switch(Out, L)         a manual switch, the source of a level
%   lamp(In, L)            a lamp, lit while its input is high (light/3)
%   bias(Out, B)           the perceptron's bias, the source of a partial sum
%   syn(In, X, Out, W, XL, S, E)
%                          a synapse on the sum bus: it holds the partial sum
%                          S from upstream and its input bit XL, and sends
%                          S + W * XL downstream; E is an error token on its
%                          way upstream (0 for none, or +1 or -1)
%   soma(In, Out, S)       the perceptron's output: holds the sum S and sends
%                          1 if S >= 0, else 0
%   tsoma(In, T, Out, S, TL)
%                          a trainable perceptron's output: as soma, and it
%                          holds the target TL that arrives on port T
%
% Port pairs: w is the main line of every element; x is a gate's second
% input and a fan-out's second output; c is a transistor's control; s is the
% perceptron's sum bus (a synapse's input bit arrives on x).

world(moore).

port(null).
port(D) :- direction(D).
orth(D) :- direction(D), is_orthogonal(D).
level(0).
level(1).
% the partial sums a sum bus may carry
sum_value(S) :- between(-8, 8, S).
weight(W) :- between(-2, 2, W).
op(nand). op(and). op(or). op(nor). op(xor). op(xnor).
tr_kind(nmos). tr_kind(pmos).

two_ports(null, null).
two_ports(null, D) :- direction(D).
two_ports(D, null) :- direction(D).
two_ports(A, B) :- direction(A), direction(B), A =\= B.
distinct3(A, B, C) :- A =\= B, A =\= C, B =\= C.
three_orth(A, B, C) :- orth(A), orth(B), orth(C), distinct3(A, B, C).
% a straight piece of bus: In opposite Out, the side port at right angles
straight(I, O) :- orth(O), is_opposite(I, O).
side(X, O) :- orth(X), orth(O), X =\= O, \+ is_opposite(X, O).

cell(empty).
cell(w(I, O, L)) :- port(I), port(O), two_ports(I, O), level(L).
cell(inv(I, O, L)) :- direction(I), direction(O), I =\= O, level(L).
cell(fan(I, A, B, L)) :- direction(I), direction(A), direction(B), distinct3(I, A, B), level(L).
cell(gate(Op, A, B, O, LA, LB)) :- op(Op), three_orth(A, B, O), level(LA), level(LB).
cell(tr(K, I, C, O, S, LC)) :- tr_kind(K), three_orth(I, C, O), level(S), level(LC).
cell(switch(O, L)) :- direction(O), level(L).
cell(lamp(I, L)) :- direction(I), level(L).
cell(bias(O, B)) :- orth(O), sum_value(B).
cell(syn(I, X, O, W, XL, S, E)) :- straight(I, O), side(X, O), weight(W), level(XL), sum_value(S), error(E).
cell(soma(I, O, S)) :- orth(I), orth(O), I =\= O, sum_value(S).
cell(tsoma(I, T, O, S, TL)) :- three_orth(I, T, O), sum_value(S), level(TL).
error(0). error(1). error(-1).

bond_dir(w, w(I, _, _), I, in).
bond_dir(w, w(_, O, _), O, out).
bond_dir(w, inv(I, _, _), I, in).
bond_dir(w, inv(_, O, _), O, out).
bond_dir(w, fan(I, _, _, _), I, in).
bond_dir(w, fan(_, A, _, _), A, out).
bond_dir(x, fan(_, _, B, _), B, out).
bond_dir(w, gate(_, A, _, _, _, _), A, in).
bond_dir(x, gate(_, _, B, _, _, _), B, in).
bond_dir(w, gate(_, _, _, O, _, _), O, out).
bond_dir(w, tr(_, I, _, _, _, _), I, in).
bond_dir(c, tr(_, _, C, _, _, _), C, in).
bond_dir(w, tr(_, _, _, O, _, _), O, out).
bond_dir(w, switch(O, _), O, out).
bond_dir(w, lamp(I, _), I, in).
bond_dir(s, bias(O, _), O, out).
bond_dir(s, syn(I, _, _, _, _, _, _), I, in).
bond_dir(x, syn(_, X, _, _, _, _, _), X, in).
bond_dir(s, syn(_, _, O, _, _, _, _), O, out).
bond_dir(s, soma(I, _, _), I, in).
bond_dir(w, soma(_, O, _), O, out).
bond_dir(s, tsoma(I, _, _, _, _), I, in).
bond_dir(x, tsoma(_, T, _, _, _), T, in).
bond_dir(w, tsoma(_, _, O, _, _), O, out).
bond_type(w, signal). bond_type(x, signal). bond_type(c, signal). bond_type(s, signal).

% --- what each element sends, and how it takes a value -------------------------

% sends(Cell, Dir, V): Cell sends the level V through its out port pointing
% in direction Dir
sends(w(_, D, L), D, L).
sends(inv(_, D, L), D, V) :- V is 1 - L.
sends(fan(_, D, _, L), D, L).
sends(fan(_, _, D, L), D, L).
sends(gate(Op, _, _, D, A, B), D, V) :- logic(Op, A, B, V).
sends(tr(K, _, _, D, S, C), D, V) :- passes(K, S, C, V).
sends(switch(D, L), D, L).
sends(soma(_, D, S), D, V) :- fires(S, V).
sends(tsoma(_, _, D, S, _), D, V) :- fires(S, V).

logic(nand, A, B, V) :- V is 1 - A * B.
logic(and, A, B, V) :- V is A * B.
logic(or, A, B, V) :- V is max(A, B).
logic(nor, A, B, V) :- V is 1 - max(A, B).
logic(xor, A, B, V) :- V is A xor B.
logic(xnor, A, B, V) :- V is 1 - (A xor B).

passes(nmos, S, C, V) :- V is S * C.
passes(pmos, S, C, V) :- V is S * (1 - C).

fires(S, 1) :- S >= 0.
fires(S, 0) :- S < 0.

% takes(Cell, Back, V, Cell2): Cell's in port pointing in direction Back
% takes the level V, and Cell2 is the cell holding it (only when it changes)
takes(w(B, O, L), B, V, w(B, O, V)) :- flip(L, V).
takes(inv(B, O, L), B, V, inv(B, O, V)) :- flip(L, V).
takes(fan(B, P, Q, L), B, V, fan(B, P, Q, V)) :- flip(L, V).
takes(gate(Op, B, Y, O, LA, LB), B, V, gate(Op, B, Y, O, V, LB)) :- flip(LA, V).
takes(gate(Op, Y, B, O, LA, LB), B, V, gate(Op, Y, B, O, LA, V)) :- flip(LB, V).
takes(tr(K, B, C, O, S, LC), B, V, tr(K, B, C, O, V, LC)) :- flip(S, V).
takes(tr(K, I, B, O, S, LC), B, V, tr(K, I, B, O, S, V)) :- flip(LC, V).
takes(lamp(B, L), B, V, lamp(B, V)) :- flip(L, V).
takes(syn(I, B, O, W, XL, S, E), B, V, syn(I, B, O, W, V, S, E)) :- flip(XL, V).
takes(tsoma(I, B, O, S, TL), B, V, tsoma(I, B, O, S, V)) :- flip(TL, V).

flip(0, 1).
flip(1, 0).

% The sum bus carries a partial sum: sends_sum/3 and takes_sum/4 as above.
sends_sum(bias(D, B), D, B).
sends_sum(syn(_, _, D, W, X, S, _), D, V) :- V0 is S + W * X, clamp(V0, V).
clamp(V0, V) :- V is max(-8, min(8, V0)).

takes_sum(syn(B, X, O, W, XL, _, E), B, V, syn(B, X, O, W, XL, V, E)).
takes_sum(soma(B, O, _), B, V, soma(B, O, V)).
takes_sum(tsoma(B, T, O, _, TL), B, V, tsoma(B, T, O, V, TL)).

% One reaction moves every signal: the downstream cell of a bond takes what
% the upstream cell sends through it, a level on the signal lines and a
% partial sum on the sum bus. It is written once for each kind of sender, so
% that the game layer's tables, keyed on the source state, stay small.
w(I, O, L) + V => w(I, O, L) + V2 @ hop :- dir(D), passed(w(I, O, L), D, V, V2).
inv(I, O, L) + V => inv(I, O, L) + V2 @ hop :- dir(D), passed(inv(I, O, L), D, V, V2).
fan(I, P, Q, L) + V => fan(I, P, Q, L) + V2 @ hop :- dir(D), passed(fan(I, P, Q, L), D, V, V2).
gate(Op, P, Q, O, A, B) + V => gate(Op, P, Q, O, A, B) + V2 @ hop :- dir(D), passed(gate(Op, P, Q, O, A, B), D, V, V2).
tr(K, I, C, O, S, LC) + V => tr(K, I, C, O, S, LC) + V2 @ hop :- dir(D), passed(tr(K, I, C, O, S, LC), D, V, V2).
switch(O, L) + V => switch(O, L) + V2 @ hop :- dir(D), passed(switch(O, L), D, V, V2).
soma(I, O, S) + V => soma(I, O, S) + V2 @ hop :- dir(D), passed(soma(I, O, S), D, V, V2).
tsoma(I, T, O, S, TL) + V => tsoma(I, T, O, S, TL) + V2 @ hop :- dir(D), passed(tsoma(I, T, O, S, TL), D, V, V2).
bias(O, B) + V => bias(O, B) + V2 @ hop :- dir(D), summed(bias(O, B), D, V, V2).
syn(I, P, O, W, XL, S, E) + V => syn(I, P, O, W, XL, S, E) + V2 @ hop :- dir(D), summed(syn(I, P, O, W, XL, S, E), D, V, V2).

passed(U, D, V, V2) :- sends(U, D, X), is_opposite(Back, D), takes(V, Back, X, V2).
summed(U, D, V, V2) :- sends_sum(U, D, X), is_opposite(Back, D), takes_sum(V, Back, X, V2).

% --- learning -------------------------------------------------------------------
%
% The perceptron rule, w := w + (t - y) x, done locally. While a trainable
% soma's output y differs from its target t it hands the error t - y to the
% last synapse upstream, at rate teach (the learning rate), if that synapse
% holds no token already. A synapse holding a token applies it to its own
% weight (if its input is high, within the weight range) and passes the token
% on upstream in the same event, to a synapse holding none; the bias takes
% it as a weight whose input is always high. Sums then flow downstream again
% as usual, so with teach small against hop the soma sees the new sum before
% it can teach again.
tsoma(I, T, O, S, TL) + syn(PI, X, PO, W, XL, S2, 0) => tsoma(I, T, O, S, TL) + syn(PI, X, PO, W, XL, S2, E) @ teach :-
    dir(I), is_opposite(PO, I), fires(S, Y), E is TL - Y, E =\= 0.
syn(I, X, O, W, XL, S, E) + syn(PI, X2, PO, W2, XL2, S2, 0) => syn(I, X, O, W1, XL, S, 0) + syn(PI, X2, PO, W2, XL2, S2, E) @ hop :-
    dir(I), E =\= 0, is_opposite(PO, I), learn(W, XL, E, W1).
syn(I, X, O, W, XL, S, E) + bias(PO, B) => syn(I, X, O, W1, XL, S, 0) + bias(PO, B1) @ hop :-
    dir(I), E =\= 0, is_opposite(PO, I), learn(W, XL, E, W1), B1 is max(-8, min(8, B + E)).
learn(W, XL, E, W1) :- W1 is max(-2, min(2, W + E * XL)).

rate(hop, 10.0).
rate(teach, 0.5).
