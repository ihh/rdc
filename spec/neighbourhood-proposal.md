# Proposal: neighborhood rules, with qualifiers as operators

Status: not built as written. What was implemented instead is a reaction
syntax that is sugar for the existing `r` forms, `A + B => C + D @ R :- Body`
for a pair and `A => C @ R :- Body` for a site, with the qualifiers (`dir`,
`carry`, `tally`) as goals in the body (docs/language.md, "Writing reactions"; `lib/rd_load.pl`). The
`update/6` form below was not implemented. A rule that names a cell and its
whole neighborhood, `update_hood/6`, is built as an unoptimized general
form: tabulated by brute force over every neighborhood and run on the
uniformized kernel (docs/language.md, "Neighborhood rules"; `lib/rd_hood.pl`). The
semantics it rests on is in `spec/rdc-spec.tex` §3, "Neighborhood rules: the
general form".

## The problem

A reaction clause names a pair of cells, `r(A, B, C, D, Rate)` or
`r(A, B, C, D, Rate, Dir)`, or a single cell, `r(A, C, Rate)`. Some goals in
its body reach past those arguments:

- `tally(Pattern, N)` counts the neighbors of the cell that match
  `Pattern`. The neighbors appear nowhere in the clause.
- `carry(home:P, neighbor:Q)` reads the cell a port points at, and the
  outcome may rewrite it. That cell is neither `A` nor `B`; `home` and
  `neighbor` are keywords that stand in for arguments the clause does not
  have.
- `swap`, `remove(target)` and `gain(Meter, N)` act on things that are not
  in any state: cursors and meters.

None of these is a Prolog predicate in the ordinary sense. Each is a hook
into the compiler, which supplies the missing context, so a clause cannot
be read, run or reasoned about as Prolog on its own.

## The full form

One rule names a cell, its neighborhood, both after the event, the side
effects, and the rate:

```prolog
update(A, Bs, C, Ds, SideEffects, Rate).
```

- `A` and `C` are the cell's state before and after.
- `Bs` and `Ds` are the neighborhood's states before and after, a list in a
  fixed order of positions (below).
- `SideEffects` lists what the event does beyond the states:
  `move(From, To)` for a label (a cursor) carried from one position to
  another, `remove(Pos)` for a label destroyed, `gain(Meter, N)` for a
  meter. The moves and removals are the partial bijection on positions that
  the spec calls σ.
- `Rate` is the rate of this outcome in this neighborhood.

This is the semantics written as a predicate: the spec's generator sums
the rates of the answers of `update/6` over every cell, with the side
effects applied to labels and meters.

## The short form: `r` with qualifiers

The short form keeps the arguments a reaction usually needs and moves
everything that reaches past them into a list of qualifiers, the last
argument:

```prolog
r(A, B, C, D, Rate, Quals) :- Body.    % a pair: Quals includes dir(Dir)
r(A, C, Rate, Quals) :- Body.          % a single cell: no dir
```

The qualifiers are fixed in the head, and each is an operator relating the
short form's arguments to the full form's:

| Qualifier | Reads | Writes |
|---|---|---|
| `dir(Dir)` | `B` is the neighbor at `Dir` | `D` replaces it |
| `tally(P, N)` | `N` counts the neighbors matching `P` | nothing |
| `carry(X:P, Y:Q)`, X and Y each `home` or `neighbor` | the partner of `X`'s port `P`, and whether it points back | `Y`'s port `Q`; the partner's port, redirected to `Y`, or `Y`'s port set to `null` if nothing points back |
| `swap` | nothing | `move(home, Dir)` and `move(Dir, home)` in `SideEffects` |
| `remove(target)` | nothing | `remove(Dir)` |
| `gain(M, N)` | nothing | `gain(M, N)` |

**The frame rule.** Nothing in the neighborhood changes except by
permission of `dir` (the neighbor at `Dir`) and of the carries (each
partner's port). Every other position of `Ds` equals `Bs`. A single-cell
rule, with no `dir`, has `Ds = Bs`, so it can change only its own cell.

**Carries move bonds only between the pair.** Both ends of a carry are `A`
or `B`; no qualifier moves a bond onto a third cell. A bond's partner, the
cell at the other end, can lie beyond the pair, and a carry reads it and may
redirect its port, but the bond itself stays held by `A` or `B`. Where the
partner lies follows from the stretch test: before the event it is next to
the cell the bond comes from, X, and after it must be next to the cell the
bond goes to, Y, so it lies in N(X) ∩ N(Y). For a carry between the two
cells of the pair that is next to both, and so within A's neighbors. For a
carry that keeps the bond at `A` (renaming a port at home), it is next to
`A`. For one that keeps the bond at `B` (renaming a port at the
neighbor), it is next to `B`, up to two steps from `A`, and it is read but
not rewritten, since it still points at `B`.

**The positions.** So that every cell a pair rule reads is among its
arguments, `Bs` covers the pair's joint neighborhood when `dir` is present:
the cells next to `A` or `B`, `A` and `B` included (12 cells on the Moore
world when `B` is orthogonal to `A`, 14 when diagonal; 8 on the von Neumann
world). Without
`dir`, `Bs` is A's k neighbors. The extra cells cost nothing in the tables:
a partner is read only when an outcome fires, never as part of a table key.

**The expansion** puts the reads before the body and the writes after it:

```prolog
r(A, B, C, D, Rate, Quals) :- Body.
% expands to
update(A, Bs, C, Ds, Effects, Rate) :-
    Reads,     % dir(Dir) binds B from Bs; tally(P, N) binds N from Bs
    Body,      % computes C, D and Rate, as now
    Writes.    % dir puts D at Dir; each carry sets Y's port and redirects
               % its partner; swap, remove and gain extend Effects; every
               % other position of Ds is that of Bs
```

Several carries thread `Ds` in sequence, as a DCG threads its list; two
ports of one cell bonded to the same partner (an RNA duplex) write
different fields of it. A carry's stretch test is a failure of its goal, so
the outcome does not exist, the zero rate it is now.

## The current forms

Existing models keep their meaning:

- `r(A, B, C, D, Rate, Dir) :- Body` with a direction (not a list) as the
  last argument is `r(A, B, C, D, Rate, [dir(Dir) | Q])`, where `Q` holds the
  `carry`, `swap`, `remove` and `gain` goals found in the body.
- `r(A, B, C, D, Rate) :- Body` is the same with `Dir` free: every
  direction, each at `Rate`.
- `r(A, C, Rate) :- Body` with `tally(P, N)` goals in the body is
  `r(A, C, Rate, [tally(P, N), ...])`.

So the qualifier list is the canonical short form, and the forms in use
today are sugar for it.

## What the compiler does with it

The compiler keeps its factorized tables. It reads each clause's
qualifiers, which are static, and the reads of its body, and picks:

| The rule reads and writes | The table | As now |
|---|---|---|
| `dir` only | a pair table | `r/5`, `r/6` |
| `tally` only | a tally table | site reactions |
| `dir` and carries | a pair table with copy tables and the partner fix-up | `carry/2` |
| `update/6` written directly, reading `Bs` otherwise | a table keyed on the whole neighborhood | not available now |

The last row is new: a model could write `update/6` itself, and the
compiler would accept it when the table fits its budget (for 3 states on
the von Neumann world, 3^5 = 243 keys) and otherwise reject it, naming the
reads that forced the full key.

## What it fixes

- **Every clause is Prolog.** The expanded program runs as plain Prolog: the
  reference evaluator can evaluate `update/6` directly, and a test can ask
  `update(fire, Bs, C, Ds, E, R)` for a given `Bs` and get every outcome.
- **No keywords stand in for missing arguments.** `home` and `neighbor`
  become positions in `Bs`, and every qualifier is an operator with its
  inputs and outputs among the rule's arguments.
- **A rule's footprint is in its head.** The qualifiers say which cells it
  may read and which it may change; the frame rule makes the rest
  unchangeable, so a pair rule cannot alter a third cell by accident.
- **The semantics and the language coincide.** The spec's generator is a
  sum over `update/6` answers, so the language's meaning is its own
  expansion.

## Steps, if adopted

1. A library module: `update/6`, the position order of `Bs` (A's
   neighbors, and the pair's joint neighborhood under `dir`), the
   qualifier operators and the frame rule, and the expansion from `r/3,4,5,6`.
2. The reference evaluator runs the expanded clauses, checked against the
   compiled kernels on every bundled model (the conformance tests already
   compare the two pair by pair).
3. The compiler's classification reads qualifiers and expanded clauses: the
   four rows above.
4. `update/6` allowed in models, with the budget check and its error.

## Questions for the author

- Whether the qualifier list replaces the current forms in the
  documentation, with those forms kept as sugar, or the reverse.
- The surface for user-defined qualifiers, if any: a declaration in the
  manner of DCG nonterminals, saying what a qualifier reads and writes.
