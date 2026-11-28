% RNA strands that decay (tests/test_rna.mjs): models/test/rna.pl with two
% site reactions on single bases, in 21-bit states. A base decays and
% releases its backbone bonds, so its neighbors on the strand let go at
% once; an a mutates to a g, its ports copied through unchanged.
world(moore).

base(B) :- member(B, [a, c, g, u]).
pairs(a, u). pairs(u, a). pairs(g, c). pairs(c, g). pairs(g, u). pairs(u, g).

port(null).
port(D) :- direction(D).
apart(X, Y) :- ( X == null -> true ; Y == null -> true ; X \== Y ).

cell(empty).
cell(s(B, I, O)) :- base(B), port(I), port(O), apart(I, O).
cell(pr(P, A, IP, OP, IA, OA)) :- pairs(P, A), port(IP), port(OP), port(IA), port(OA),
    apart(IP, OP), apart(IA, OA), apart(OP, OA), apart(IP, IA).

bond_dir(single, s(_, I, _), I, in).
bond_dir(single, s(_, _, O), O, out).
bond_dir(par, pr(_, _, I, _, _, _), I, in).
bond_dir(par, pr(_, _, _, O, _, _), O, out).
bond_dir(anti, pr(_, _, _, _, I, _), I, in).
bond_dir(anti, pr(_, _, _, _, _, O), O, out).
% par meets par, anti meets anti, a single base meets either
bond_compatible(K, K).
bond_compatible(single, par). bond_compatible(par, single).
bond_compatible(single, anti). bond_compatible(anti, single).

% unpairing: a weaker pair breaks faster
unpair_rate(P, A, R) :- ( member(P-A, [g-c, c-g]) -> R = 0.05 ; member(P-A, [a-u, u-a]) -> R = 0.2 ; R = 0.5 ).

% a single base steps into an empty neighbour
r(s(B, _, _), empty, empty, s(B, _, _), 1.0, _) :- carry(home:single, neighbour:single).
% a single base steps onto a complementary one and they pair, the mover
% parallel or antiparallel
r(s(B1, _, _), s(B2, _, _), empty, pr(B1, B2, _, _, _, _), 0.5, _) :-
    pairs(B1, B2), carry(home:single, neighbour:par), carry(neighbour:single, neighbour:anti).
r(s(B1, _, _), s(B2, _, _), empty, pr(B2, B1, _, _, _, _), 0.5, _) :-
    pairs(B1, B2), carry(home:single, neighbour:anti), carry(neighbour:single, neighbour:par).
% a base leaves a pair for an empty neighbour
r(pr(P, A, _, _, _, _), empty, s(A, _, _), s(P, _, _), R, _) :-
    unpair_rate(P, A, R), carry(home:par, neighbour:single), carry(home:anti, home:single).
r(pr(P, A, _, _, _, _), empty, s(P, _, _), s(A, _, _), R, _) :-
    unpair_rate(P, A, R), carry(home:anti, neighbour:single), carry(home:par, home:single).

color(empty, '#0b1018').
color(s(a, _, _), '#e5534b'). color(s(c, _, _), '#4f8fe8'). color(s(g, _, _), '#57c26b'). color(s(u, _, _), '#e8c547').
color(pr(_, _, _, _, _, _), '#f2e8c9').
s(_, _, _) => empty @ 0.01 :- release(home:single).
s(a, I, O) => s(g, I, O) @ 0.05.
