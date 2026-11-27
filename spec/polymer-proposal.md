# Proposal: directed bonds and polymers

Status: proposal, not implemented. This is a language, compiler and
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
home at H to neighbour at N), for one end:

```prolog
carry(From:P0/End, To:P1/End) :-
    cell_at(From, Xf, Yf, S0), bond_dir(P0, S0, D0, End),
    (   D0 == null -> set_port(To, P1, End, null)
    ;   neighbour(Xf, Yf, D0, Xp, Yp),            % the partner
        read(Xp, Yp, Sp), back_port(Sp, P0, End, D0, Pp)
    ->  cell_at(To, Xt, Yt, _),
        (   direction_between(Xt, Yt, Xp, Yp, D1)  % still a neighbour: redirect both ends
        ->  set_port(To, P1, End, D1), opposite(D1, E1),
            with_port(Sp, Pp, E1, Sp1), cell(Sp1), write(Xp, Yp, Sp1)
        ;   fail )                                 % stretched: the reaction cannot fire
    ;   set_port(To, P1, End, null) ).             % dangling: repaired to null

% with_port(S0, Pair/End, Dir, S): S is S0 with that port's direction
% replaced (equal_up_to_bond_dir_rotation, as a function); derived from the
% bond_dir/4 projections, never written by a model
```

`with_port/4` is the brief's `equal_up_to_bond_dir_rotation` in the form
the reference semantics needs: the pure Prolog definition of `carry` has to
build "this state, with one port redirected", and the compiler derives that
from the projections. The `cell(Sp1)` test is the partner legality check.

Two choices are built in. First, a carry that would stretch the bond, with
the partner no longer adjacent, makes the reaction impossible: its rate is
zero in that configuration. That is the polymer constraint, and what
carnaval does. A model that wants the bond to snap instead uses
`release/1` in a second clause. Second, a carried port whose partner does
not point back is repaired to `null`, as the brief asks. Ports that merely
pass through are not checked. Checking them would mean reading every
partner on every event; a model that wants it asks with
`carry(home:P, home:P)`.

### Dropping a bond to an outside partner: `release/1`

```prolog
release(home:P)    % the bond at P is broken: P becomes null, and so does the partner's end
```

This is needed when a monomer is destroyed or a bond to a third cell
breaks: without it, the partner keeps a dangling pointer, which could
become a spurious bond if a cell later arrives that happens to point back.

### Reserved words, in all

`bond_dir/4` and `bond_type/2` (declarations), `carry/2` and `release/1`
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
as if its rate were zero in that configuration. The direct kernel promises
that every draw fires, so models with ports would not use it (or it would
have to put port fields back into its rates). Putting the stretch test in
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
| kernels | uniformized and clocked: the extra changed sites; direct kernel off for models with ports | small |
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

## State-space budget for a two-tolerant RNA model

On a square grid (k = 4) a port has 5 values. A single base with two ports
has 4 x 5 x 5 = 100 states. A paired site, with 6 allowed pairs and 4
ports, has 6 x 625 = 3,750. With empty cells, about 3,850 states fit in
12 bits. The table key is (A, B) with the port fields removed by the copy
lookup: about 4 + 6 + 1 kinds of state per cell, so the tables stay as
small as for an ordinary model of a dozen kinds. Without the copy lookup
they would be roughly 3,850^2 x 4 entries, and could not be built. The
copy lookup is therefore not optional: it is what makes the feature
affordable.

The two-tolerant rules beyond connectivity (carnaval `cell.h:128-144`,
which forbids pairing with the next, next-but-one and next-but-two base,
and parallel stacking) become rules on single cell states, which `cell/1`
can state and the partner legality check enforces:

| carnaval rule | here |
| --- | --- |
| no pairing with the next base | impossible: a bond joins two different cells |
| no pairing with next-but-one | no base (port pair) has its in and out pointing the same way |
| no pairing with next-but-two | impossible on the square grid, which has no triangles; not caught on hex or diagonal worlds |
| no parallel stacking | no two in ports of one type in a cell point the same way, and no two out ports |

The next-but-one rule has to look at a single base. A cell-level version
("no cell has an in and an out bond of the same type to the same
neighbour") also catches next-but-one pairing, at the cell holding i and
i+2. But it forbids a stacked pair in a hairpin stem, where i pairs with j
and i+1 with j-1 in the next cell: that cell is again joined to the first
by an out and an in of the same type. Within one RNA molecule both strands
of a stem have the same type. Between the two cells the difference is
whether one base or two carry the bonds, and only the per-base rule sees
it. (Two strands of different types, as in a DNA duplex given two bond
types, never meet either rule across strands.)

A pairing that would break a rule can be made by the reaction itself, in
its own two output states, which `cell/1` checks at compile time, or by a
partner fix-up: a base joining a pair site can make its old neighbour's
base point in and out the same way. The runtime legality check rejects
that event, so the rules hold everywhere.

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
 on