% Geology reads and writes only the geology field. Occupants are copied
% through, or overwritten when cave collapses, at rates that never depend on
% who is there (the report's autonomy requirement).
r(c(rock, none), c(cave, O), c(fractured, none), c(cave, O), crack).
r(c(fractured, none), c(cave, O), c(cave, none), c(cave, O), erode).
r(c(cave, _), c(rock, none), c(fractured, none), c(rock, none), collapse).
r(c(fractured, none), c(rock, none), c(rock, none), c(rock, none), heal).
