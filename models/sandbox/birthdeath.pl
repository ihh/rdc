% sandbox: birthdeath
% title: Birth and death in chains
% about: Monomers inserted into and deleted from the inside of polymers.
% needs: polymers
% bonds: yes
%
% Internal insertions and deletions on the polymers (models/test/indel.pl),
% a birth-death process close to TKF91 with nothing inserted at the ends.
% Insertion, U-W to U-V-W: a reaction of U with an empty cell beside both
% U and W makes V there (kind bd), carries the out end of U's bond to W
% over to V (W's in port follows; the move cannot happen unless W is V's
% neighbour) and bonds U to V. Deletion, the reverse: an inner monomer V
% (both ports bonded) reacts with U, the monomer before it, carries the out
% end of its bond to W over to U and empties its cell. Only plain and bd
% monomers die, so the loops the builders lay keep their shape.
poly_kind(bd).
bd_mortal(plain). bd_mortal(bd).

% insertion after U
poly(K, I, O0) + empty => poly(K, I, D) + poly(bd, E, _) @ 0.1 :- dir(D), O0 \== null, is_opposite(E, D), poly_apart(I, D), carry(home:poly_b/out, neighbor:poly_b/out).
% deletion of V, an inner monomer, whose in is bonded to U (the neighbour)
poly(KV, D, O0) + poly(K, I, _) => empty + poly(K, I, _) @ 0.4 :- dir(D), bd_mortal(KV), O0 \== null, carry(home:poly_b/out, neighbor:poly_b/out).

color(poly(bd, _, _), '#f778ba').

% a new world: two longer chains, of eight
begin :- forall(between(1, 2, _), ( poly_chain(8) -> true ; true )).
