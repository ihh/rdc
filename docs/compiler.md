# How the compiler and the kernels work

How a model becomes a WebAssembly module, how the module chooses what happens
next, and what an attempt costs. Measurements quoted along the way were taken as
each part was built; [results.md](results.md) has the summary tables.

## How it compiles

```
model.pl --rd_load--> sandboxed tabled module + clause data
         --rd_type--> factored cell type with a bit layout
         --rd_unfold--> reaction clauses with helpers unfolded where it pays
         --rd_analyze--> residual cases: tests, key fields, copies, tables, bound M
                         (--rd_lower--> or a clause body as code: paths, leaf tables)
         --rd_units--> dispatch groups of merged, compressed units
         --rd_ir--> the pair program (a register-machine IR), its bounds and certificate
         --rd_codegen + rd_wasm--> model.wasm + model.json (metadata, certificate)
```

**Cell type inference** (`lib/rd_type.pl`). Goals in a `cell/1` clause body
that share no variables are independent, so the clause denotes a product and is
never enumerated. Each component is enumerated on its own, grouped by principal
functor, and split into the finest product partition of argument positions.
Constant fields fold into the skeleton and single-alternative sub-types are
inlined. The result is a tagged union of products with a bit layout.
Alternatives from different `cell/1` clauses must be disjoint (checked) so the
encoding is injective. States are limited to 64 bits by default. With
`--wide` a state may take any number of bits: one wider than 64 takes
several words (see "Wide cells and the cell layout" below).

**Specialization on A and B** (`lib/rd_analyze.pl`). Each reaction clause is
matched, by Prolog unification, against every alternative its input patterns
can select. Each match is a *case* with mask tests on the A and B codes. Every
input field the match reaches is classified:

* *key*: read by the body or rate, repeated, or not copyable. Its code is
  part of the table index.
* *copy*: appears once in the input, not in the body, and lands in C or D on a
  field of identical type. It costs a shift, a mask and an or, however large its domain.
* *drop*: never used again.

A joint field (correlated holes that `cell/1` admits only in some
combinations, coded as an index into its list of tuples) is copied the
same way when its holes appear only in the outputs, all together as the
same list on a field of the same tuples; any other use makes it a key
(an output that splits its holes demotes it, and the case is
re-tabulated). A key on a joint field that a rule reads only in part (a
pick-axe in the dominant hand of a (buff, dominant, off-hand) triple) is
compressed by the classes below, the outcome stored relative to the
input's code where the output keeps the triple, so the rule's table has a
row per class rather than per tuple (`models/test/hands.pl`: 2,556 tuples,
2 classes for digging). Two bundled models copy joint fields this way
where they had keyed on them: Pipeline's snake segments (an in-port and an
out-port that differ) and `models/test/replicate.pl`. Their tables shrink
(2,058,736 to 1,952,416 bytes, 107,964 to 87,740) and their outcomes are
the same (`tests/test_derived.mjs` against the previous build: 3,125,000
and 4,205,000 sampled pairs and directions).

The case table is then filled by running the body in the tabled model for every
combination of key-field values: the product of key-field ranges, never
`|cells|²`. A copy candidate that turns out to land somewhere its bits cannot be
moved (a different type, or an alternative chosen by the outcome) is demoted to a
key and the case is re-tabulated.

**Unfolding** (`lib/rd_unfold.pl`). A clause that calls a helper on a whole
sub-term (say `diffuse(S1, S2, S1n, S2n)` on a three-channel signal) forces all
of that sub-term into the key. Unfolding the helper's clauses into the reaction
exposes their head unifications, and the untouched channels become copies. In
`cavern_large` this turns a 262,144-entry diffusion table per case into three
64-entry tables. Unfolding into several branches is exact only if no two
branches can produce the same answer for the same `(A,B)` (set semantics
within a clause: a distinct answer `(C, D, Rate, gains)` counts once, and
distinct answers add). The unfolder proves this for every pair of branches by
compiling their conjunction as a clause and requiring it to have no outcomes,
and refuses the unfolding otherwise (`models/test/overlapping_helper.pl` is a
case it must refuse). The choice is cost-driven: estimated table entries plus a
fixed overhead per case. A negated helper given by facts, `\+ blocked(Y)` with Y a whole
state of the clause's head, is unfolded over the cell type: one branch per
top-level alternative that some state matching no fact can take, the test
dropped where no fact matches the alternative and kept where a fact covers
it in part. The neighbor is then keyed on the alternatives the test
separates rather than on every state (`models/test/negation_unfold.pl`:
8,424 table bytes instead of 19,664). Listing the allowed kinds in a
positive helper does the same.

**Legality without enumeration** (`lib/rd_type.pl`, `lib/rd_bond.pl`).
A partner fix-up, a release and a computed copy can write a port value
that `cell/1` forbids in combination with the rest of the state, so the
kernels test the new state when the outcome fires. The test is exact and
reads the type rather than the states. An alternative's states are the
product of its clause's components, each enumerated exactly, so a code is
legal if and only if its tag names an alternative, the bits above that
alternative's payload are 0, and each field holds one of its type's codes;
except where a port is a field of its own although `cell/1` correlates it
with other fields, and there the component's fields together must hold
one of its tuples. Each such field or component is a *piece*: a bit range
with the set of codes it may hold. Pieces that allow every code are left
out, and adjacent pieces are joined while the range has at most 12 bits
(their sets multiply). The kernel keeps a record per tag value (the mask
of bits that must be 0, then a shift, a mask and a byte-map base per
piece) and the pieces' byte maps, so a test is a few loads: Pipeline's
alternatives have at most two pieces, the widest 11 bits. The bitmap of
every legal code that this replaced listed every state, and grows with the
state count (adding 7 bits of hit points, class and level to Pipeline's
runners would have made it over a million states); the records grow with
the number of alternatives and the pieces with the widest field. A field
or correlated component wider than 16 bits is rejected. The compile-time
report of which clauses can happen uses the same test.

**Uniformization bound.** M must bound the total outgoing hazard of every
`(A,B)`. Cases whose tests pass together are pairwise compatible, so
`max over cases c, over top-level alternative pairs, of the sum of row maxima of cases compatible with c`
is a valid bound. It is exact for `rps`; for `cavern_tiny` it is 1.55 against
an exact 1.45 (it counts identity outcomes).

**Dispatch and merging** (`lib/rd_units.pl`). `attempt(a, b, u)` starts with
one `br_table` on the top-level tags of A and B, selecting the group of cases
compatible with that pair; tag tests the dispatch has established are dropped
from the cases. Dispatch is on both tags while the table of labels has at
most 4,096 entries (tags of up to 6 bits, 64 top-level alternatives), then on
A's tag alone up to 1,024 alternatives (`--dispatch=a` forces A's tag alone,
for tests). On A's tag alone a group holds every unit whose A matches, for
every B, and merging and laying out such groups grows faster than their
units: with the limit at 256 labels (4-bit tags), a 17th top-level
alternative in Pipeline took the compile from 171 s and 964 MB to 317 s and
1.43 GB and the worst case from 21,371 to 44,282 instructions an attempt,
and a three-slot bag as the 17th ran the native compiler out of its 1 GB
stack; with dispatch on both tags the bag compiles in 195 s and 966 MB. Within a group, cases are then merged greedily into *units*,
the inverse of unfolding: a merged unit's key is the union of the bit ranges
both cases read (their keys and remaining mask tests), so one lookup replaces
two sets of tests, keys and row skips. Each stored outcome carries the index
of its copy program, so cases that copy different fields can share a table.
Merging stops at 256 entries per unit after class compression
(`--max-merge=N`, `--no-merge`; `--no-classes` disables compression;
`--no-derived` turns off derived keys, below).
Merged rows are computed from the units' own tables, so merging is exact by
construction (and checked by the differential tests). Because each unit row
is now one (A,B) class, `M_group = sum of unit row maxima` is a second valid
bound; the smaller of the two is used. It is exact for `rps` and `cavern_tiny`.

**Equivalence classes and relative outcomes** (`lib/rd_units.pl`). A unit's
table is indexed by its key fields, but many field values behave identically.
For each key field, values v and v' are equivalent if the rows agree for every
assignment of the other fields; the table is then indexed by class tuples,
and a byte map from raw value to class sits in front of it (one load per
field). Classes alone do little when an outcome writes a value computed from
the field (D's energy := A's energy - 1 makes every energy distinct), so
outcomes are first stored relative to the input where that helps: the output
field becomes a copy of the input field plus a stored offset, and copies are
combined by integer addition so the offset and the copied value recombine
exactly. A link is kept when it reduces the number of distinct stored values
at that output position. In `cavern_large`, energy collapses from 32 values to
3 or 4 classes and tribe from 8 to 3 (the marking rule sees tribe mod 3).
Signal channels stay at 8: diffusion's guard `S1 > S2` compares two fields,
which per-field classes cannot factor.

**Derived keys** (`lib/rd_derived.pl`). A rule that adds up bonuses read
from many fields of both cells (an attacker's class, level, weapon and
buff against a defender's class, level, shield and buff) has a table that
is the product of all their ranges, although its outcome depends on the
fields only through the sum. A derived key is one key component

    K = c + T_1[f_1] + ... + T_n[f_n]

with T_i a small integer table per field, so all the states with the same
sum share a row; the mixed-radix key is the special case T_i[v] = stride_i * v.
The compiler finds K in the rule as it is written, with no declaration:

* The body is read as a conjunction, the model's single-clause helpers
  inlined (tabled, non-recursive, six levels deep at most; a helper whose
  head would bind a field stays a call).
* A *linear definition* is a goal `X is E`, `E` built from variables and
  integer literals with `+`, `-` and unary minus, `X` defined once. Its
  *leaves* are the variables `E` reaches through other linear definitions.
* A leaf is a whole field of an input state holding integers, or a
  variable bound by a *group*: goals connected through variables other
  than fields and defined variables, which read at most one field, use
  only pure goals (arithmetic, comparisons, `=`, `==`, `member/2` and the
  like, the model's tabled predicates, and control constructs of these)
  and share nothing with the outputs, the rate or the other goals.
* A defined variable may be used elsewhere only inside arithmetic (the
  right side of `is/2`, a side of a comparison, the rate), after its
  definition. A definition that breaks this (a sum that is also an
  output, say) is dropped and stays in the body, and the analysis is
  repeated.
* Every maximal subterm of an arithmetic expression built from defined
  variables, integer fields and integers with `+`, `-` and unary minus is
  replaced by `c + K` or `c - K`; a comparison `L op R` whose two sides are
  such terms is read as `L - R op 0`. Subterms whose leaf coefficients
  agree up to sign share one K, so the attacker's sum and the defender's
  become one key in `exp(-(A - D))` or in `A > D`.
* A group that reads one field and binds no leaf (`slot(Sh)`, a type test)
  is dropped if it succeeds for every value of the field, and otherwise
  stays in the body (the field is then a key as before).
* A joint field counts as one field: a group may read any of its holes,
  and is evaluated for each of its tuples (a lookup on the triple
  `hand_attack(Buff, Dominant, Off, X)` is one term of the sum).

*Why this is exact.* Each group is run at compile time for every value of
its field and must give exactly one distinct tuple of integer values (a
group that fails or gives two for some value leaves the clause on raw
keys). Fields are bound before the body runs, and a group shares nothing
else with the rest of the body, so it sees the same bindings in the
compile-time run as in the original body. The body's answers (a set, per
clause) are therefore those of the residual body with each defined
variable replaced by its value, an integer function of the fields; a
replaced subterm and `c + K` evaluate to the same integer, since integer
arithmetic is exact. The residual body reads the fields that only groups
read through K alone, so every outcome and rate is a function of K and the
remaining keys, and tabulating over the values K can take is the same
table, keyed differently.

A field that is still a raw key of the case (the victim's buff, which
the follow-up "an unbuffed victim goes berserk" reads) contributes to K
from its raw value while the table is filled; the kernel adds up the
others. Each such field has an `i32` table of 2^w entries; an illegal code
reads the field's smallest value and the first table is offset by the
smallest sum, so the sum lies in 0 .. B-1 for every code, B the width of
the interval of sums: the clamp to [Lo, Hi] holds by construction and
costs no comparison. A byte map then takes the sum to its class
(equivalence classes, above), which merges saturated sums when the model
clamps (`max(-3, min(3, A - D))`), and the class enters the key at its
stride. The rows are filled only for reachable sums. The bounds need
nothing new: M, the per-state clock bounds and the direction bounds
maximize over a unit's rows, and the clock and direction bounds, which
look up only the A side's raw fields, maximize over a derived component as
over any B-side one. A unit with a derived key is not merged with others
(merging reads bit ranges). The cache keys hold the option, and the raw
memo is keyed by the rewritten body, whose tuples hold K's value.

A derived key is used only where it makes the case's table smaller; any
other clause compiles exactly as before, and every bundled model is
byte-identical to its build without derived keys. `--no-derived` turns the
recognition off. A clause that carries or releases bonds keeps raw keys.
In a model with bonds a row is filled for every reachable sum whatever the
raw keys, and `cell/1` may make a sum unreachable with some raw values; if
such a row gives an output `cell/1` forbids, the clause falls back to raw
keys (which reports the error only if a legal input gives that output).

*Writing a rule so that its key is recognized.* Compute each side's bonus
as a sum of lookups that each read one field, and use the sums only in
arithmetic:

```prolog
attack(C, L, G, B, A) :- class_bonus(C, CA, _), level_bonus(L, LA), gear_attack(G, GA),
    buff_bonus(B, BA, _), A is CA + LA + GA + BA.
defense(C, L, G, B, D) :- class_bonus(C, _, CD), level_bonus(L, LD), gear_defense(G, GD),
    buff_bonus(B, _, BD), D is CD + LD + GD + BD.
hit_chance(A, D, P) :- X is max(-3, min(3, A - D)), P is 1 / (1 + exp(-X)).
f(C, L, G, B, H, Dir) + f(C2, L2, G2, B2, H2, F2) => ... @ R :-
    dir(Dir), attack(C, L, G, B, A), defense(C2, L2, G2, B2, D0),
    facing_penalty(Dir, F2, Pen), D is D0 - Pen, hit_chance(A, D, P), ...
```

Each lookup must give one integer for every value of its field (write a
default clause rather than let it fail); a lookup that reads two fields
(`shield_count(Slot1, Slot2, N)`) is not a group, so write one lookup per
field and add them. Put the combination in one place, `A - D` or `A > D`:
in `0.5 + A - D` the float splits it, and `A` and `D` become two keys.
`(Sh == shield -> S = 1 ; S = 0)` is a lookup on `Sh`; a relation between a
field and the direction, such as `facing_penalty(Dir, F, P)` in a rule with
`dir(Dir)`, is a lookup on `F` (the direction is a constant in each
direction's clause). A sum that is also written to a state (`H2 is H - N`
in an output) keeps its fields as keys; that is the right place for the
quantities a rule stores, and derived keys for the ones it only weighs.
A lookup may read several holes of one joint field (a buff and two hands
held as one field of legal triples): it is a lookup on that field.
`--summary` names a derived key `sum(F1,...)` after its fields.

*Measurements* (one core, `--no-cache`; browser: the browser build of the
compiler under Node, peak resident memory of the process).
`models/test/derived_key.pl`: 951,760 table bytes and 22.5 s (288 MB)
without derived keys, 43,024 bytes and 2.0 s with them; its combat case
goes from 10,368 entries (attacker's class, level, gear and buff, the
victim's class, level, gear, buff, hit points and facing) to 288 (the
victim's buff, hit points and facing, and the sum). Pipeline as it is:
the snake's bite and the runner's cut are keyed on sums (the bite from
21,504 entries a direction to 1,344), the module behaves the same
(`tests/test_derived.mjs --per-alt=50`: 2,205,000 pairs and directions),
2,058,736 table bytes against 2,060,608, 127 s against 143 s natively
(499 MB against 871 MB), 138 s against 149 s in the browser (0.88 GB
against 0.87 GB). Three of Pipeline's queued requests, tried on copies of
the model (not committed), each on the last:

| Copy | Raw keys | Derived keys: native | Browser |
|---|---|---|---|
| a shield (now carried, 16 objects) counts in either slot | over the inference budget (bite keyed on 388,416 tuples) | 135 s, 742 MB; bite 4,032 entries | 146 s, 0.81 GB |
| the bite also reads the victim's facing (-1, -2), turns it to face the snake (0.8) and makes it berserk if unbuffed (0.8) | table over budget (1,553,664) | 159 s, 913 MB; bite 16,128 entries | 173 s, 1.36 GB |
| a runner attacks the runner it faces (attack against defense, facing, the same follow-ups) | table over budget (10,061,824) | 161 s, 927 MB; attack 2,816 entries | 176 s, 1.51 GB |
| the same attack driven by the `use` key (`pressed/3`) | game layer out of an 8 GB stack after 886 s | 146 s, 938 MB; game layer 9.4 s | 162 s, 1.31 GB |

The last row's attack had failed in the game layer, which worked out the
character's keys by running the clause on each of the runner's 768 key
classes with the victim unbound, so that the body enumerated every
victim it could make; it now follows the clause's own classes and sums
(see [viewer.md](viewer.md#how-a-characters-keys-are-found)), and the runner's `use` key is found in
the attack in each direction in about 1.2 s. The bite of the second row
agrees with the reference on 16,000 sampled (head, runner, direction)
triples. Two shields count twice (each slot is a lookup).

`models/test/hands.pl` (`tests/test_hands.mjs`) has the runner Pipeline's
queue describes next ("Hands, classes, pushable crafting"): a buff and two
hands as one joint field of 2,556 legal triples (12 bits, its true
radix), a class, a level, an impulse and hit points. The attack between
runners, driven by the `use` key, sums lookups on both runners' triple,
class and level and is keyed on the sum and the victim's hit points (60
entries a direction; on raw keys it would be 5,017,448,448), drinking the
potion in front keys on the triple (2,556 values, 23 to 54 classes), and
digging with a pick-axe reads the dominant hand (2 classes). It compiles
in 37 s (713 MB; analysis 22 s, game layer 10 s) natively and in 38 s (0.55 GB) in the browser.

**The storage/work curve.** Tabulating every ordered state pair is one end
(O(S²) rows); straight-line tests with no tables is the other. Between them,
the merge cap trades table memory for instructions. `make spectrum` builds
`cavern_large` at several caps, with and without classes:

| Build | Units | Table bytes | Worst case | Mean (measured) | p99 | M attempts/s |
|---|---:|---:|---:|---:|---:|---:|
| no merging, classes | 24 | 21,088 | 616 | 308 | 472 | 38.2 |
| cap 64, classes | 16 | 26,400 | 551 | 314 | 420 | 40.7 |
| cap 256, classes (default) | 15 | 47,968 | 534 | 312 | 419 | 40.8 |
| cap 1,024, classes | 12 | 157,752 | 530 | 304 | 426 | 36.3 |
| cap 4,096, classes | 9 | 794,528 | 513 | 294 | 439 | 40.3 |
| cap 4,096, no classes | 10 | 781,744 | 502 | 289 | 418 | 41.0 |

For this model the curve is flat: a 37-fold range of table memory moves the
worst case by 18% and the measured mean by 6%, and throughput not measurably
(run-to-run noise is about 10%). The mean is dominated by the fixed 183
instructions of bond choice, RNG and update, so that is where further gains
are. Classes matter most for rules that inspect fields coarsely, which this
model has few of; the default cap is 256 entries per unit.

**Code generation** (`lib/rd_codegen.pl`, `lib/rd_wasm.pl`). Each unit is a
straight-line block: remaining mask tests, key extraction, a row-total skip
(`u >= total` means nothing in the row fires: subtract and move on), then a
scan of at most one row and, if a unit has several copy programs, a
`br_table` to the right one. `run(n)` uses two splitmix64 draws per attempt:
x and y from the two halves of the first by multiply-shift, the direction from
the low half of the second and `u = M (r >> 11) 2^-53` from its high bits (the
overlap moves outcome probabilities by under 2^-32 relative). Neighbor
coordinates wrap by compare-and-subtract, with no integer division. Von
Neumann, hexagonal (axial) and Moore neighborhoods are runtime options.
Physical time is `attempts / (bonds × M)`. Keys are bounds-checked, so even
illegal state codes cannot read outside the tables.

**The pair program** (`lib/rd_ir.pl`). The attempt function, its
enumerating twin and the direct kernel's pair total are built as one
program for a small register machine and then lowered to WebAssembly. The
machine has no calls and no loop but the walk of a row, which the table
bounds. Registers r0 and r1 hold word 0 of a and b, r2 the uniform u, r3
the key, r4 and r5 the current entry and the row's end. Statements:

| statement | meaning |
|---|---|
| `switch(e, labels, default, arms)` | run the arm the integer e selects (the tag dispatch, the choice of a copy program) |
| `unit(pu, mode, body)` | a scope; `exit` leaves it |
| `guard(src, m, v)` | leave the unit unless `src & m == v` |
| `key(e, check)` | r3 := e; leave the unit if r3 is past the table (when the components can form such a key) |
| `row(rb)` | r4, r5 := the bounds of row r3 |
| `walk(stride, maxrow, s)` | s for each entry of the row, at most maxrow times |
| `draw(rate, fire)` | u := u - rate; fire if u < 0 |
| `if`, `set`, `store`, `ret`, `value` | the usual |
| `effect(kind, prog)` | a service of the kernel on firing: meters, cursors, bond partners, clock resets |
| `scope(s)`, `exit_unless(c)` | a path of a unit of code: leave the scope unless c |

Expressions are typed integer and f64 trees: constants, registers, fields
of a or b, ALU operations (WebAssembly's add, sub, mul, and, or, shifts,
comparisons, conversions, select), table loads (`cmap`, a class map;
`dtab`, a derived key's per-field table; `totals`, row totals; `ltab`, a
leaf table of a unit of code, a power of two entries with its index
masked), the
current entry's fields (`ent`), the kernel's time functions (`trig(sin,
m)`, globals), intrinsics (`call(0)` the uniform generator, `call(23)` a
time-dependent rate now) and `pmap`, a carried port's 4-bit code that can
veto the outcome. `ranged(R, field)` records that a legal state's field
holds a code below R, for the analyses. A unit is its guards, its key, the
row skip, the row and a walk of draws.

The lowering is exact. Every model the browser check builds
(`node tests/test_web_compiler.mjs --all`) and the Makefile's variants
(worlds, epochs, basis, wide, aligned, profiling builds), 216 builds of
which 157 compile and 59 are rejected alike, give `model.wasm` and
`model.json` byte-identical to those of the code generator before the IR.

*Bounds.* M is computed by interval analysis over the program on every
compile. A cell is abstracted by the bits of its word 0 that are known,
an integer expression by its set of values or "any": a field by the codes
its unknown bits allow (below its radix), a table load by the image of its
index set, sums and products elementwise; a guard whose known bits
disagree excludes its unit. A unit's hazard is the largest row total over
its key's set (a table load's interval is the table's exact maximum), a
group's the sum over its units, a switch's the largest over the arms it
can reach. Rates of one row share the time t: in the peak domain a row's
total is the largest value their sum takes over t (the harmonic peak, the
largest knot); in the plain domain each rate is its own interval. M is
the analyser's bound or the peak hazard with nothing known, whichever is
smaller, and equals the planner's group bound to the last bit (checked on
every compile). Each top-level alternative's bound is the plain hazard
with a's tag known. The per-state clock bounds and direction bounds keep
their fast tabulation; `--ir-check` runs the analysis key by key against
it (in `make test` on ten models). Over the 97 bundled builds with clocks
every bound agrees, except keys where a derived key component reads a's
known fields: the tabulation maximizes over a derived component as over a
field of b, and the analysis there is tighter (`test/derived_edges`: 12 of
19 keys, 2.982 against 2.993 for one).

*Certificate.* The worst case and the typical attempt (the layout's cost
model) are a pass over the program's units: for each, its prefix, the
walk's step before and after the draw, the costliest path through its
fire and its longest row, each the instruction count of its lowering.

*Analyses that still read tables.* Mean field and the pair approximation
read the cases' rows; on the IR they would evaluate the program on each
pair of their classes' states (the enumerate entry does this). The game
layer's key analysis asks which rows depend on key indicators; on the IR
it is a dependence analysis of which rate expressions reach the indicator
intrinsic. Output legality is checked on tabulated outcomes; on the IR it
is the range of each output field's expression, by construction for
copies and stored codes. The clock refinement and direction tables read
the units' rows directly. The conformance check (`--check`) already
compares the enumerate entry with the reference.

*Dispatch as rewrites.* The walk over a pair's applicable units is an
inverse-CDF scan, the same in any back end. The law depends only on which
interval of [0, M) u falls in, so ordering units by expected rate, leaving
a group when u exceeds the largest total its units can offer (a guard on a
table of group totals), and a binary search on cumulative totals in place
of a walk are rewrites of a switch arm that keep the law. None is
implemented yet.

**The code lowering** (`lib/rd_lower.pl`; `--lower=table|code|auto`,
`--lower-lines=L1,L2`, `--lower-above=N`). A clause body becomes code of the
pair program instead of a table. The table lowering runs the body for every
tuple of its key fields; the code lowering runs it once, with the key fields
symbolic. A field of integers is a symbolic integer (an i32 expression, the
field decoded, and the set of values it can take); any other field of at
most 65,536 codes is a symbolic enumerated value (its code and the values
of its codes); a larger field is a symbolic union (the input and the bits
it occupies, its codes never listed); a joint field of at most 256 tuples
is split into the arms of a switch on its codes, and a larger one is an
enumerated value of its tuples, each hole a table over its code. The body
is interpreted goal by goal:

- `X is E` gives an integer expression with its value set, or an f64
  expression with its interval; a subexpression with `exp`, `log` and the
  like is tabulated over its operands' values (the stored doubles are
  Prolog's);
- a comparison the value sets do not decide branches into two paths, the
  condition and its negation;
- unifying with a constant adds the equality; with a pattern, a guard on
  the matching codes, and the pattern's variables become tables over the
  code. A symbolic union is compared whole, its 64-bit code against a
  constant's or another union's; matched against a pattern, it tests its
  tag, a path for each alternative the pattern's functor can name, and
  each field of the alternative becomes a symbolic value in turn (an
  integer, an enumerated value or a union again). So a clause keyed on a
  whole neighbor (the snake head's stall clause with a six-slot bag reads
  a neighbor of 2,684,354,544 codes) lowers to a test of the tag and of the
  few fields its patterns name. `==`, `\==` and `\=` between terms of
  different functors are decided without splitting either;
- a model predicate called with symbolic arguments is a leaf function when
  it has at most one answer (as a set) for each combination of their
  values: its outputs are table loads, and a table of flags guards the
  combinations with no answer. An if-then-else's condition and a negated
  goal become tables of the goal's first answer. Past a guard on a table of
  one argument, the argument has only the values the guard lets through
  (so an output it reaches is checked against those). Other calls are
  interpreted clause by clause, and as a last resort their arguments are
  split, a path per value.

A unit of code is its tests, the key of its split fields, a skip (u at or
past the unit's bound B: u less B, leave), a switch to an arm, and
`return 0`. Each path of an arm is a scope: its steps (registers set,
guards that leave the scope), a flag, its outputs, the set-semantics checks
and a draw of its rate. The unit offers the mass B, so u below B that no
draw takes ends the attempt with nothing, and each outcome still fires with
probability rate / M.

*Set semantics.* Two paths give the same answer only if both can hold.
They are proved distinct when a guard of one contradicts a guard of the
other on the same expression, when their outputs differ in a bit neither
computes, or when their constant rates differ; otherwise the later path
checks at run time that no earlier path whose flag is set gave the same
outputs and rate.

*Bounds.* A path's rate interval comes from its operands' sets and
intervals (a table load's range is the table's). Where the input fields an
arm's paths read have at most 4,096 combinations of codes, the arm is run
on each at compile time (its steps, the set-semantics checks and each
rate, a rate with indicators at its upper end) and its bound is the
largest total of the paths that fire: the largest row total of the
table lowering, the illegal combinations only adding candidates.
Otherwise an arm's bound is the largest sum of its paths' upper ends over
the assignments of the input expressions the paths test against
constants, so exclusive paths are not summed. M, the alternatives' bounds and the clock and direction bounds see
a unit of code as offering B whatever its key; a per-state bound is capped
by its alternative's.

*Legality and exactness.* Each output field's value set must lie in its
type (its code is computed from the value or the source code, through a
table where the codes differ), else the clause is tabulated. A copy into
a field of another type (a runner's hit points 1 to 2 when down, 1 to 3
when up) is re-encoded through a table of its values; a joint output
field whose holes are symbolic is a table over their combinations, each
of which must be one of the field's tuples. Integer and IEEE arithmetic
run in the order of Prolog's `is`, and transcendentals are tables of
Prolog's doubles, so rates are the table lowering's to the bit.

*Rates with key and idle indicators.* A rate that reads `key/2` or
`idle/1` is an f64 expression over the indicators (`ind/1` in the pair
program: the site's indicator mask, read as the kernel's rate expressions
read it) and the path's symbolic values, the same tree of operations as
the term, so the doubles are those the table lowering's thinned
expression gives at that moment. The path draws that rate directly, no
thinning needed. With latest-held keys the unit's bound is taken for
each key value (the arms run with the indicators set as at that value, or
the interval of each rate there, each symbolic value carrying its own),
a leaf table the skip reads at the site's value, so the unit offers the
mass of the key held; with independent keys its upper end (each indicator
1) counts. An outcome whose rate reads a key releases the cell's latched
taps, as in a table. The expressions, with each value a path computes at
its bound, join the model's rate expressions, so the kernel treats the
model as time-varying (thinned, never the direct kernel) and the keys get
their bits in the mask.

*Choice.* A model can ask for these options itself, `compile_option(lower(auto)).`
(any of `lower/1`, `lower_lines/1`, `lower_above/1`), which the command
line overrides; the viewer's compiler then compiles it the same way.
`--lower=auto` tries the code lowering on a clause whose table
on raw keys would have more than 4,096 entries (`--lower-above=N`),
within 64 inferences per raw entry (between 1 and 64 million, a tenth or
so of what tabulating takes; forced, 64 million), and
keeps it where its paths are few for its table: at most one path for
every 256 raw entries, or any number past 65,536 raw entries.
A clause whose table passes the budget only once the fields it cannot
copy become keys, or whose tabulation passes the compile's inference
budget, is lowered after all. Before tabulating, the raw size is all that
is known; classes and merging often make the stored table far smaller,
and a unit of code is not merged, so a clause with many paths (Pipeline's
clauses that read a runner's kit through several lookups have a path for
every 16 to 20 raw entries) keeps its table. Clauses with bonds,
time-dependent rates and states over 64 bits are tabulated. With units of code
`--check` is skipped; `--vectors` and `tests/test_wasm.mjs` compare the
module with the reference, and `tests/test_lower.mjs` compares two modules
pair by pair (enumerate, pair totals, and attempt swept over u).

*Results.* With every clause forced to code where it can be lowered, 22
bundled models (rps, cavern_tiny, cavern_large, excitable, decay,
runtumble, counter, foodweb/web, bench/fire, the games dungeon, gems,
keys, snake and sokoban, and test models for headings, walkers, hands,
clocked keys, derived edges, tickers, chains and cursor effects) give the
tables' outcomes for every pair (or 40 states drawn per alternative), with
M equal on 18 and looser on rps (2.72 against 1.37), cavern_tiny (1.55
against 1.45), cavern_large (2.35 against 2.25) and snake (2,400 against
1,600): a unit of code offers one bound for all its keys, where a table
offers each row's. `models/test/derived_key.pl` with all its fights in
code: 13,424 table bytes against 43,024 with derived keys and 951,760
without, M 3.81 against 4.07 for both (the four directions' units of
code exclude each other, and the exact largest pair total is 1.91), 2.0 s
against 1.7 s to compile (1.7 s and
0.18 GB in the browser's compiler), worst case 2,543 instructions an
attempt against 1,403, and a mean of 199 to 300 against 198 to 254 on
`tests/perf.mjs`'s trajectories. A copy of Pipeline whose runner fights
turn the victim to face its attacker (the three fight clauses, constant
rates, keyed on both runners' kits, levels, factions and the victim's
pose and hit points; 25,165,824 raw entries each) compiles with tables in
232 s, 2.18 GB and 8,817,640 table bytes, and with the three clauses in
code (54 paths, 1,237 leaf entries each) in 176 s, 1.46 GB and 3,077,608
bytes; in the browser's compiler 258 s and 1.61 GB against 185 s and
1.57 GB. The outcomes agree on 845,000 sampled pairs and directions and on
80,000 random pairs of runners. Its worst case rises from 21,209 to 34,050
instructions an attempt; the mean on random boards is unchanged (1,680 to
1,960 instructions) and the largest attempt seen rises from 2,215 to
6,157.

*What the code lowering does not do yet.* Time-dependent rates, bonds and
states over 64 bits stay in tables. A unit of code offers one bound for all
its keys, is not merged, and is copied for each direction under r/6. With
exact arm bounds, M with every clause in code equals the tables' on snake
(1,600, where the assignment rule gave 2,400) and is lower on gems, dungeon
and pusher, and stays looser on rps (2.72 against 1.37), cavern_tiny and
cavern_large, whose tables merge units that code keeps apart. Its code is
large: with a few hundred Pipeline clauses lowered the module writer runs
out of its 1 GB stack.

**Wide cells and the cell layout** (`lib/rd_type.pl`, "Layout";
`lib/rd_codegen.pl`, "Wide cells"). A state of W bits takes ceil(W/64)
words of 64 bits. Where its fields go is the layout, chosen per model:

* *packed*, the default. A type of at most 64 bits keeps the layout type
  inference makes, the fields one after another after the tag, so every
  such model compiles byte for byte as before. A wider type puts each
  field in the first word with room for it, in field order, so that no
  field straddles a word boundary; a nested union wider than a word starts
  a word of its own and is laid out the same way inside. This takes the
  fewest words a no-straddle layout can.
* *aligned*. Each field sits in a slot of 8, 16, 32 or 64 bits (its width
  rounded up) at a multiple of the slot's size, so that a key on a field in
  a word past the first is one narrow load (`i32.load8_u` of its byte, say)
  instead of a 64-bit load, a shift and a mask. It takes more words.

Word 0 is special. The kernels hand word 0 of A and B to `attempt` in
locals, and every per-cell table reads word 0 alone: the bond ports and
their legality test, the classes of declared clocks, of `dir/3` and of site
reactions, and the default clocks' per-state bounds. So word 0 holds an
alternative's ports and the fields `cell/1` correlates with them first,
packed under either layout; then the fields those tables read, which
`rdc.pl` finds by compiling the tables against a first layout and laying
the type out again with them in word 0 (`word0_fields/3`; a field that
cannot fit there is an error). The default clocks' classes simply read
word 0's fields and take the largest bound over the rest, which is valid
for any bound. In a model with `r/6` word 0 keeps bits 61 to 63 for the
direction, and in a model with bonds bit 63 (a port encoding that cannot be
written sets it, and the legality test rejects it).

The grid holds a wide state in planes: word 0 of every cell where the grid
always was, then word 1 of every cell, and so on, each plane `cells * 8`
bytes after the last. `attempt` reads the other words of A and B from
memory, at an address in a global for each (word w + 1 a stride after word
w), which each kernel sets before it calls `attempt` and which a call from
JavaScript points at two cells of scratch (`set_cells`). Mask tests split
into one test per word; a key component reads one word (a component that
merging made span two words, by joining fields across a boundary, is put
together from both); copies go word by word, a copy of a whole state or of
a field wider than a word cut at the boundaries. An outcome stores C's and
D's other words after the rest of its table entry, and `attempt` writes
them to scratch beside the two words at 0 and 8; a kernel that fires the
outcome stores them to the grid. Relative outcomes add a copy to its word
alone, modulo 2^64, so a stored offset keeps each word's own value: where
subtracting the copied value borrows from the word above, the borrow is
given back there (`rd_units`, `rel_sub/4`). The event kernels compare every
word when they decide whether a cell changed (a declared clock restarts on
any change, and the direct kernel's pair totals read every word); the sum
kernel compares word 0 only, since a cell's bound reads only word 0. The
legality test of a model with bonds reads word 0, which holds the ports and
every field correlated with them; the fields elsewhere hold codes of their
type, which tabulation and copies keep, as they keep bits above a payload
at 0, so an outcome whose ports change is legal exactly when word 0 is.
Site reactions on a state of more than 32 bits store each outcome's program
bits apart from its code, which then takes whole words (a long entry: the
rate, the program bits, the expression index if any, the words), and their
copy programs run word by word (`site_copyl`); the 32-bit limit on site
reactions is gone with it. A site outcome is thinned against its time
function only when some site rate depends on time: the attempt once
decided this by the entry's size, so on a long entry with no expression
index it read the new state's first word as one and dropped every site
outcome whose new state had nonzero low bits (Pipeline's site reactions
stopped when its last time-dependent one went;
`models/test/site_long.pl`, `tests/test_site_long.mjs`). Neighborhood rules and site reactions on a
spike basis are rejected for wide states. On the JavaScript side
`sim.grid()` of a wide state is a view whose elements are the cells'
BigInt codes, put together from the planes on read and split on write;
`outcomes`, `attempt` and `pairTotal` pass the extra words through the
scratch cells; `gridBytes` and `setGridBytes` save and restore every plane
(the sandbox's saved worlds use them). Decoding, `typeCodes`, the game
layer and the script interpreter read codes as BigInts and need nothing
else.

`models/test/wide_state.pl` is the test model: walkers of 11 fields (84
bits, two words under the packed layout, three under the aligned one)
that step, eat, heal, pay, dig, fight by rank and are promoted, rules that
read and write fields in both words, a chain of bonded segments, and two
site reactions, one of which copies a walker's fields in both words.
`models/test/wide_clocked.pl` adds declared clocks whose classes read the
rank, which then moves to word 0. `models/test/wide_game_words.pl` is the
game of `wide_game.pl` with a player of 66 bits. `tests/test_wasm.mjs`
checks each sampled pair's outcomes against the reference, and
`tests/test_wide.mjs` runs boards under every kernel (uniformized,
clocked and direct, which run site reactions, and the declared clocks'
event kernel), checking that every cell stays a state, that the fields
that only move (id, badge, experience; across both words) stay with their
walker, that ranks only rise and that every bond's two ports point at each
other, and that the kernels' mean counts after one time unit agree within
sampling error (40 runs each). `tests/test_game.mjs` plays the two-word
game to its end. Compiling `wide_state.pl` takes 28 s with the layout
forced and 75 s when the compiler chooses it (below: it builds the module
under both layouts, then again under the one it keeps, mostly from the
compile cache).

*Choosing the layout.* Wide cells and the layout choice are off by
default: a model wider than 64 bits is rejected unless compiled with
`--wide`, and the layout is packed unless `--layout=aligned` forces the
other or `--layout=auto` lets the cost model below choose. Both stay
opt-in until a model needs them: no bundled game is wider than 64 bits,
and aligned has not beaten packed on any model measured. Packed is plain
bit fields (each field takes the bits of its value count rounded up to a
power of two); mixed-radix packing of the cell code is not implemented,
though the tables index fields by their true radix. Under `--layout=auto`
a type of at most 64 bits keeps the packed layout without trying
another: in one word the aligned layout has the same instructions
or more (its byte loads help only past word 0, which is in a local). A
wider type is built under each layout and the cheaper by the cost model is
kept, the packed one unless another is cheaper by 3%:

    cost = I + 16 (K - 1)

with I the instructions of a typical attempt counted on the emitted code
(the per-attempt overhead of the main certificate's kernel, the dispatch,
and averaged over the dispatch groups every unit's prefix plus one unit's
first entry and fire, averaged over the group's units: the certificate's
counts, on the common path rather than the worst one; it counts the extra
words' loads, stores and change checks), and K the words. The second term
is the memory a word adds: another plane, so another cache line for each
of the two cells an attempt reads. It was calibrated by running forced
layouts under `tests/perf.mjs` (128x128, uniformized kernel, 60 sweeps a
window, three initial conditions, four repeats; one core):

| Model | Layout | Bits | Words | Measured instructions/attempt | M attempts/s |
|---|---|---:|---:|---:|---:|
| `test/wide_state` | packed | 84 | 2 | 366.6 | 38.5 |
| | aligned | 132 | 3 | 372.7 | 35.3 |
| `test/hands` | packed | 25 | 1 | 331.8 | 37.5 |
| | aligned | 66 | 2 | 332.2 | 36.1 |
| `games/pipeline` (clocked kernel) | packed | 22 | 1 | 1,725.9 | 7.3 |
| | aligned | 50 | 1 | 1,815.0 | 7.2 |
| `circuits/circuits` | packed | 21 | 1 | 351.8 | 46.6 |
| | aligned | 42 | 1 | 351.8 | 46.6 |
| `cavern_large` | packed | 19 | 1 | 323.6 | 40.8 |
| | aligned | 51 | 1 | 323.6 | 43.2 |
| `test/wide_game` | packed | 18 | 1 | 203.7 | 70.3 |
| | aligned | 30 | 1 | 203.7 | 68.9 |

Time per attempt follows the instruction count at 0.061 to 0.083 ns per
instruction across these models, and repeated runs of one build differ by
up to 6% (the identical instruction counts of `cavern_large`,
`circuits` and `wide_game` under both layouts bound the noise). A word
more costs what its loads and stores add, which I counts, plus a residual:
on `wide_state` (two words to three) 9.1% more time against 1.7% more
instructions, about 18 typical-attempt instructions per word beyond those
counted, and on `hands` (one to two) 3.9% more time against 0.1%, within
the noise. 16 instructions a word is the round figure between them, about
1.2 ns. Under this model every bundled model keeps its packed layout
(none is wider than 64 bits, and their modules are byte-identical to the
previous compiler's), and the wide test models keep the packed layout
too: `wide_state`'s aligned layout costs 9% more by the model (909.5
against 850.3 instructions and a third word) and 9% more measured;
`wide_clocked`'s ties within 3%. So no model now gets a layout other than
packed, and the aligned layout's byte loads have not paid for its extra
words on any model measured; it stays a candidate for a model whose keys
read many byte-sized fields past word 0.

When the chosen layout takes more than one word the compiler warns with
the width, the words and the reason; where it chooses another layout than
packed the warning gives the estimated speedup:

    warning: the state takes 84 bits in 2 words of 64 (layout packed): the fewest words; the cost model rates the others no cheaper (relative cost: aligned 1.09)

`tests/test_layout.mjs` compiles a model both ways and checks that the
two modules give the same outcomes for every pair of states (each state
carried from one layout to the other field by field) and the same pair
totals: all pairs of `cavern_tiny` and `chain` (bonds), states drawn per
alternative from `cavern_large`, `hands` (two words aligned, with site
reactions) and `wide_state` (two words against three).

**Certificate** (in `model.json`). The worst-case number of wasm instructions
executed by one attempt is computed over the pair program's units (above),
counting each statement's lowering: for the
costliest dispatch group, every unit's prefix plus one full row scan and the
costliest fire, plus the fixed per-attempt overhead of `run` (bond choice,
both RNG calls, the update). There is no runtime
recursion or allocation, and scratch memory is 16 bytes. Budgets on table size
per case, total table size and state width are enforced before any enumeration,
and an over-budget program is rejected with the clause, its key fields and their ranges.

**A staged, cached build** (`lib/rd_cache.pl`). Most of a compile is work
whose result depends only on a small part of the model, so it is looked up
before it is done. The analysis of each source clause (its unfolding and
its cases) is keyed by a hash of the clause without its number and line
(the cached cases name both relatively), the helper clauses its body
reaches through the call graph, and the model's context: the cell type,
the `cell/1` clauses, the world, the time bases and the options. The
compression of each unit and the merging of each dispatch group are keyed
by the units themselves; the per-state clock bounds of each alternative by
its units and clock classes; a clause's effect on a character's keys by
the clause, its helpers, whether derived keys are on and the character's
states; a gamma quantile table
by its shape. Every key also holds a hash of the compiler's own sources,
so a changed compiler never reads an old entry. Layout and code generation
(the link) always run. The cache lives in memory for as long as the Prolog
process does, which in the browser is the compiler's instance, from one
edit to the next; natively it is also a file for each output directory,
`out/.rdc-cache/HASH` (so a build into `viewer/models` leaves nothing
there), read entry by entry at the start and written at the end with the
entries the compile used (so it holds one model's entries and does not grow
from compile to compile), and the viewer's worker saves the same file in
IndexedDB, so that a reload recompiles from it. `--no-cache` turns it off. An r/5 clause is the same
in every direction, so with r/6 it is analyzed once rather than once per
direction. Editing one rule re-analyzes that rule (in each direction, for
an r/6 rule) and re-merges the dispatch groups its cases reach. Editing a
helper re-analyzes the clauses that reach it. A result taken from the cache
counts the inferences its computation counted toward the compile's budget,
so whether a model compiles within budget does not depend on what the cache
holds. Entries are kept serialized (`fast_term_serialized/2`, about a third
of their size as terms), and an entry the compile does not use, one read
from the file included, is dropped at its end.

Editing `cell/1` changes the cell type, and with it every code and every
clause's key. What a body gives for given inputs rarely changes with it,
so each clause's tabulations are also kept as terms, under a key that
leaves out the cell type and `cell/1` (it holds the clause, the helper
clauses it reaches, the world, the time bases, the bond declarations and
the options): for each case, known by the clause with its patterns as
matched (each field a hole) and which holes are keys and which pass
through, the outcomes the body gave for each tuple of key values, and the
inferences each run took. When a clause's entry misses, its cases are made
again under the new cell type, and the body runs only for the tuples it
has not seen, the new values of a field it reads; matching, classifying
and encoding run as in a cold compile, so the result is the same. A reused
tuple's inferences count toward the clause's limit and the compile's.
Compressing a unit and merging a group read the cell type only for the
layout of the outputs they relink (the tag width, each field's offset and
width), and are keyed by that; so are a character's representative
states, by the cell type, `cell/1` and the helpers it reaches, and its
keys by the states alone. On Pipeline, adding a fixture value re-runs the
body for 912 of 285,679 tuples.

## Kernels

Four kernels simulate the Markov model exactly. They differ in how they
choose what happens next, and so in what they waste:

* **Uniformized.** Every oriented bond is offered attempts at the global
  bound M, and an outcome of rate r fires with probability r/M. An attempt
  is one table lookup with no data structure, and the worst case per attempt
  is the smallest (342 instructions for `rps.pl`). It wastes attempts
  wherever a pair's total rate is below M.
* **Clocked (shape 1).** Each cell in state s has an exponential clock at
  `deg * M_s`, its own state's bound, in the 4-ary tree of next times; the
  earliest fires and thins within the cell. With `r/6` the clock runs at
  the sum of the state's direction bounds B_s(d), each at most M_s: the
  cell takes bond d with probability B_s(d) over their sum and fires an
  outcome of rate r with probability r / B_s(d), so the outcome fires at
  rate (sum B) (B_s(d) / sum B) (r / B_s(d)) = r, as it does at
  `deg * M_s`. M_s adds up the clauses of every direction, and a state
  whose rules act in one or a few directions has most of its B_s(d) far
  below it: a runner in Pipeline attempts at 72,000 a second instead of
  566,000, a walker in `models/test/heading.pl` at 2 instead of 8
  (`Simulation.TIGHT_DIRECTIONS = false` restores `deg * M_s` for
  comparison). It wastes attempts only where a cell's rate depends on its
  neighbors. A tree update stops at the first unchanged minimum, usually
  after a level or two.
* **Sum tree.** The same per-cell rates (with `r/6` the same direction
  bounds, from the same table), sampled the other way: one
  exponential wait from the total, then a uniform walk down a tree of sums
  to the cell (the minimum of exponential clocks has the law of the total,
  and the cell that attains it is chosen in proportion to its rate). It
  makes the same attempts as the clocked kernel. An update rewrites the
  whole path, since every ancestor's sum changes; a cell whose new state has
  the same bound is not updated.
* **Direct.** A sum tree of each cell's exact rate, the sum of its bonds'
  pair totals, which are stored (8 bytes per bond). Every draw fires. An
  event recomputes the totals of the bonds of each changed cell, in both
  directions (2k pair totals), and the leaves of those cells and their
  neighbors.

`--kernel=auto|uniformized|clocked` chooses at compile time (`--clocked` is
`--kernel=clocked`). `auto`, the default for constant-rate models without
`clock/2,3`, compiles all four into one module, sharing the attempt
function, and the runtime chooses among them. The best kernel depends on the
configuration, and the configuration changes during a run: in
`models/cavern_tiny.pl` the ratio of uniformized to clocked attempts is 40
at `init/2` and about 1.8 a few time units later. Before each slice of
attempts (16 per cell under the uniformized kernel, 2 per cell under the
others), the runtime estimates each kernel's cost per unit of simulated
time: its attempt rate (cells deg M; the sum over the cells of their
states' attempt rates, `deg * M_s` or the sum of the direction bounds, from
`class_load`; the event rate over the last slice for the direct
kernel) times its cost per attempt relative to a uniformized attempt, the
ratio of the module's certificates. It moves to a kernel 1.5 times cheaper
than the current one. The estimates use no wall-clock timing, so a seed
gives one trajectory. The sum tree costs 1.4 to 1.6 times as much as the
clocked kernel for the same attempts on every model below, so `auto` never
takes it; `sim.setKernel('sum')` does.

A switch is exact. Entering an event-driven kernel builds its tree from the
grid at the current time, which is the law of exponential clocks, and time
carries over. `sim.runUntil(T)` stops the event-driven kernels exactly at T,
in switching modules and in models with `clock/2,3` (the first event past T
stays pending), so the grid is then the state at T under every kernel, and
the trajectory does not depend on how the run is sliced (`tests/test_stop.mjs`). A board on which nothing can happen has time +inf.
Modules on grids larger than 2^20 cells stay uniformized. Time-dependent
rates, the epoch options (`--exact-epochs`, `--epoch-batch`) and `--profile`
keep `auto` on the uniformized kernel, and `clock/2,3` always use the
clocked one. `rdc.pl` prints the four worst cases; the main certificate of
a switching module is the uniformized one.

Simulated time per wall-clock second at 256² (`make kernel-bench`, writing
`bench/kernels.json`; from `init/2` or uniform states, 3 s per kernel after
a warm-up):

| Model | uniformized | clocked | sum tree | direct | auto |
|---|---|---|---|---|---|
| `bench/fire` (rates 10^-4 to 9·10^6) | 3.4·10^-5 | 2.14 | 1.37 | 5.53 | 5.28 (91 switches) |
| `cavern_tiny` | 120 | 44 | 31 | 69 | 118 |
| `cavern_large` | 60 | 24 | 17 | 8.2 | 59 |
| `rps` | 112 | 26 | 18 | 12 | 113 |
| `foodweb/web` | 110 | 50 | 33 | 15 | 110 |
| `settle/settle` | 55 | 53 | 35 | 47 | 52 (clocked) |
| `runtumble` (`dir/3`, before `r/6`) | 142 | 116 | 81 | - | 141 |
| `world/geology_alone` | 48,500 | 9,270 | 5,990 | 6,520 | 47,600 |

On the fire model the clocked kernel is cheaper between fires and the direct
kernel during them (burning cells have bound 9·10^6, and their actual rate
is much lower once their neighbors have burnt), and `auto` follows. Costs
per attempt relative to a uniformized attempt, measured: clocked 4.3 to 7.2,
sum tree 6.3 to 10.8, direct 13 to 40 (pair totals cost more in models with
more rule units).

`tests/test_kernels.mjs` checks the law. Under each kernel, and with the
kernel cycling through all four every 0.25 time units, decay matches
exp(-0.3 k t). `models/test/two_speed.pl` (slow x to y, fast y to z)
matches its closed forms under each kernel and under `auto`, which starts
uniformized and leaves it once y has gone. In `rps.pl` (interacting cells)
the mean densities over 60 replicates at t = 2 agree between every kernel
and the uniformized one.

## Monitoring worst-case and measured cost

`rdc --profile` builds an instrumented module: before every control
instruction it adds the number of original instructions executed since the
last checkpoint to a counter, and `run` records each attempt's total in a
4,096-bin histogram. The counts are exact for the uninstrumented code, so they
can be compared with the certificate directly. `make perf` runs each model
from three kinds of initial condition (uniform random legal states, a few
large clumps, one background state with 2% speckle) and reports, per time
window, the mean, p50, p99, p99.9 and maximum instructions per attempt, the
acceptance rate and the measured attempts/s of the plain build on the same
trajectory. It fails if any attempt exceeds the certificate.

The mean cannot be predicted reliably from the model alone. Which (A,B) pairs
are adjacent depends on clumping, so the cost distribution drifts as patterns
form: in `cavern_large` started from sparse speckle, p99 falls from 419 to 305
within eight time units as the system organizes. The viewer shows the same measurements live.

## Pure Prolog simulator

`rdsim.pl` simulates constant-rate models with no compilation step, using the
reference rule evaluator and exact uniformization:

```
swipl rdsim.pl -- models/rps.pl --size=32 --time=2 --seed=1
```

It is a proof of concept, 30 to 50 times slower than the compiled module
(22,000 to 51,000 events per second). Mean densities on `decay`, `rps`,
`two_speed` and `runtumble` agree with the compiled simulator (largest |z| of 14
comparisons: 1.28). It rejects clocks, time-dependent rates, sheared worlds
and models with more than 256 states.

## Limitations and next steps

* **Full tabulation.** A larger merge cap does not make the compiler
  tabulate state pairs: merging stops at one table per dispatch group keyed on
  the field classes the rules read (copy fields never enter a key), and merges
  are evaluated by enumerating the merged table, capped at 65,536 raw entries.
  Building merged tables from their parts would lift that cap.
* **Fewer instructions per attempt.** About 183 of every attempt's
  instructions are fixed bond choice, RNG and update, and the per-unit
  prefixes (tests, key, skip) dominate the rest. Merging is greedy, with a
  flat size cap; a cost model that weighs table memory against measured
  frequencies (from the profiling build) could choose merges better.
* **Comparisons between fields.** Guards such as `S1 > S2` defeat per-field
  classes; interval-labelled decision diagrams would store them in linear
  rather than quadratic space. Derived keys cover a comparison of two
  sums of lookups when the fields are read nowhere else; a guard between
  fields that are also written (the cavern's diffusion) is not one.
* **Derived keys** are found only for sums: a lookup that reads two fields
  (`shield_count(Slot1, Slot2, N)`), a product of lookups or a `min` over
  them leaves the clause on raw keys, and so does a lookup that fails for
  some value of its field. A unit keyed on a sum is not merged with other
  units.
* **Wide cells.** Every per-cell table reads word 0, so the fields they read
  must fit there together with the ports; neighborhood rules and spike-basis
  site reactions take states of one word (32 bits for the spike basis).
  The layout search tries two layouts and builds the module under each,
  which makes a wide model's compile 2.7 times as long (75 s against 28 s
  for `wide_state.pl`); a mixed-radix packing that
  shares a word between fields whose ranges are not powers of two, an
  order that puts the most-read fields in word 0, and interleaving a
  cell's words in one cache line instead of planes are not tried.
* **Demand analysis.** A key field is currently tabulated in full whenever the
  body mentions it. A body that only inspects part of a term (its functor, say)
  could key on that part.
* **Unary reactions.** Single-site events are written as pair rules and fire per
  bond. A `u(A, C, Rate)` form with per-site hazard needs its own proposal
  stream in the kernel.
* **Tighter bound.** M counts identity outcomes and uses pairwise test
  compatibility; a tighter M means fewer null proposals.
* **Geological autonomy and other projection certificates** (report section 3)
  can be read off the per-case read/write field sets but are deferred.
* **Viewer.** Runs on the main thread; a worker with `OffscreenCanvas` would
  keep painting smooth at high speeds. Colors are per state, with no
  projection views (geology only, signals only) yet.
* **Ecology.** The cavern rates are illustrative. With the current ones the
  population fills the open cave; nothing here is calibrated.
* `models/cavern_tiny.pl` and `cavern_large.pl` embed `models/cavern_rules.inc`
  and `models/cavern_display.inc` textually, since models cannot load files.
