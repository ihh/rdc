% Rejected: redefines the builtin ground/1.
cell(a). cell(b).
ground(a).
r(a, b, b, b, 1) :- ground(a).
