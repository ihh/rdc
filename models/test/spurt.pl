% A growth spurt (tests/test_polymers.mjs): a polymer extends at one end,
% its tip running through phases by a Markov chain, trans(I, J, Rate,
% Type): from phase I the tip extends into an empty neighbour at Rate (over
% the eight directions), leaving a monomer of Type behind and continuing in
% phase J. Self-loops extend within a phase, entries below the diagonal
% (J < I) return to earlier phases, and J = done ends the polymer with a
% plain monomer. One rule does all of it.
world(moore).
cell(empty).
cell(m(T, I, O)) :- type(T), port(I), port(O), apart(I, O).
cell(g(P, I)) :- phase(P), port(I).
port(null).
port(D) :- direction(D).
apart(X, Y) :- ( X == null -> true ; Y == null -> true ; X \== Y ).

phase(P) :- member(P, [1, 2, 3]).
type(T) :- member(T, [a, b, c, end]).

% the chain: a long run of a, a shorter one of b, a run of c that may go
% back to phase 1, and stops from phase 3
trans(1, 1, 2.0, a).  trans(1, 2, 0.4, a).
trans(2, 2, 1.0, b).  trans(2, 3, 0.5, b).
trans(3, 3, 1.0, c).  trans(3, 1, 0.2, c).  trans(3, done, 0.3, c).

bond_dir(b, m(_, I, _), I, in).
bond_dir(b, m(_, _, O), O, out).
bond_dir(b, g(_, I), I, in).

% the tip extends: it becomes a monomer of the transition's type, bonded
% forward, and the new cell continues in the next phase (or ends)
r(g(P, I), empty, m(T, I, D), Next, R, D) :-
    trans(P, Q, R0, T), R is R0 / 8, is_opposite(E, D), apart(I, D),
    ( Q == done -> Next = m(end, E, null) ; Next = g(Q, E) ).

color(empty, '#0b1018'). color(m(a, _, _), '#e5534b'). color(m(b, _, _), '#57c26b').
color(m(c, _, _), '#4f8fe8'). color(m(end, _, _), '#f2e8c9'). color(g(_, _), '#ffd36b').
