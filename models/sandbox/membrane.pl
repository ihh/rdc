% sandbox: membrane
% title: Membranes
% about: Closed rings of wall monomers that flex as they drift, and hold the particles inside.
% bonds: yes
% label: mem(p) = particle
%
% The flexible wall of models/test/membrane.pl: a closed ring of monomers
% mem(w(In, Out)) on its own bond pair, mem_b, whose ports hold only
% orthogonal directions. A wall monomer steps into an empty neighbour in
% any of the eight directions, carrying its bonds; a step that would leave
% a bond diagonal cannot happen, so the ring stays 4-connected while it
% flexes. A particle mem(p) steps only orthogonally, so it can never pass
% between two bonded wall cells, and a ring holds the particles inside it.
cell(mem(p)).
cell(mem(w(I, O))) :- mem_port(I), mem_port(O).
core_thing(mem(_)).
mem_port(null).
mem_port(D) :- core_key_dir(_, D).          % orthogonal directions only

bond_dir(mem_b, mem(w(I, _)), I, in).
bond_dir(mem_b, mem(w(_, O)), O, out).

mem(w(_, _)) + empty => empty + mem(w(_, _)) @ 1.0 :- carry(home:mem_b, neighbor:mem_b).
mem(p) + empty => empty + mem(p) @ 4.0 :- dir(D), core_key_dir(_, D).

bond_style(mem_b, [color('#b9f5c4'), width(0.34), radius(0.2)]).
color(mem(w(_, _)), '#57c26b'). color(mem(p), '#f2c14e').

palette(mem(p)).
overwrites(mem(p), empty).

% a new world: two rings round a 4 x 4 interior, three particles in each.
% The ring runs clockwise round the 6 x 6 square's border: each cell's out
% port points at the next cell and its in port at the one before.
begin :- forall(between(1, 2, _), ( mem_ring -> true ; true )).
mem_ring :-
    core_spot(6, 6, X, Y),
    forall(mem_border(K, DX, DY), ( mem_border_dirs(K, I, O), X1 is X + DX, Y1 is Y + DY, write(X1, Y1, mem(w(I, O))) )),
    forall(member(DX-DY, [2-2, 3-3, 2-3]), ( X1 is X + DX, Y1 is Y + DY, write(X1, Y1, mem(p)) )).
% the 20 border cells of a 6 x 6 square in clockwise order from its
% top-left corner: K = 0..19 at offset (DX, DY)
mem_border(K, DX, DY) :- between(0, 19, K), mem_offset(K, DX, DY).
mem_offset(K, K, 0) :- K =< 5.
mem_offset(K, 5, DY) :- K > 5, K =< 10, DY is K - 5.
mem_offset(K, DX, 5) :- K > 10, K =< 15, DX is 15 - K.
mem_offset(K, 0, DY) :- K > 15, DY is 20 - K.
% the direction from border cell K to cell K2
mem_border_dirs(K, I, O) :-
    KP is (K + 19) mod 20, KN is (K + 1) mod 20,
    mem_offset(K, X, Y), mem_offset(KP, XP, YP), mem_offset(KN, XN, YN),
    mem_dir(XP - X, YP - Y, I), mem_dir(XN - X, YN - Y, O).
mem_dir(DX0, DY0, D) :- DX is DX0, DY is DY0,
    ( DX =:= 1 -> D = 0 ; DY =:= 1 -> D = 2 ; DX =:= -1 -> D = 4 ; D = 6 ).
