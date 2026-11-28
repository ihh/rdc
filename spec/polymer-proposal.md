# Proposal: directed bonds and polymers

Status: implemented through RNA folding: ports, `carry/2` (decided at
compile time when the body reads a port, else a computed copy through a
direction table with stretch and legality checked at runtime), the partner
fix-up with its kind and legality checks, the repair of a dangling port,
every kernel (a fix-up lists
the partner sites it writes for the event-driven kernels to refresh; the
direct kernel's totals leave out moves that stretch a bond). Tests:
chains, a membrane, and RNA folding (`models/test/chain.pl`,
`membrane.pl`, `rna.pl`, `replicate.pl`; `tests/test_bonds.mjs`,
`tests/test_rna.mjs`), template-directed replication, and the systems
listed at the end (`assemble.pl`, `ends.pl`, `indel.pl`, `diamond.pl`;
`tests/test_polymers.mjs`). This is a language, compiler and
simulation extension, scoped here for a decision.

## Goal

Let a model define *directed bonds* between neighbouring cells, so that
chains of cells (polymers, doubly linked lists) keep their connectivity as
their monomers move. The intended use is lattice models of nucleic acid
folding kinetics in the style of `~/carnaval`. There, an RNA strand is a
walk on the lattice where two bases may share a site only if they pair
(the "two-tolerant" walk of the folding literature), and a monomer moves to
a neighbouring site only if that site is still adjacent to both of its
backbone partners.

As elsewhere in rdc, the feature has a conceptual definition in Prolog,
written with board reads and writes, which the pure Prolog simulator runs
as the reference semantics. The compiler recognises it and implements it
in a form that runs fast.

## The idea in one paragraph

A bond is a pair of pointers. Each end lives in a *port*, a field of a
cell's state that holds a direction or `null`. Ports come in named pairs,
one incoming and one outgoing (a monomer's `prev` and `next`), and two
neighbouring cells are bonded when an outgoing port of one points at the
other and an incoming port of the same type in the other points back. A reaction AB -> CD already
rewrites both cells of its pair, so it can make, break and redirect any
bond *between* home and neighbour by writing port fields, as models do
today. What it cannot do is move a cell that is bonded to a third cell: the
third cell's pointer would go stale. The extension adds exactly that, with
one primitive: carry a port's bond from one cell of the pair to the other.
The reaction stays a two-cell table lookup. The bond directions of C and D
are computed at compile time, because a reaction's move direction is fixed
in each `r/6` table. The only new runtime work is a fix-up at the far end
of each carried bond: one field rewrite in the partner cell, through small
lookup tables and no reaction tables.

## Surface language

### Declaring ports

```prolog
% bond_dir(Pair, State, Dir, End): State has the port pair Pair, whose End
% (in or out) points in direction Dir, or is null
bond_dir(a, mono(_, In, _),  In,  in).
bond_dir(a, mono(_, _, Out), Out, out).
% bond_type(Pair, Type): what an out port must meet at the other end
bond_type(a, backbone).
```

This is the `bond_dir(BondName, U, Dir, outgoing)` accessor of the brief,
where a bond name is a pair of ports, one in and one out. The proposal
separates the pair's *name* from its *type*: a bond joins an out port and
an in port of the same type, whatever their pairs are called. The
separation matters at a paired site in the two-tolerant walk, which holds
two bases from the same strand and so two backbone pairs:

```prolog
bond_dir(a, pair(_, _, Ia, _, _, _), Ia, in).
bond_dir(a, pair(_, _, _, Oa, _, _), Oa, out).
bond_dir(b, pair(_, _, _, _, Ib, _), Ib, in).
bond_dir(b, pair(_, _, _, _, _, Ob), Ob, out).
bond_type(b, backbone).
```

A base in pair `a` of one cell is bonded to whichever pair of the next cell
holds the next base; if the type were the name, a single base (pair `a`)
could never bond to the second base of a pair site. A reaction that splits
a pair names the pair whose bonds go where. A pair of ports is also one
base, which the two-tolerant rules below use.

The `bond_dir/4` clauses must be projections: Dir must be an argument of
the state, and that argument must be a free direction-or-null field. The
compiler checks this, so that rewriting the field from outside the pair
changes nothing else. Whether the rewritten state is legal under `cell/1`
is checked when it happens (see "How it compiles").

### The bond relation (conceptual)

```prolog
% the bond: U's out port points at V, and V's in port of the same type points back
bonded(Xu, Yu, Pu, Xv, Yv, Pv) :-
    read(Xu, Yu, U), bond_dir(Pu, U, D, out), D \== null, bond_type(Pu, T),
    neighbour(Xu, Yu, D, Xv, Yv), opposite(D, E),
    read(Xv, Yv, V), bond_dir(Pv, V, E, in), bond_type(Pv, T).
```

This is the `has_directed_bond` of the brief, with ports. Bonds exist only
where both pointers agree. A dangling pointer is no bond.

### Making and breaking bonds inside the pair: no new primitive

Ports are fields, so a reaction makes a bond between home and neighbour by
writing C's out port as the reaction's direction and D's in port as its
opposite. It breaks one by writing `null`. Reading a port's direction, or
testing whether two ports line up or oppose, is ordinary unification on the
state together with the world's `offset/2` and its exports. None of this
needs a reserved word.

### Moving a bond: one primitive, `carry/2`

```prolog
carry(home:Pair0, neighbour:Pair1)          % both ends of the pair
carry(home:Pair0/out, neighbour:Pair1/out)  % one end
```

Read it as: "the bonds at Pair0 of the home cell before the reaction are
at Pair1 of the neighbour cell after it". The partner keeps its port, and its
pointer is redirected to the cell that now holds the bond. When From and To
are the same cell and the same port, the bond stays and nothing needs
doing. `carry(home:p, home:q)` renames the port within a cell. The brief's
predicates are sugar over this one:

| brief | rdc |
| --- | --- |
| `moves_outgoing_home_bonds` | `carry(home:P, neighbour:P)` for each out port P of A |
| `moves_incoming_home_bonds` | the same for each in port |
| `moves_home_bonds` | both |
| `keeps_*_home_bonds` | nothing (the ports pass through unchanged), or `carry(home:P, home:P)` to ask for the repair check below |
| `*_target_bonds` | the same with `neighbour:` as the source |
| a named subset | `carry` on just those ports |
| `equal_up_to_bond_dir_rotation/3` | not written by models (they leave the port fields of an output as variables and `carry` binds them); in the reference semantics it is the step under `carry` (below) |

Conceptual definition, with reads and writes (r/6, move direction M from
home at H to neighbour at N), for one end. Both `carry` and `release` are
built on one lookup, `bond_partner/4`, which follows a port to the cell it
names and reads that cell's state, whatever it holds. Whether that state
points back is a separate test, ordinary Prolog over the `bond_dir/4`
projections.

```prolog
% bond_partner(Cell:P/End, N, A): port P/End of Cell holds a direction D;
% the cell at offset D holds N, and A is its address (the write handle).
% N need not have a port pointing back.
bond_partner(Cell:P/End, N, A) :-
    cell_at(Cell, X, Y, S), bond_dir(P, S, D, End), D \== null,
    neighbour(X, Y, D, Xp, Yp), A = at(Xp, Yp), read(Xp, Yp, N).

% points_back(N, P/End, D, Pp): N has a port Pp of the opposite end, of a
% kind that may meet P's, holding the opposite of D
points_back(N, P/End, D, Pp/End1) :-
    opposite_end(End, End1), opposite(D, E),
    bond_dir(Pp, N, E, End1), kinds_meet(P, Pp).

carry(From:P0/End, To:P1/End) :-
    cell_at(From, Xf, Yf, S0), bond_dir(P0, S0, D0, End),
    (   D0 == null -> set_port(To, P1, End, null)
    ;   neighbour(Xf, Yf, D0, Xp, Yp), cell_at(To, Xt, Yt, _),
        direction_between(Xt, Yt, Xp, Yp, D1)      % (fails: stretched, the reaction cannot fire)
    ->  bond_partner(From:P0/End, N, A),
        (   points_back(N, P0/End, D0, Pp)
        ->  set_port(To, P1, End, D1), opposite(D1, E1),
            with_port(N, Pp, E1, N1), cell(N1), write(A, N1)
        ;   set_port(To, P1, End, null) )         % dangling: repaired to null
    ).

% release(Cell:P/End): the bond at P/End is broken from this side: P
% becomes null, and so does the partner's end if it points back
release(Cell:P/End) :-
    cell_at(Cell, _, _, S), bond_dir(P, S, D, End),
    (   D \== null, bond_partner(Cell:P/End, N, A), points_back(N, P/End, D, Pp)
    ->  with_port(N, Pp, null, N1), cell(N1), write(A, N1)
    ;   true ),
    set_port(Cell, P, End, null).

% with_port(S0, Pair/End, Dir, S): S is S0 with that port's direction
% replaced (equal_up_to_bond_dir_rotation, as a function); derived from the
% bond_dir/4 projections, never written by a model
```

`with_port/4` is the brief's `equal_up_to_bond_dir_rotation` in the form
the reference semantics needs: the pure Prolog definition of `carry` has to
build "this state, with one port redirected", and the compiler derives that
from the projections. The `cell(N1)` test is the partner legality check.

The stretch test comes first and reads only the pair (where the partner
sits relative to To follows from the port's direction and the move), so a
dangling port constrains its owner's moves exactly as a bond would, and
the first move within that constraint finds nothing pointing back and
resets the port. Repair is part of the move, not a reaction of its own.
This keeps stretching moves out of every kernel's rates (the direct
kernel never draws one), so intact chains move without rejected draws. A
carry that would stretch a bond makes the reaction impossible: its rate is
zero in that configuration. That is the polymer constraint, and what
carnaval does. A model that wants the bond to snap instead uses
`release/1` in a second clause.

Implemented: `carry` as above (`bond_partner` in `rd_codegen` locates and
reads the partner; its slot search is `points_back`; the check pass
tests the kind and the new state's legality, or resets the To cell's port
through a table of each alternative's ports by name and checks that
state; the write pass writes). Ports that merely pass through are not
checked. Checking them would mean reading every partner on every event; a
model that wants it asks with `carry(home:P, home:P)`.

### Dropping a bond to an outside partner: `release/1` (planned)

```prolog
release(home:P/End)    % P/End becomes null, and so does the partner's end if it points back
```

This is the polite drop, for a monomer about to be removed or a bond to a
third cell that breaks. It is not needed for correctness: a partner left
with a dangling port resets it at its next carry. It saves the partner
the moves it would spend constrained by a bond that no longer exists. Its
name may change, since `release/2` is taken.

### Reserved words, in all

`bond_dir/4` and `bond_type/2` or `bond_compatible/2` (declarations), `carry/2` and `release/1`
(reaction goals, like `swap` and `gain/2`), and optionally sugar such as
`moves_bonds(Type)`, which carries every port of that type from home to
neighbour under the same names. Everything else is fields and unification.

## How it compiles

**Tables stay pairwise.** A reaction's tables are still indexed by (A, B)
for each direction. A `carry` contributes to the outcome in two ways.

1. **The output port fields.** The new direction for P1 is the old
   direction of P0 minus the move, D1 = D0 - M as offsets. It depends on D0
   and on the table's direction, so it is a field computed from an input
   field. The compiler already turns output fields that copy an input field
   into copy operations (`cp`, `rd_analyze` `encode_out`), which keeps those
   fields out of the table key. The extension adds a copy through a small
   lookup, D0 -> D0 - M, one table of (k+1) entries per move direction, so
   port values never multiply the table size. Without this, every port
   would multiply the key space by k+1 (5 on a square grid), and a paired
   site with four ports would multiply it by 625.
2. **A partner fix-up**, carried in the outcome's program as gains and
   cursor moves already are (`rd_units`: one program per distinct list of
   effects). When the outcome fires, for each carried port:
   - the partner's site is the home or neighbour site plus D0 (the
     neighbour-index table the kernels already use);
   - read the partner's state, find its alternative from the tag, and find
     the matching port of the opposite end and same type whose direction
     points back (a small table per bond type and alternative: port offsets
     and widths);
   - write E1 = opposite(D1) into that field, unless the partner's new
     state is illegal under `cell/1` (one lookup in a bitmap of legal
     codes, 4,096 bits for a 12-bit state), in which case the reaction does
     not fire, like a stretched bond;
   - if no port points back, write null into P1 instead (the repair);
   - mark the partner site as changed, so that the event-driven kernels
     update it, as they do for the pair.

**Stretched bonds** are rejected at runtime, not in the table. Testing D0 -
M against the neighbour set is one lookup. Rejecting an outcome after
selecting it amounts to thinning with acceptance 0 or 1, which is exact
under the uniformized and clocked kernels: the event becomes a null event,
as if its rate were zero in that configuration. The direct kernel's pair
totals evaluate the copy tables for each pair, so a stretching move adds
no rate and is never drawn (implemented: `unit_code(total, ...)` in
`rd_codegen`); the partner checks, which read a third cell, reject at
runtime as thinning. Putting the stretch test in
the table instead would bring the port fields into the key, which is
exactly the cost the copy lookup avoids.

**Bonds inside the pair.** When the carried bond's partner is the other
cell of the pair (D0 = M), the fix-up writes nothing outside the pair, and
the compiler resolves the bond in C and D at compile time.

## Is it exact?

Yes, for the semantics above. A reaction's rate still depends only on A, B
and the direction, and the stretch rule makes it zero in some
configurations. The update is a deterministic function of A, B, the
direction and the partners' states. The process remains a continuous-time
Markov chain on board configurations. It is simulated exactly by the
uniformized and clocked kernels, whose null events cover the rejected
attempts.

What the extension does not give: rates that depend on the partners'
states. In carnaval the energy of a move depends on stacking with
neighbouring pairs, and stacking is out of scope here. Within this proposal a move's rate can depend on A and
B (including whether A is a paired site), and site reactions can tally
neighbour states (`tally/2`), but a pair reaction cannot read a bonded
partner's base. A Metropolis rule that needs the partner's state would need
rates that read third cells, a larger change that touches every kernel's
bound computation. This is the main limit for nucleic acid kinetics, and a
natural second step if the first one works.

## Blast radius

| part | change | size |
| --- | --- | --- |
| `rd_load` | `bond_dir/4`, `bond_type/2`; `carry/2`, `release/1` as reaction goals and effect markers (like `swap`) | small |
| `rd_type` | check that port fields are free direction-or-null fields; port offset tables per alternative; the legal-state bitmap | small |
| `rd_analyze` | `carry` in outcomes: bind output ports via the direction-copy lookup, record fix-ups in the effect list; require `r/6` (a move direction) | medium |
| `rd_units` | fix-ups ride in programs; merging treats them like gains | small |
| `rd_codegen` | emit the copy lookup, the stretch test, and the partner fix-up (read, find back port, write, mark changed) | medium: the bulk of the work |
| kernels | every kernel: the partner sites a fix-up writes are refreshed after the event; the direct kernel's totals check the copy tables | small |
| certificate | each carried port adds a bounded cost to its outcome's worst case | small |
| mean field and pair approximation | not offered for models with ports (they track single sites and pairs) | small (rejection) |
| `rdsim.pl` (reference) | the conceptual definitions, run literally with board reads and writes | medium |
| game layer, script interpreter | none needed. `write/3` from a script can leave dangling pointers, which the docs should say | none |
| viewer | draw bonds as lines between bonded cells | small, optional |
| tests | chains stay connected under random moves; stretched moves never fire; repair; exact transition probabilities against `rdsim.pl` on small boards (the conformance tests currently harvest pairs, and would harvest a pair plus its partners) | medium |

Nothing outside the reaction path changes, and models without ports compile
to the same bytes.

## What it costs at runtime

An outcome without carries costs what it does now. An outcome with c
carried ports adds, per port, a neighbour lookup, a state read, a tag
decode, a port scan over at most a few ports, a field write and a change
mark. That is a few tens of instructions, plus the event-driven kernels'
update for the partner site. A monomer has two ports, so a move costs
roughly twice a plain move. The table sizes are unchanged by the ports.

## Table size

For a two-tolerant RNA model (see the next section) the copy lookup is
what makes the tables buildable: with port fields in the key they would
be about 3,850^2 x 4 entries; without them, the size of an ordinary model
with a dozen kinds of state.

## Carnaval readiness: the two-tolerant walk

### Parallel and antiparallel bases

When two bases move onto one cell, one of them is designated the
*parallel* base and the other the *antiparallel* base. A paired cell has
one port pair of each kind (four ports), and a single base has one port
pair of a third kind:

```prolog
bond_dir(single, mono(_, In, _),  In,  in).
bond_dir(single, mono(_, _, Out), Out, out).
bond_dir(par,  pair(_, _, Ip, Op, _, _), Ip, in).
bond_dir(par,  pair(_, _, Ip, Op, _, _), Op, out).
bond_dir(anti, pair(_, _, _, _, Ia, Oa), Ia, in).
bond_dir(anti, pair(_, _, _, _, Ia, Oa), Oa, out).
% which pairs may be joined by a bond (out end first)
bond_compatible(single, single). bond_compatible(par, par). bond_compatible(anti, anti).
bond_compatible(single, par). bond_compatible(par, single).
bond_compatible(single, anti). bond_compatible(anti, single).
```

`bond_type/2` becomes this compatibility relation: a bond joins an out
port and an in port whose pairs are compatible. A `par` port never meets
an `anti` one.

### What the designation buys

* **Hairpin stems are legal.** With i paired with j in cell p and i+1 with
  j-1 in the neighbouring cell q, p has a `par` out to q and an `anti` in
  from q. Those are different kinds, so the rule below allows them, though
  both strands are one molecule.
* **Next-but-one pairing is caught by a cell-level rule:** *no cell has an
  in and an out of the same kind pointing to the same neighbour.* If i
  pairs with i+2, the base i+1 between them points its in and its out at
  the same cell, with one port pair. That holds whether i+1 is single or
  itself paired.
* **Neighbouring paired cells agree.** Since `par` meets only `par` (or a
  single base) and `anti` only `anti`, a bond between two paired cells
  carries the designation across. Along a stem, the parallel strand is the
  same strand in every cell, and single bases let it change between
  helices.
* **Next-but-two pairing** would need three mutually adjacent cells. That
  is impossible on the square grid, which has no triangles; on hex and
  diagonal worlds it needs a rule of its own.

### Parallel stacking needs its own rule

If i pairs with j in p and i+1 with j+1 in q, the forced designations make
p's `par` out and `anti` out point at the same neighbour, and q's two ins
point back. The rule above sees no in and out of one kind there. Parallel
stacking therefore needs a second cell-level rule: *a cell's `par` and
`anti` outs never point the same way, nor do its ins.* An antiparallel
stem never trips it, because there each cell has one in and one out
toward the next cell.

### Where the designations conflict

The designation flips between the two bases of a cell and is kept along
any bond between paired cells. A loop of bases alternating bonds and
pairs can therefore be labelled only if it contains an even number of
pairs. That number equals the number of steps between cells around the
loop. On the square grid every closed walk has an even number of steps,
so a labelling always exists. On hex or diagonal worlds a three-cell loop
exists, and a stacked three-way junction with no unpaired bases between
its helices has no labelling. That structure is then unrepresentable on
those worlds, which is a real limit, but only there.

### Pair formation reads the partners

When base u is joined by another base to make a pair, u's port pair
changes from `single` to `par` or `anti` without moving. If u is bonded to
a paired neighbour w, only one choice keeps the bond valid, and that
depends on w's designation, which is a third cell. So bonds that stay in
place but change kind need the fix-up path's partner check: a read with no
write, and the reaction does not fire if a bond would break. A model writes
pairing as two outcomes, one for each designation, and at most one
survives the check. The same check covers the reverse, a pair splitting
into two single bases (`par` and `anti` both become `single`, which is
compatible with everything, so that direction never fails).

### The rules, all on single cells

| carnaval rule (`cell.h:128-144`) | here |
| --- | --- |
| no pairing with the next base | impossible: a bond joins two different cells |
| no pairing with next-but-one | no cell has an in and an out of one kind to the same neighbour |
| no pairing with next-but-two | impossible on the square grid; not caught on hex or diagonal worlds |
| no parallel stacking | a cell's `par` and `anti` outs never point the same way, nor its ins |
| stacking energy | out of scope (it needs rates that read partner cells) |

All of these are rules on one cell's state, written in `cell/1`. A
reaction's own two output states are checked when it is compiled. The
fix-up is the one way a state can change at runtime from outside its
pair, so it checks the partner's new state against the bitmap of legal
states: a base joining a pair cell can otherwise leave its old neighbour
pointing in and out the same way. With these checks, every rule holds at
every step.

### State budget

On the square grid a port has 5 values (four directions or null). A single
base has 4 x 25 = 100 states. A paired cell has 6 base pairs (with the
designation, A-U and U-A are different) x 625 = 3,750, fewer once the
rules remove the illegal port combinations. With empty cells that is about
3,850 states, 12 bits. Port fields leave the table key through the copy
lookup, so the tables have the size of an ordinary model with about a
dozen kinds of state.

## Planned systems (after RNA folding and replication)

Each uses only ports, ordinary writes inside a reaction's pair, and
`carry/2` on one end:

* **Assembly from monomers.** Bonds form and break at low spontaneous
  rates: two adjacent monomers with free ports bond by writing each
  other's ports, and a bond breaks by writing null into both ends. Both are
  inside the pair.
* **Growth and shrinkage at the ends.** An end monomer beside an empty cell
  lays a new monomer bonded to it; an end monomer is removed by a reaction
  along its own bond, so its partner is the other cell of the pair.
* **Internal insertion and deletion**, a birth-death process close to
  TKF91 (no insertions at the ends). Insertion, U-W to U-V-W: a reaction
  of U with an empty cell beside both creates V there, moves the out end of
  the U-W bond to V (`carry(home:b/out, neighbour:b/out)`; the fix-up
  redirects W, and the stretch rule needs W to be V's neighbour), and bonds
  U to V. Deletion, the reverse: a reaction of V with U moves the V-W
  bond's out end to U and empties V's cell (U and W must be neighbours).
* **A diamond builder.** A builder state carries the growing end and a
  step counter: from the seed it steps NW, NE and SE, laying a monomer at
  each, then SW, closing the loop with a bond to the seed: a loop of four
  with diagonal bonds and an interior of one cell. The seed waits in an
  inert parked state until the builder returns, so nothing else reacts
  with it in between. Needs eight-direction bonds (the Moore world).

## Assessment

**Clean?** Mostly. The core is one primitive, `carry/2`, plus `release/1`
and declarations, with ports in named in/out pairs; everything else is
fields and unification. Its
conceptual definition is a short Prolog clause with reads and writes. The
one compromise is the runtime stretch test, which keeps tables small at
the price of turning off the direct kernel for these models.

**Feasible?** Yes. Each piece has a precedent in the compiler: effects
carried in outcome programs (gains, cursor moves), copies of input fields
into outputs, neighbour tables, and changed-site marking in the
event-driven kernels. The new code is the direction-copy lookup and the
partner fix-up in `rd_codegen`.

**Effort.** Comparable to site reactions: a few weeks of focused work
including the reference semantics, the tests and the docs, with the codegen
fix-up and the conformance tests as the largest items.

**Risks.**
- Two outcomes in different attempts whose fix-ups touch the same partner
  are fine, since attempts are sequential. A future parallel or
  synchronous update (`sweep`, spikes) would have to forbid ports or
  resolve conflicts.
- Ports in site reactions (no movement) make sense only for `release/1`.
- Hex worlds work unchanged (offsets are axial, and D0 - M is checked
  against the world's neighbour list). Worlds with diagonal neighbours make
  the two-tolerant walk closer to carnaval's cubic lattice with diagonal
  steps.

**Recommended first step.** A doubly linked chain on a square grid, of
monomers with `prev` and `next` ports, moving by `carry` with the stretch
rule, and the chain-connectivity test. That exercises every new piece
except paired sites. Paired sites (four ports, splitting and joining
pairs) come next, then a comparison of folding statistics with carnaval on
the same sequences, which would show how much the missing partner-dependent
rates matter.
x