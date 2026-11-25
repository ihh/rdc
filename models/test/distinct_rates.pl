% A clause defines a set of answers r(A, B, C, D, R); each distinct answer is
% an event. Two proofs giving the same outcome at different rates are two
% events, whose rates add (0.1 + 0.2); a proof repeated with the same rate is
% one (set semantics within a clause).
cell(a). cell(b).
r(a, B, b, B, R) :- cell(B), member(R, [0.1, 0.2, 0.1]).
