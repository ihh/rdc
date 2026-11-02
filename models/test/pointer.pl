% Geometry of the direction built-ins: a pointer cell acts only in one
% direction (forward, opposite, or next clockwise from its heading) and marks
% the empty neighbour it acts on.
cell(e). cell(m).
cell(p(K, H)) :- member(K, [fwd, opp, next]), direction(H).
dir(p(fwd, H), H, 1).
dir(p(opp, H), D, 1) :- is_opposite(D, H).
dir(p(next, H), D, 1) :- is_next_dir(H, D).
dir(p(_, _), _, 0).
r(p(K, H), e, p(K, H), m, 1.0).
