% A model none of whose rules can fire (the only rate is 0): it compiles, its
% bound is 0, and time still passes in runUntil (regression: the compiler
% used to backtrack for ever, and runUntil to loop, on such a model).
cell(empty). cell(wall).
r(wall, wall, wall, wall, 0.0).
