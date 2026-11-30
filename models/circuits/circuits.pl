% Circuits: pseudo-digital logic built from polymers (spec/circuits.md).
% The elements and the reactions that move signals are in
% models/lib/circuit_elements.pl; this file lays out a demonstration board
% and adds the game layer: an engineer who walks the board and flips
% switches with space, and
% painting tools that flip switches and change a perceptron's weights (flip,
% raise and lower, used with radius 0, one cell a click).
%
% The board, from the top:
%   a row of single elements, each fed by switches and read by a lamp: the
%     six gates (NAND, AND, OR, NOR, XOR, XNOR), an inverter, and an nmos
%     and a pmos transistor, the control switch above, the signal switch to
%     the left;
%   a half adder (an XOR and an AND fed by two fan-outs, the wires crossing
%     on a diagonal), an SR latch of two cross-coupled NANDs (inputs active
%     low, so both switches start high), and a ring oscillator of three
%     inverters on a loop of 20 cells, tapped by a fan-out to a lamp;
%   a delay line of 30 hops from a switch to a lamp;
%   a perceptron: a bias and three synapses on a sum bus, each synapse fed
%     by a switch, and a soma that lights its lamp when the sum is at least
%     0; with weights 1, 1, 1 and bias -2 it computes the majority of its
%     three inputs; beside it a trainable perceptron, whose soma also takes
%     a target from a switch and teaches its synapses (circuit_elements.pl,
%     "learning"), and XOR built from four NANDs;
%   a feedforward net of three perceptrons computing XOR.

include('../lib/circuit_elements.pl').

init(empty, 1).
world_size(40, 40).

% --- the engineer -------------------------------------------------------------
%
% eng(F) walks the empty cells, facing F (orthogonal). An arrow steps it, or
% turns it to face whatever is in the way; space flips the switch it faces
% (one flip a press).

cell(eng(F)) :- orth(F).
key_dir(right, 0). key_dir(down, 2). key_dir(left, 4). key_dir(up, 6).
eng(_) + empty => empty + eng(D) @ R :- dir(D), key_dir(K, D), key(K, G), R = 8 * G, swap.
eng(F) + X => eng(D) + X @ R :- dir(D), key_dir(K, D), D =\= F, solid(X), key(K, G), R = 8 * G.
eng(F) + switch(O, L) => eng(F) + switch(O, L1) @ R :- dir(F), flip(L, L1), key(space, G), R = 20 * G.
key_repeat(space, inf, inf).
character(engineer, eng(6)).
spawn(engineer, 2, 1).
spawn(engineer, 2, 2).

solid(w(_, _, _)). solid(inv(_, _, _)). solid(fan(_, _, _, _)). solid(gate(_, _, _, _, _, _)).
solid(tr(_, _, _, _, _, _)). solid(switch(_, _)). solid(lamp(_, _)). solid(bias(_, _)).
solid(syn(_, _, _, _, _, _, _)). solid(soma(_, _, _)). solid(tsoma(_, _, _, _, _)). solid(eng(_)).

% --- painting tools -------------------------------------------------------------

palette(empty).
tool_radius(_, 0, 0, 0).
paint(flip, X, Y) :- read(X, Y, switch(O, L)), flip(L, L1), write(X, Y, switch(O, L1)).
% raise and lower a synapse's weight or the bias, within their ranges
paint(raise, X, Y) :- read(X, Y, syn(I, P, O, W, XL, S, E)), W < 2, W1 is W + 1, write(X, Y, syn(I, P, O, W1, XL, S, E)).
paint(raise, X, Y) :- read(X, Y, bias(O, B)), B < 8, B1 is B + 1, write(X, Y, bias(O, B1)).
paint(lower, X, Y) :- read(X, Y, syn(I, P, O, W, XL, S, E)), W > -2, W1 is W - 1, write(X, Y, syn(I, P, O, W1, XL, S, E)).
paint(lower, X, Y) :- read(X, Y, bias(O, B)), B > -8, B1 is B - 1, write(X, Y, bias(O, B1)).

% --- appearance -----------------------------------------------------------------

high_color('#ff6a3d').
low_color('#3b4654').
level_color(1, C) :- high_color(C).
level_color(0, C) :- low_color(C).

color(empty, '#12161c').
color(eng(_), '#12161c').
color(w(_, _, L), C) :- level_color(L, C).
color(fan(_, _, _, L), C) :- level_color(L, C).
color(inv(_, _, _), '#1d232b').
color(gate(_, _, _, _, _, _), '#1d232b').
color(tr(_, _, _, _, _, _), '#1d232b').
color(switch(_, _), '#1d232b').
color(lamp(_, 0), '#2a2722').
color(lamp(_, 1), '#ffe08a').
color(bias(_, B), C) :- weight_color(B, C).
color(syn(_, _, _, W, _, _, _), C) :- weight_color(W, C).
color(soma(_, _, _), '#1d232b').
color(tsoma(_, _, _, _, _), '#1d232b').
weight_color(W, '#2f8f5b') :- W > 0.
weight_color(0, '#4a525c').
weight_color(W, '#8e3f8f') :- W < 0.

gate_art(nand, 'delapouite/logic-gate-nand').
gate_art(and, 'delapouite/logic-gate-and').
gate_art(or, 'delapouite/logic-gate-or').
gate_art(nor, 'delapouite/logic-gate-nor').
gate_art(xor, 'delapouite/logic-gate-xor').
gate_art(xnor, 'delapouite/logic-gate-nxor').
% (the gate art points east, game-icons art faces north)
icon(gate(Op, _, _, O, A, B), Art, [color(C), face(O), turn(90)]) :- gate_art(Op, Art), logic(Op, A, B, V), level_color(V, C).
icon(inv(_, O, L), 'delapouite/logic-gate-not', [color(C), face(O), turn(90)]) :- flip(L, V), level_color(V, C).
icon(tr(K, _, _, _, S, LC), 'lorc/processor', [color(C), scale(0.8)]) :- passes(K, S, LC, V), level_color(V, C).
icon(switch(_, L), 'delapouite/toggles', [color(C)]) :- level_color(L, C).
icon(lamp(_, 1), 'lorc/light-bulb', [color('#fff4c2')]).
icon(lamp(_, 0), 'lorc/light-bulb', [color('#6b6250')]).
icon(syn(_, _, _, _, 1, _, _), 'delapouite/plain-circle', [color('#ffd27a'), scale(0.35)]).
icon(syn(_, _, _, _, _, _, E), 'delapouite/plain-circle', [color('#7fe0ff'), scale(0.2), at(0.3, -0.3)]) :- E =\= 0.
icon(tsoma(_, _, _, S, _), 'lorc/brain', [color(C)]) :- fires(S, V), level_color(V, C).
icon(soma(_, _, S), 'lorc/brain', [color(C)]) :- fires(S, V), level_color(V, C).
icon(eng(_), 'delapouite/person', [color('#7fe0ff'), scale(0.8)]).
icon(eng(F), 'lorc/arrowhead', [color('#7fe0ff'), scale(0.35), at(DX, DY), face(F), turn(-135)]) :- compass(_, F, X, Y), DX is 0.35 * X, DY is 0.35 * Y.

bond_style(w, [color('#9aa6b2'), width(0.2), radius(0.3)]).
bond_style(x, [color('#9aa6b2'), width(0.2), radius(0.3)]).
bond_style(c, [color('#c08fe0'), width(0.2), radius(0.3)]).
bond_style(s, [color('#5fb4f0'), width(0.3), radius(0.3)]).

light(lamp(_, 1), 2, '#ffd27a').
ambient_light(0.6).

% --- the layout ------------------------------------------------------------------
%
% part(X, Y, State) places an element, its ports written as compass names;
% run(X, Y, Moves) lays a wire from the element at (X, Y) along Moves (compass
% names), each cell on the way a wire whose in port points back along the
% step that reached it and whose out port points along the next step; the
% last step enters the receiving element, which part/3 places. Parts are
% written after the runs, so a part on a run's path (an inverter on the ring)
% replaces the wire there.

begin :- forall(run(X, Y, Ms), lay(X, Y, Ms)), forall(part(X, Y, S0), ( named(S0, S), write(X, Y, S) )).

compass(e, 0, 1, 0). compass(se, 1, 1, 1). compass(s, 2, 0, 1). compass(sw, 3, -1, 1).
compass(w, 4, -1, 0). compass(nw, 5, -1, -1). compass(n, 6, 0, -1). compass(ne, 7, 1, -1).

lay(_, _, [_]).
lay(X, Y, [M, N|Ms]) :-
    compass(M, D, DX, DY), compass(N, E, _, _),
    X1 is X + DX, Y1 is Y + DY, B is (D + 4) mod 8,
    write(X1, Y1, w(B, E, 0)),
    lay(X1, Y1, [N|Ms]).

% a state with its compass names replaced by direction numbers
named(S0, S) :- S0 =.. [F|As0], named_args(As0, As), S =.. [F|As].
named_args([], []).
named_args([A|As], [D|Ds]) :- named_arg(A, D), named_args(As, Ds).
named_arg(A, D) :- compass(A, D, _, _).
named_arg(A, A) :- number(A).
named_arg(A, A) :- atom(A), \+ compass_name(A).
compass_name(A) :- compass(A, _, _, _).

% the row of single elements: a gate at (GX, 4) fed from switches at
% (GX - 1, 1) and (GX + 1, 1), its lamp at (GX, 7)
unit(Op, GX) :- member(Op-GX, [nand-2, and-6, or-10, nor-14, xor-18, xnor-22]).
part(X, 1, switch(s, 0)) :- unit(_, GX), X is GX - 1.
part(X, 1, switch(s, 0)) :- unit(_, GX), X is GX + 1.
part(GX, 4, gate(Op, w, e, s, 0, 0)) :- unit(Op, GX).
part(GX, 7, lamp(n, 0)) :- unit(_, GX).
run(X, 1, [s, s, s, e]) :- unit(_, GX), X is GX - 1.
run(X, 1, [s, s, s, w]) :- unit(_, GX), X is GX + 1.
run(GX, 4, [s, s, s]) :- unit(_, GX).
% the inverter
part(26, 1, switch(s, 0)).
run(26, 1, [s, s, s]).
part(26, 4, inv(n, s, 0)).
run(26, 4, [s, s, s]).
part(26, 7, lamp(n, 0)).
% the transistors: the signal from the west, the control from the north, out
% to the east and down to the lamp
tr_unit(nmos, 30). tr_unit(pmos, 34).
part(X, 1, switch(s, 0)) :- tr_unit(_, GX), X is GX - 1.
part(GX, 1, switch(s, 0)) :- tr_unit(_, GX).
part(GX, 4, tr(K, w, n, e, 0, 0)) :- tr_unit(K, GX).
part(X, 7, lamp(n, 0)) :- tr_unit(_, GX), X is GX + 1.
run(X, 1, [s, s, s, e]) :- tr_unit(_, GX), X is GX - 1.
run(GX, 1, [s, s, s]) :- tr_unit(_, GX).
run(GX, 4, [e, s, s, s]) :- tr_unit(_, GX).

% the half adder: A at (2, 10), B at (12, 10), sum lamp at (5, 18), carry
% lamp at (9, 18); A's wire to the AND and B's wire to the XOR cross between
% (7, 13)-(8, 14) and (8, 13)-(7, 14)
part(2, 10, switch(s, 0)).
run(2, 10, [s, s]).
part(2, 12, fan(n, s, e, 0)).
run(2, 12, [s, s, se, se, e]).
run(2, 12, [e, e, e, e, se, se, s, s, e]).
part(12, 10, switch(s, 0)).
run(12, 10, [s, s]).
part(12, 12, fan(n, s, sw, 0)).
run(12, 12, [s, sw, sw, s, w]).
run(12, 12, [sw, w, w, w, sw, sw, s, w]).
part(5, 16, gate(xor, w, e, s, 0, 0)).
run(5, 16, [s, s]).
part(5, 18, lamp(n, 0)).
part(9, 16, gate(and, w, e, s, 0, 0)).
run(9, 16, [s, s]).
part(9, 18, lamp(n, 0)).

% the SR latch: not-S at (16, 14), not-R at (16, 18); Q lamp at (22, 14),
% not-Q lamp at (22, 18); the feedback wires cross between (20, 15)-(19, 16)
% and (20, 16)-(19, 15)
part(16, 14, switch(e, 1)).
run(16, 14, [e, e]).
part(18, 14, gate(nand, w, s, e, 0, 0)).
run(18, 14, [e, e]).
part(20, 14, fan(w, e, s, 0)).
run(20, 14, [e, e]).
part(22, 14, lamp(w, 0)).
run(20, 14, [s, sw, sw, s]).
part(16, 18, switch(e, 1)).
run(16, 18, [e, e]).
part(18, 18, gate(nand, w, n, e, 0, 0)).
run(18, 18, [e, e]).
part(20, 18, fan(w, e, n, 0)).
run(20, 18, [e, e]).
part(22, 18, lamp(w, 0)).
run(20, 18, [n, n, nw, w, n]).

% the ring oscillator: a loop of 20 cells round the rectangle from (28, 11)
% to (34, 15), with inverters at (31, 11), (34, 13) and (31, 15), and a
% fan-out at (28, 13) tapping it to the lamp at (26, 13)
part(28, 13, fan(s, n, w, 0)).
run(28, 13, [n, n, e, e, e, e, e, e, s, s, s, s, w, w, w, w, w, w, n, n]).
part(31, 11, inv(w, e, 0)).
part(34, 13, inv(n, s, 0)).
part(31, 15, inv(e, w, 0)).
run(28, 13, [w, w]).
part(26, 13, lamp(e, 0)).

% the delay line: 30 hops from the switch at (2, 21) to the lamp at (32, 21)
part(2, 21, switch(e, 0)).
run(2, 21, [e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e, e]).
part(32, 21, lamp(w, 0)).

% the perceptron: bias at (4, 28), synapses at (5..7, 28) fed from switches at
% (5..7, 25), soma at (8, 28), lamp at (10, 28)
part(4, 28, bias(e, -2)).
part(X, 28, syn(w, n, e, 1, 0, 0, 0)) :- member(X, [5, 6, 7]).
part(X, 25, switch(s, 0)) :- member(X, [5, 6, 7]).
run(X, 25, [s, s, s]) :- member(X, [5, 6, 7]).
part(8, 28, soma(w, e, 0)).
run(8, 28, [e, e]).
part(10, 28, lamp(w, 0)).

% the trainable perceptron: bias at (16, 28), synapses at (17..19, 28) fed
% from switches at (17..19, 25), a trainable soma at (20, 28) whose target
% comes from the switch at (20, 31), lamp at (22, 28); it starts with every
% weight and the bias at 0
part(16, 28, bias(e, 0)).
part(X, 28, syn(w, n, e, 0, 0, 0, 0)) :- member(X, [17, 18, 19]).
part(X, 25, switch(s, 0)) :- member(X, [17, 18, 19]).
run(X, 25, [s, s, s]) :- member(X, [17, 18, 19]).
part(20, 28, tsoma(w, s, e, 0, 0)).
part(20, 31, switch(n, 0)).
run(20, 31, [n, n, n]).
run(20, 28, [e, e]).
part(22, 28, lamp(w, 0)).

% XOR from four NANDs: n1 = NAND(A, B) at (28, 27), n2 = NAND(A, n1) at
% (32, 25), n3 = NAND(B, n1) at (32, 29), out = NAND(n2, n3) at (34, 27);
% A from the switch at (24, 24), B from (24, 30), lamp at (36, 27)
part(24, 24, switch(e, 0)).
part(25, 24, fan(w, e, se, 0)).
run(25, 24, [se, se, e, s]).
run(25, 24, [e, e, e, e, e, e, e, s]).
part(24, 30, switch(e, 0)).
part(25, 30, fan(w, e, ne, 0)).
run(25, 30, [ne, ne, e, n]).
run(25, 30, [e, e, e, e, e, e, e, n]).
part(28, 27, gate(nand, n, s, e, 0, 0)).
run(28, 27, [e, e]).
part(30, 27, fan(w, ne, se, 0)).
run(30, 27, [ne, e, n]).
run(30, 27, [se, e, s]).
part(32, 25, gate(nand, n, s, e, 0, 0)).
run(32, 25, [e, e, s, s]).
part(32, 29, gate(nand, s, n, e, 0, 0)).
run(32, 29, [e, e, n, n]).
part(34, 27, gate(nand, n, s, e, 0, 0)).
run(34, 27, [e, e]).
part(36, 27, lamp(w, 0)).

% A feedforward net of three perceptrons computing XOR: hidden h1 = OR
% (weights 1, 1, bias -1) on row 34 and h2 = NAND (-1, -1, bias 1) on row
% 38, both fed by x1 (the switch at (2, 33)) and x2 (the switch at (4,
% 39)), and the output AND(h1, h2) (1, 1, bias -2) on row 36, lamp at
% (25, 36). The two fan-out branches to h2 and h1 cross between
% (6, 36)-(7, 37) and (6, 37)-(7, 36).
part(2, 33, switch(e, 0)).
part(3, 33, fan(w, e, s, 0)).
run(3, 33, [e, e, e, e, e, e, e, e, s]).
run(3, 33, [s, s, se, e, e, se, e, e, e, e, s]).
part(4, 39, switch(e, 0)).
part(5, 39, fan(w, e, n, 0)).
run(5, 39, [e, e, e, e, e, e, e, n]).
run(5, 39, [n, ne, ne, e, e, e, e, e, n, n]).
part(10, 34, bias(e, -1)).
part(11, 34, syn(w, n, e, 1, 0, 0, 0)).
part(12, 34, syn(w, s, e, 1, 0, 0, 0)).
part(13, 34, soma(w, e, 0)).
run(13, 34, [e, e, e, e, e, e, e, e, s, s]).
part(10, 38, bias(e, 1)).
part(11, 38, syn(w, n, e, -1, 0, 0, 0)).
part(12, 38, syn(w, s, e, -1, 0, 0, 0)).
part(13, 38, soma(w, e, 0)).
run(13, 38, [e, e, e, e, e, e, e, e, e, n, n]).
part(20, 36, bias(e, -2)).
part(21, 36, syn(w, n, e, 1, 0, 0, 0)).
part(22, 36, syn(w, s, e, 1, 0, 0, 0)).
part(23, 36, soma(w, e, 0)).
run(23, 36, [e, e]).
part(25, 36, lamp(w, 0)).
