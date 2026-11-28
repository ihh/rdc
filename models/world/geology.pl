% Geology is a noisy biased voter model on solid (rock, fertile) and open
% (cave) ground. A cell adopts its neighbour's kind of ground by copying it:
% solid next to cave opens, cave next to solid fills in (taking the
% neighbour's solid type), at different rates (the bias). Rare spontaneous
% flips seed defects, so coarsening stops at blobs of finite size. Rates never
% read occupants, plants or scent (the report's autonomy requirement); what is
% on cave that fills in is lost.
solid_type(rock). solid_type(fertile).
c(G, none, none, none) + c(cave, O, P, S) => c(cave, none, none, none) + c(cave, O, P, S) @ open :- solid_type(G).
c(cave, _, _, _) + c(G, none, none, none) => c(G, none, none, none) + c(G, none, none, none) @ fill :- solid_type(G).
c(G, none, none, none) + B => c(cave, none, none, none) + B @ open_defect :- solid_type(G).
c(cave, _, _, _) + B => c(rock, none, none, none) + B @ fill_defect.
c(rock, none, none, none) + B => c(fertile, none, none, none) + B @ enrich.
c(fertile, none, none, none) + B => c(rock, none, none, none) + B @ deplete.
