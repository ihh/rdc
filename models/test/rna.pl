% RNA folding as a two-tolerant walk (spec/polymer-proposal.md, carnaval):
% each base of a strand occupies a cell, and two bases may share a cell
% only if they pair. A single base is s(Base, In, Out), its two ports the
% backbone bonds to the bases before and after it. A paired cell is
% pr(BaseP, BaseA, InP, OutP, InA, OutA): one base designated parallel and
% the other antiparallel, each with its own two ports. Bonds go in any of
% the eight directions of the Moore world.
%
% Moves: a single base steps into an empty neighbour; it steps onto a
% complementary single base and the two pair (either may be the parallel
% one); a base leaves a pair for an empty neighbour. Each carries its
% backbone bonds, so strands stay connected, and a move that would stretch
% a bond cannot happen. The single-cell rules of the two-tolerant walk are
% in cell/1: no base points its in and out the same way (no pairing with
% the next-but-one base), and in a pair the two outs never point the same
% way, nor the two ins (no parallel stacking).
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
