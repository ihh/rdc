% sandbox: tendril
% title: Tendril builders
% about: A tip that grows a polymer in spurts, its phases a Markov chain.
% needs: polymers
% bonds: yes
% label: ten(tip(1,null)) = tendril tip
%
% The growth spurt of models/test/spurt.pl, laying polymers' monomers: the
% tip ten(tip(Phase, In)) runs a Markov chain over phases,
% ten_trans(I, J, Rate, Kind): from phase I it extends into an empty
% neighbour at Rate (over the eight directions), leaving a monomer of Kind
% bonded to the new tip, and continues in phase J. Self-loops extend within
% a phase, entries below the diagonal return to earlier phases, and done
% ends the tendril with a monomer of kind ten_end. Every transition needs
% the same empty neighbour, so crowding slows the tip without changing the
% odds.
poly_kind(K) :- member(K, [ten_a, ten_b, ten_c, ten_end]).
cell(ten(tip(P, I))) :- member(P, [1, 2, 3]), poly_port(I).
core_thing(ten(_)).

bond_dir(poly_b, ten(tip(_, I)), I, in).

% a long run of a, a shorter one of b, a run of c that may go back to
% phase 1, and stops from phase 3
ten_trans(1, 1, 2.0, ten_a).  ten_trans(1, 2, 0.4, ten_a).
ten_trans(2, 2, 1.0, ten_b).  ten_trans(2, 3, 0.5, ten_b).
ten_trans(3, 3, 1.0, ten_c).  ten_trans(3, 1, 0.2, ten_c).  ten_trans(3, done, 0.3, ten_c).

r(ten(tip(P, I)), empty, poly(T, I, D), Next, R, D) :-
    ten_trans(P, Q, R0, T), R is R0 / 8, is_opposite(E, D), poly_apart(I, D),
    ( Q == done -> Next = poly(ten_end, E, null) ; Next = ten(tip(Q, E)) ).

color(poly(ten_a, _, _), '#f0883e'). color(poly(ten_b, _, _), '#57c26b').
color(poly(ten_c, _, _), '#3fb8af'). color(poly(ten_end, _, _), '#f2e8c9').
color(ten(tip(_, _)), '#ffb000').

palette(ten(tip(1, null))).
tool(ten(tip(_, _)), brush).
tool_radius(ten(tip(_, _)), 0, 0, 0).
overwrites(ten(tip(1, null)), empty).
overwrites(empty, ten(tip(_, null))).

% a new world: two tips
begin :- forall(between(1, 2, _), ( core_spot(1, 1, X, Y) -> write(X, Y, ten(tip(1, null))) ; true )).
