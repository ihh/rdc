% Side view: a von Neumann lattice with gravity. Models see up, down and level
% directions, and left/right as a mirror pair, but no rotation: turning by 90
% degrees is not meaningful in this world.
neighbours([d(1,0), d(0,1), d(-1,0), d(0,-1)]).
boundary(periodic, periodic).
exports([is_up/1, is_down/1, is_level/1, is_mirror/2]).
is_down(D) :- offset(D, d(0,1)).
is_up(D) :- offset(D, d(0,-1)).
is_level(D) :- offset(D, d(_,0)).
is_mirror(A, B) :- offset(A, d(X,Y)), X2 is -X, offset(B, d(X2,Y)).
