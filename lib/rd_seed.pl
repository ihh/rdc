:- module(rd_seed, [ seed_random/1 ]).   % +Seed

/** <module> Seeding the random generator from a small integer.

set_random(seed(S)) cannot take S directly on SWI-Prolog 9.0.4 (macOS): every
S below 2^32 gives one stream, S below 2^64 depends only on its high 32 bits,
and the first draws from consecutive larger seeds are strongly correlated. So
S is expanded to 256 well-mixed bits by four steps of the SplitMix64 generator.
*/

seed_random(Seed) :-
    X0 is Seed /\ 0xFFFFFFFFFFFFFFFF,
    splitmix(X0, X1, A),
    splitmix(X1, X2, B),
    splitmix(X2, X3, C),
    splitmix(X3, _, D),
    Big is (1 << 256) + (A << 192) + (B << 128) + (C << 64) + D,
    set_random(seed(Big)).

splitmix(X0, X, Z) :-
    X is (X0 + 0x9E3779B97F4A7C15) /\ 0xFFFFFFFFFFFFFFFF,
    Z1 is ((X xor (X >> 30)) * 0xBF58476D1CE4E5B9) /\ 0xFFFFFFFFFFFFFFFF,
    Z2 is ((Z1 xor (Z1 >> 27)) * 0x94D049BB133111EB) /\ 0xFFFFFFFFFFFFFFFF,
    Z is Z2 xor (Z2 >> 31).
