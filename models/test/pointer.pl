% Geometry of the direction built-ins: a pointer cell acts only in one
% direction (forward, opposite, or next clockwise from its heading) and marks
% the empty neighbour it acts on.
cell(e). cell(m).
cell(p(K, H)) :- member(K, [fwd, opp, next]), direction(H).
r(p(fwd, H), e, p(fwd, H), m, 1.0, H).
r(p(opp, H), e, p(opp, H), m, 1.0, D) :- is_opposite(D, H).
r(p(next, H), e, p(next, H), m, 1.0, D) :- is_next_dir(H, D).
