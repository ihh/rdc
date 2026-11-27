% sandbox: diamond
% title: Diamond builders
% about: A seed that sends a builder round a loop and closes a diamond of four monomers.
% needs: polymers
% bonds: yes
% label: dia(go) = diamond seed
%
% The builder of models/test/diamond.pl, laying polymers' monomers: the
% seed dia(go) parks, dia(parked(Out)), and sends a builder dia(b(K, In))
% north-west; the builder steps north-east and south-east, leaving a
% monomer poly(dia, In, Out) at each cell it leaves (bonded to the one
% before and to itself), and its fourth step, south-west, lands on the
% parked seed: both become monomers, closing a loop of four diagonal bonds
% round one empty cell. The seed reacts with nothing but the returning
% builder. A builder whose next cell is taken waits for it to clear. Once
% closed, the loop is an ordinary polymer: it drifts, flexes, and may
% break.
poly_kind(dia).
cell(dia(go)).
cell(dia(parked(D))) :- direction(D).
cell(dia(b(K, I))) :- member(K, [1, 2, 3]), direction(I).
core_thing(dia(_)).

bond_dir(poly_b, dia(parked(O)), O, out).
bond_dir(poly_b, dia(b(_, I)), I, in).

% the builder's steps (1 south-east, 3 south-west, 5 north-west, 7 north-east)
dia_step(1, 5). dia_step(2, 7). dia_step(3, 1). dia_step(4, 3).

r(dia(go), empty, dia(parked(D)), dia(b(1, E)), 1.0, D) :- dia_step(1, D), is_opposite(E, D).
r(dia(b(K, I)), empty, poly(dia, I, D), dia(b(K1, E)), 1.0, D) :-
    K1 is K + 1, K1 =< 3, dia_step(K1, D), is_opposite(E, D), poly_apart(I, D).
r(dia(b(3, I)), dia(parked(O)), poly(dia, I, D), poly(dia, E, O), 1.0, D) :-
    dia_step(4, D), is_opposite(E, D), poly_apart(I, D), poly_apart(E, O).

color(dia(go), '#ffd36b'). color(dia(parked(_)), '#ffd36b').
color(dia(b(_, _)), '#e5534b'). color(poly(dia, _, _), '#c792ea').

palette(dia(go)).
tool(dia(go), brush).
tool_radius(dia(go), 0, 0, 0).
overwrites(dia(go), empty).
overwrites(empty, dia(go)).

% a new world: three seeds, each with room for its loop
begin :- forall(between(1, 3, _), ( core_spot(3, 3, X, Y) -> X1 is X + 1, Y1 is Y + 2, write(X1, Y1, dia(go)) ; true )).
