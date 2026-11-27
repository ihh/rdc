% Template-directed replication (tests/test_rna.mjs), in the manner of
% carnaval: the folding model of rna.pl, with free monomers (single bases
% with no bonds) in solution and ligation. A free monomer pairs with a base
% of a strand like any other base. Two neighbouring paired cells whose
% template bases are bonded, p to q, join their other two bases with a bond
% from q's to p's: the new strand runs antiparallel to its template, as
% the parallel and antiparallel designations require (par meets par, anti
% meets anti). A copy grows this way, base by base, and comes away as its
% bases unpair. Everything a ligation reads and writes is in its two
% cells.
include('rna.pl').

% the template's bases parallel, the copy's antiparallel
r(pr(P1, A1, IP1, D, null, OA1), pr(P2, A2, O, OP2, IA2, null),
  pr(P1, A1, IP1, D, D, OA1), pr(P2, A2, O, OP2, IA2, O), 0.2, D) :-
    is_opposite(O, D).
% the template's bases antiparallel, the copy's parallel
r(pr(P1, A1, null, OP1, IA1, D), pr(P2, A2, IP2, null, O, OA2),
  pr(P1, A1, D, OP1, IA1, D), pr(P2, A2, IP2, O, O, OA2), 0.2, D) :-
    is_opposite(O, D).
