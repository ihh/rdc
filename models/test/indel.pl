% Internal insertions and deletions, a birth-death process on a polymer's
% interior (tests/test_polymers.mjs), close to TKF91 but with no insertion
% at the ends. A monomer is m(Type, In, Out), Type e for the two ends and i
% inside. Insertion, U-W to U-V-W: a reaction of U with an empty cell
% beside both makes V there, carries the out end of U's bond to W over to V
% (carry/2 on one end: W's in port is redirected to V, and the move cannot
% happen unless W is V's neighbour) and bonds U to V. Deletion, the
% reverse: a reaction of an inner monomer V with U, the one before it,
% carries the out end of V's bond to W over to U and empties V's cell. U's
% out must be bonded for an insertion, V's for a deletion, so nothing is
% inserted or deleted at the ends. An insertion has a chance at each cell
% beside both U and W, a deletion only along its bond, so insertion is
% slower per cell. Monomers also drift. On the Moore world.
world(moore).
cell(empty).
cell(m(T, I, O)) :- member(T, [e, i]), port(I), port(O), apart(I, O).
port(null).
port(D) :- direction(D).
apart(X, Y) :- ( X == null -> true ; Y == null -> true ; X \== Y ).

bond_dir(b, m(_, I, _), I, in).
bond_dir(b, m(_, _, O), O, out).

r(m(T, _, _), empty, empty, m(T, _, _), 1.0, _) :- carry(home:b, neighbour:b).
% insertion after U
r(m(T, I, O0), empty, m(T, I, D), m(i, E, _), 0.1, D) :-
    O0 \== null, is_opposite(E, D), apart(I, D), carry(home:b/out, neighbour:b/out).
% deletion of V, an inner monomer, whose in is bonded to U (the neighbour)
r(m(i, D, O0), m(T, I, _), empty, m(T, I, _), 0.4, D) :-
    O0 \== null, carry(home:b/out, neighbour:b/out).

color(empty, '#0b1018'). color(m(e, _, _), '#ffd36b'). color(m(i, _, _), '#7fd0ff').
