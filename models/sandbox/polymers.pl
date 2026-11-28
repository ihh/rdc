% sandbox: polymers
% title: Polymers
% about: Monomers that drift, carry their bonds, and assemble into chains and rings.
% bonds: yes
% label: poly(plain,null,null) = monomer
%
% Polymers as doubly linked lists (models/test/chain.pl, assemble.pl): a
% monomer poly(Kind, In, Out) holds two ports of the bond pair poly_b,
% In pointing at the monomer before it and Out at the one after (null at a
% chain's ends). A monomer drifts into an empty neighbour carrying both its
% bonds (carry/2), so chains stay connected. Two neighbours whose facing
% ports are free bond at a low rate, and a bond breaks at a lower one, so
% free monomers assemble into chains and rings. A monomer never points its
% in and out the same way.
%
% Kind is open: poly_kind/1 has a clause here (plain) and one in each
% module that lays monomers of its own (birthdeath, diamond, tendril), so
% everything that rides on poly_b drifts, bonds and unbonds alike.
cell(poly(K, I, O)) :- poly_kind(K), poly_port(I), poly_port(O), poly_apart(I, O).
poly_kind(plain).
poly_port(null).
poly_port(D) :- direction(D).
poly_apart(X, Y) :- ( X == null -> true ; Y == null -> true ; X \== Y ).

core_thing(poly(_, _, _)).

bond_dir(poly_b, poly(_, I, _), I, in).
bond_dir(poly_b, poly(_, _, O), O, out).

% drift, carrying both bonds
poly(K, _, _) + empty => empty + poly(K, _, _) @ 1.0 :- carry(home:poly_b, neighbor:poly_b).
% a bond forms between facing free ports, and breaks
poly(K1, I1, null) + poly(K2, null, O2) => poly(K1, I1, D) + poly(K2, E, O2) @ 0.05 :- dir(D), is_opposite(E, D), poly_apart(I1, D), poly_apart(E, O2).
poly(K1, I1, D) + poly(K2, E, O2) => poly(K1, I1, null) + poly(K2, null, O2) @ 0.01 :- dir(D), is_opposite(E, D).

color(poly(plain, _, _), '#7fd0ff').
% the bonds, drawn between the monomers' centres (diamonds and tendrils share them)
bond_style(poly_b, [color('#e8eef7'), width(0.28), radius(0.3)]).

palette(poly(plain, null, null)).
overwrites(poly(plain, null, null), empty).

% a new world: four chains of five, running east, and a dozen free monomers
begin :-
    forall(between(1, 4, _), ( poly_chain(5) -> true ; true )),
    forall(between(1, 12, _), ( core_spot(1, 1, X, Y) -> write(X, Y, poly(plain, null, null)) ; true )).
poly_chain(L) :-
    core_spot(L, 1, X, Y), L1 is L - 1,
    forall(between(0, L1, K),
           ( XK is X + K,
             ( K =:= 0 -> I = null ; I = 4 ),          % in: west, to the monomer before
             ( K =:= L1 -> O = null ; O = 0 ),         % out: east, to the one after
             write(XK, Y, poly(plain, I, O)) )).
