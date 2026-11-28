# Proposal: neighbourhood rules, with tally and carry as sugar

Status: proposed, not built. The semantics it rests on is in
`spec/rdc-spec.tex` §3, "Neighbourhood rules: the general form".

## The problem

A reaction clause names a pair of cells, `r(A, B, C, D, Rate)` or
`r(A, B, C, D, Rate, Dir)`, or a single cell, `r(A, C, Rate)`. Some goals in
its body reach past those arguments:

- `tally(Pattern, N)` counts the neighbours of the cell that match
  `Pattern`. The neighbours appear nowhere in the clause.
- `carry(home:P, neighbour:Q)` reads the cell a port points at, and the
  outcome rewrites it. That cell is neither `A` nor `B`; `home` and
  `neighbour` are keywords that stand in for arguments the clause does not
  have.
- `swap`, `remove(target)` and `gain(Meter, N)` act on things that are not
  in any state at all: cursors and meters.

None of these is a Prolog predicate in the ordinary sense. Each is a hook
into the compiler, which supplies the missing context. The clause cannot be
read, run or reasoned about as Prolog on its own.

## The idea

Give the missing context a place in the clause, and make the existing goals
sugar for ordinary predicates over it, in the way DCG notation is sugar.
A DCG rule `greeting --> [hello], name.` reads as a nonterminal, but it is
ordinary Prolog once expanded: two hidden arguments, the list before and
after, are threaded through every nonterminal. Nothing is magic; the
expansion is a few lines of term rewriting, and the expanded clause is the
meaning.

Here the hidden arguments are the neighbourhood before and after the event,
and the effects on labels and meters.

## The general rule

A neighbourhood rule names a cell, its neighbourhood, and both after the
event:

```prolog
hood(A, Bs, C, Ds, Rate).            % hood/5: no labels or meters touched
hood(A, Bs, C, Ds, Rate, Effects).   % hood/6: Effects, a list (below)
```

- `A` and `C` are the cell's state before and after.
- `Bs` and `Ds` are lists of the k neighbours' states before and after, in
  direction order: element `D` (from 0) is the neighbour at `offset(D, _)`.
  So `nth0(D, Bs, B)` reads the neighbour in direction `D`, with no keyword.
- `Rate` is the rate of this outcome in this neighbourhood, as now.
- `Effects` lists what the outcome does beyond the states:
  `move(From, To)` for a label (a cursor) carried from one position to
  another, positions being `home` or a direction; `remove(Pos)` for a label
  destroyed; `gain(Meter, N)` for a meter. Together the `move` and `remove`
  effects are the partial bijection on positions that the spec calls σ.

This is the semantics, written as a predicate: the generator in the spec
sums the rates of `hood/5,6` answers over every cell. (`hood` is a working
name; see the questions at the end.)

## The existing forms as sugar

Each current construct expands to `hood/5,6` clauses by term expansion, the
expanded clauses are the definition, and models need not change.

**Pair reactions.** A clause of `r/6` touches one neighbour and leaves the
rest alone:

```prolog
r(A, B, C, D, Rate, Dir) :- Body.
% expands to
hood(A, Bs, C, Ds, Rate) :- nth0(Dir, Bs, B), Body, set_nth0(Dir, Bs, D, Ds).
```

`r/5` is `r/6` for every direction with the same rate. `set_nth0/4` is
`Bs` with one element replaced, an ordinary library predicate.

**Tallies.** `tally/2` becomes an ordinary predicate of the neighbourhood,
and the expansion supplies the neighbourhood:

```prolog
r(A, C, Rate) :- Body.                 % Body may call tally(P, N)
% expands to
hood(A, Bs, C, Bs, Rate) :- Body'.     % Body' calls tally(P, Bs, N)

tally(P, Bs, N) :- aggregate_all(count, ( member(X, Bs), \+ X \= P ), N).
```

The expansion rewrites each `tally(P, N)` in the body to `tally(P, Bs, N)`,
exactly as a DCG expansion adds its two list arguments to each nonterminal.

**Carries.** `carry/2` becomes a library predicate that reads the partner
from `Bs` and writes it in `Ds`. For a carry from home, in a move toward
direction `M`:

```prolog
carry(home:P, neighbour:Q)
% expands to a goal over the hidden arguments
carry(home:P, neighbour:Q, A, Bs, M, C, Ds0, Ds)
```

which follows home's port `P` to direction `D0`, takes the partner `nth0(D0,
Bs, N)`, tests whether `N` points back (`points_back/4`, from the
`bond_dir/4` projections), and either sets the neighbour's port `Q` in
`Ds` to the new direction and rewrites the partner in `Ds` to point at it,
or sets the port to `null`. The stretch test is a failure of this goal,
so the outcome does not exist, which is the zero rate it is now. Several
carries in one body thread `Ds0` to `Ds`, as a DCG threads its list.

**Label and meter effects.** `swap` expands to `move(home, Dir)` and
`move(Dir, home)` in `Effects`; `remove(target)` to `remove(Dir)`;
`gain(M, N)` to `gain(M, N)`. Effects are collected by the same threading,
as a difference list.

**Clocks** are unchanged in the source. They are a property of states,
and the spec already writes them as stages inside the cell's state.

## What the compiler does with it

The compiler keeps its factorized tables; the cleanup changes how it knows
which table a clause needs. Today it knows because each construct is a
separate keyword. After it, the compiler reads the expanded `hood/5,6`
clause and asks which parts of `Bs` the body reads:

| The body reads | The table | As now |
|---|---|---|
| one element `nth0(Dir, Bs, B)` and changes only that one | a pair table | `r/5`, `r/6` |
| only counts of patterns over `Bs` | a tally table | site reactions |
| the element a port names, and writes it only by redirecting that port | copy tables and the partner fix-up | `carry/2` |
| anything else | a table keyed on the whole neighbourhood | not available now |

The last row is new: a model could write `hood/5` directly, and the
compiler would accept it when the neighbourhood table fits its budget (for
a few states on the von Neumann world it does: 3 states and k = 4 is 243
keys), and reject it with the size otherwise. The classification is the
same kind the compiler already does for state fields, which it keys on
only when a body reads them.

## What it fixes

- **Every clause is Prolog.** The expanded program runs in plain Prolog: the
  reference evaluator can evaluate `hood/5,6` directly, and a test can
  query `hood(fire, [rest, rest, rest, rest], C, Ds, R)` and get every
  outcome with its rate.
- **No keywords stand in for missing arguments.** `home` and `neighbour`
  become positions in the vector; `tally` and `carry` become library
  predicates with all their arguments; effects become an output list.
- **Users can write their own neighbourhood predicates,** declared as
  nonterminals are in a DCG, for example a helper that checks two
  opposite neighbours. Today only the compiler's own keywords can see the
  neighbourhood.
- **The semantics and the language coincide.** The spec's generator is a
  sum over `hood/5,6` answers, so the language's meaning is its own
  expansion, with no separate description to keep in step.

## What it does not fix by itself

- **Carries from the neighbour's side.** `carry(neighbour:P, ...)` moves a
  bond whose partner is next to the neighbour, up to two steps from home,
  outside `Bs`. Either the vector covers a pair-centred stencil (12 or 14
  cells on the Moore world, depending on direction), or a declared radius-2
  stencil around home (24 cells), or such carries stay a compiler-supplied
  construct. A stencil declaration, say `stencil(radius(2))`, would make
  `Bs` the 24 cells and keep everything above unchanged.
- **Table cost.** Clauses that read the whole neighbourhood in ways the
  compiler cannot factor will be rejected more often than they compile.
  That is the price of generality, and the error should say which reads
  forced the full key.

## Steps, if adopted

1. Define `hood/5,6`, `set_nth0/4`, `tally/3`, `carry/8`, `points_back/4`
   in a library module, and the term expansion from `r/3,5,6` and the
   effect goals.
2. Make the reference evaluator run the expanded clauses, and check it
   against the compiled kernels on every bundled model (the conformance
   tests already compare the two pair by pair).
3. Move the compiler's classification to read the expanded clauses: the
   four rows of the table above.
4. Allow `hood/5,6` in models, with the budget check and an error naming
   the reads that forced a full key.
5. Decide the stencil for carries from the neighbour's side.

## Questions for the author

- The name. `hood/5,6` is a working name; `rule/5,6`, `update/5,6` or
  `around/5,6` would do as well.
- The surface for user neighbourhood predicates: a declaration in the
  manner of DCG nonterminals, or an operator of its own for neighbourhood
  clauses (as `-->` is for DCGs).
- Whether effects belong in the rule's arguments (`hood/6`) or stay goals
  in the body that the expansion collects.
- The stencil for carries from the neighbour's side.
