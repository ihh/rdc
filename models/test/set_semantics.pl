% Proofs within a clause are one channel; two clauses add.
cell(x). cell(y).
porous(cave). porous(door). porous(vent).
r(x, y, y, x, 0.1) :- porous(_).
r(y, x, x, y, 0.1).
r(y, x, x, y, 0.2).
