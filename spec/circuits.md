# Circuits from polymers

A Moore world in which bonded chains (`bond_dir/4`) carry pseudo-digital
signals: wires, fan-outs, gates, transistor-like switches, switches and
lamps, assembled into a half adder, an SR latch, a ring oscillator, XOR from
four NANDs, a perceptron, a trainable perceptron and a feedforward net of
three perceptrons. The files:

- `models/lib/circuit_elements.pl`: the elements and their reactions (no
  game layer), compilable on its own, kept under `models/lib/` as a library
  so that the browser-compiler check does not compile it a second time;
- `models/circuits/circuits.pl`: the demonstration board, laid out by
  `begin/0`, with an engineer who flips switches and three painting tools;
  it is in the viewer catalogue ("Circuits");
- `tests/test_circuits.mjs`: the logic, the timing and the learning
  (`make test` runs it on `out/circuits`).

## The signal

A signal is a level held in each cell of a chain, 0 or 1. Every element is a
monomer with ports: an out port points at the next cell downstream, and that
cell's in port points back. One reaction moves every signal: the downstream
cell of a bond takes the value its upstream partner sends through the bond,
at rate `hop` (10 a second):

```prolog
w(I, O, L) + V => w(I, O, L) + V2 @ hop :- dir(D), passed(w(I, O, L), D, V, V2).
passed(U, D, V, V2) :- sends(U, D, X), is_opposite(Back, D), takes(V, Back, X, V2).
sends(w(_, D, L), D, L).
takes(w(B, O, L), B, V, w(B, O, V)) :- flip(L, V).
```

A wire cell that differs from its upstream partner is an edge, so rising
and falling edges travel downstream one hop at a time. They never travel
upstream, because only the downstream cell of a bond changes. `takes/4`
fires only when the value changes, so a settled circuit has no events at
all and the event-driven kernels spend nothing on it.

The reaction is written once for each kind of sender (wire, inverter,
fan-out, gate, transistor, switch, soma, bias, synapse). A single clause
with a variable source, `U + V => U + V2`, compiles, but the game layer's
table of states that read keys is keyed on the source state, and a variable
source keys it on every field of every alternative: the compiler rejected
it (`state_table_over_budget`, 5,047,266 entries).

## The elements

| element | state | ports | sends |
|---|---|---|---|
| wire | `w(In, Out, L)` | any direction or null | L |
| inverter | `inv(In, Out, L)` | any direction | 1 - L |
| fan-out | `fan(In, A, B, L)` | any direction, A on pair w, B on x | L on both |
| gate | `gate(Op, A, B, Out, LA, LB)` | orthogonal | Op(LA, LB) |
| transistor | `tr(Kind, In, Ctl, Out, S, C)` | orthogonal, Ctl on pair c | nmos: S and C; pmos: S and not C |
| switch | `switch(Out, L)` | any direction | L |
| lamp | `lamp(In, L)` | any direction | (a sink; `light/3` while L = 1) |
| bias | `bias(Out, B)` | orthogonal | B on the sum bus |
| synapse | `syn(In, X, Out, W, XL, S, E)` | a straight piece of bus, X at right angles | S + W XL on the bus |
| soma | `soma(In, Out, S)` | orthogonal | 1 if S >= 0, else 0 |
| trainable soma | `tsoma(In, T, Out, S, TL)` | orthogonal | as soma; takes a target TL |

Op is one of nand, and, or, nor, xor, xnor. Each gate, inverter and
transistor holds its inputs (one hop to take each) and its output is a
function of what it holds, so an element costs one hop of delay. The
transistor is a pass gate with a pull-down: the signal passes while the
control opens it, and the output is low otherwise.

Port pairs only name the ports for drawing (`bond_style/2`) and must be
distinct within one state: `w` is every element's main line, `x` a gate's
second input and a fan-out's second output, `c` a transistor's control and
`s` the sum bus. Since the circuit does not move, nothing uses `carry/2`,
and the bond's mutuality is the layout's job; the test checks it on the
whole board.

Wires bend in all 8 directions, so two wires cross where one takes a
diagonal step across the other's diagonal step, as in the half adder (A's
wire to the AND and B's wire to the XOR) and the latch (the two feedback
wires). Gates, transistors and the perceptron's cells keep their ports
orthogonal, which keeps their state counts down: a gate with three distinct
orthogonal ports has 24 port layouts, against 336 with any directions.

Levels and partial sums move by two separate families of rules (`sends/3`
with `takes/4`, and `sends_sum/3` with `takes_sum/4`). With one family a
gate could send into a synapse's sum port, which no layout uses; with one
family (and a change test on sums, which keys each case on both sums) the
tables took 1,523,872 bytes, and split, 343,208.

## The board and the game layer

`begin/0` lays the board from two kinds of facts: `part(X, Y, State)`
places an element with its ports written as compass names, and `run(X, Y,
Moves)` lays a wire from the element at (X, Y) along a list of compass
steps, each cell a wire whose in port points back along the step that
reached it and whose out port points along the next step. Parts are written
after runs, so the ring's inverters replace the wire under them.

The engineer, `eng(F)`, walks the empty cells with the arrows (turning to
face anything in the way) and flips the switch it faces with space (one
flip a press, `key_repeat(space, inf, inf)`). The painting tools `flip`
(a switch), `raise` and `lower` (a synapse's weight or a bias) act on one
cell a click. Gates are drawn with game-icons.net's logic-gate art turned
to face their output; lamps glow (`light/3`, radius 2).

## Timing

A wire of n hops delays an edge by the sum of n exponential waits, a
Gamma(n, 1/hop) time: mean n/10 s, coefficient of variation 1/sqrt(n). The
circuit is pseudo-digital in that sense: levels are exact, times are
random, and a design is correct when it is correct for every order of
arrival, or when its time margins are wide against that spread.

Consequences the test measures:

- **Pulses shorter than the spread are swallowed.** A falling edge sent
  behind a rising one moves at the same rate, and the gap between them is a
  symmetric random walk; when it reaches 0 the pulse is gone. Down 30 hops,
  8% of 0.1 s pulses reached the lamp, 43% of 0.5 s pulses and 97% of 2 s
  pulses (60 each).
- **A ring with an odd number of inversions never stops.** The number of
  bonds whose two ends disagree (counting an inverter's inversion) changes
  by 0 or 2 at each event, so with three inverters it stays odd and at
  least 1. The start puts three edges on the ring; they meet and cancel to
  one, which then circles with a period of 2 x 20 hops, 4 s.
- **An even loop settles.** The SR latch at its symmetric start (both
  inputs high, every level 0) carries two edges round its loop, which meet
  and cancel after a random time.
- **Hazards.** Switching both inputs of an XOR at once between (0, 0) and
  (1, 1) should leave the output low, but whichever input arrives first
  opens a window in which it rises.

## Measurements

From `tests/test_circuits.mjs` (seeded, so the numbers repeat):

| what | measured | expected |
|---|---|---|
| delay line, 30 hops, 200 edges | 2.95 s, sd 0.45 s | 3.00 s, sd 0.55 s |
| the same, 400 edges on each of 4 fresh boards | sd 0.49, 0.59, 0.55, 0.56 s | 0.55 s |
| ring oscillator period, after 100 s | 4.16 s (half period sd 0.48 s, 143 half periods) | 4 s (0.45 s) |
| SR latch settling from the symmetric start | 0.1 to 5.4 s, median 1.3 s (12 seeds) | |
| XOR lamp flashes on simultaneous switching | four NANDs 34 in 60, single gate 30 in 60 | |
| net of three perceptrons, x1 to the lamp (x2 high) | median 2.77 s (1.62 to 4.12) | 28 hops through h2, 2.8 s |

The compiled model: 6,903 legal states (38,555 codes in 21 bits, since a
port is always a field of its own), 532 cases, 398,568 table bytes, about
60 s to compile natively. On the 40 x 40 board, 300 simulated seconds take
2.5 s of wall time (62 M attempts a second, on the event-driven kernel the
runtime chose). Of the states, 4,080 are
synapses and 816 trainable somas: the perceptron costs more states than
every logic element together.

## Compiler limits met

- A reaction whose source is a variable makes the game layer's per-state
  key table enumerate whole states (above). Writing the clause once per
  sender kind avoids it; the README's advice for Pipeline is the same.
- A port field is always its own field, so `cell/1` rules that tie ports
  together (distinct ports, a straight bus) leave forbidden codes in the
  type: 38,555 codes for 6,903 states. The tables skip rows whose inputs
  are illegal, so this costs code space, not table bytes.
- A pair reaction sees two cells, so a gate must hold its inputs; there is
  no reading the upstream cells of both inputs at once. `update_hood/6`
  could read all of a gate's neighbors, but it tabulates |S|^9 rows on the
  Moore world, far past its limit of 2^20.
- `begin/0` is compiled into `model.json` (a program for the game layer's
  interpreter), and the game runs that program, so an edit to the layout
  shows only after the model is recompiled, even though the test loads the
  Prolog source as well.
- The browser compiler's instance keeps the memory of every model it has
  compiled, and `tests/test_web_compiler.mjs --all` compiles a quarter of
  the models in each instance. With the elements as a model of their own
  and `circuits.pl` both in that list, a batch holding one of them and
  `pipeline.pl` ran out of stack on the next small model, with 4 batches
  and with 5. With the elements under `models/lib/` (included, not
  compiled alone) the check passes in its 4 batches. The board compiles in
  about 74 s in the browser build.
- The bond tables index a state's ports by pair and end, one port each,
  so a gate's second input is pair x and a transistor's control pair c.
  Nothing in the compiler checks that the pairs of a bond's two ends agree unless a
  reaction carries or releases it, which these circuits never do.

## Perceptrons and neural nets

### (1) A minimal perceptron (built)

Three synapses on a sum bus: the bias cell sends B; each synapse holds the
partial sum S from upstream and its input bit XL (taken from an ordinary
wire on port x), and sends S + W XL downstream; the soma holds the final
sum and sends 1 if it is at least 0. The partial sum is a level with 17
values (-8 to 8, clamped; with weights -2 to 2 and three inputs the
clamp never acts unless the bias is large), and it moves like a bit: a
cell takes the upstream value when it differs. The sum is computed by
dataflow, asynchronously, and every change of an input or a weight
ripples down the bus.

On the board it starts as majority (weights 1, 1, 1, bias -2). The test
also sets it, with the painting tools, to three-way AND, three-way OR,
x1 and not x2, NOR, and x1 or (x2 and x3), and checks all 8 input patterns
of each.

### (2) A minimal feedforward net (built, fixed weights)

A net is perceptrons whose somas feed other perceptrons' synapses. With
step activations everything needed already exists: fan-outs copy each
input to every hidden unit, wires (crossing on diagonals) carry the hidden
bits to the next layer's synapses. The board has XOR as OR and NAND in the
hidden layer and AND at the output, and the test checks its truth table.
What grows is layout: n inputs to m hidden units take n m synapses, n
fan-out trees of m leaves and up to n m crossings, all of which must be
placed by hand (or by a router in `begin/0`). Wider sums cost states:
the sum's range multiplies the synapse states, and a bus of k synapses
with weights up to w needs a range of about k w.

### (3) Training

The perceptron rule, w := w + eta (t - y) x, is built for the single
perceptron (`tsoma`, and the error field E of `syn`):

- **Target and error.** The trainable soma takes a target bit on a third
  port. While its output differs from the target it hands the error t - y
  (+1 or -1) to the last synapse, at rate `teach`.
- **Credit assignment along the bus.** A synapse holding an error token
  applies it to its weight if its input is high (clamped to -2..2), and
  passes the token upstream in the same event, to a synapse holding none;
  the bias takes it as a weight whose input is always high. The bus thus
  carries sums downstream and errors upstream. One token is in flight per
  perceptron at a time, because a synapse accepts a token only when it
  holds none.
- **Learning rate as a rate.** Each weight step is one unit, so eta is not
  a step size but how often the soma teaches while it is wrong: `teach`
  against the time a pattern is shown. With rate 1 a wrong pattern shown
  for 3 s gets about three corrections, which overshoots; with rate 0.3
  learning is slow and noisy. Rate 0.5 learned every linearly separable
  task tried (5 seeds each) in at most 27 epochs; rate 1 failed one NAND
  run in 40 epochs and rate 0.3 one AND run.
- **Stale comparisons.** After the inputs or a weight change, the soma
  compares a sum that has not settled with the target, and may teach on
  it. This is the reaction model's version of a race, and it is what makes
  learning noisy: the cure is to keep `teach` small against `hop` divided
  by the bus length.

Results (the test is the teacher: each epoch shows the 8 patterns in a
random order for 3 s each, with the target on its switch; learned means an
epoch in which the output matched every target and no weight changed):

| task | epochs to learn (4 seeds) |
|---|---|
| OR | 5, 4, 6, 4 |
| AND (three-way) | 14, 12, 16, 13 |
| majority | 18, 13, 6, 11 |
| x1 and not x2 | 4, 4, 21, 17 |
| NAND(x1, x2) | 3, 23, 6, 10 |
| XOR(x1, x2) | never in 40 (2 seeds) |

XOR is not linearly separable, and its weights keep moving, as the
perceptron convergence theorem predicts.

What the reaction model makes easy and hard, for going further:

- **Weights as states** are easy and exact while they are few: a weight
  field multiplies the synapse's states (5 values here; 4,080 synapse
  states in all). **Weights as counts** (a weight made of how many
  monomers of a kind sit in a cell's neighborhood, read by `tally/2`)
  would make a weight graded and stochastic, but a tally only reaches a
  site reaction, which cannot write a neighbor or send a value downstream.
- **Accumulation** is the sum bus: exact, asynchronous, linear in the
  number of inputs, with a range fixed at compile time. A graded
  activation (a sigmoid) would be a soma whose firing rate, not level,
  depends on the sum: `fires/2` with a rate R = 1 / (1 + exp(-S)), as
  Ising's Glauber rule does; the output is then a random bit whose mean is
  the activation.
- **Thresholds** are a comparison in `sends/3`, which costs nothing.
- **Error signals in one layer** travel the bus backwards, as built.
  **Backpropagation through a hidden layer** needs each hidden unit to
  know its downstream weights and the output error, and a step activation
  has no derivative. Two routes fit the reaction model: (a) stochastic
  hidden units (the sigmoid-rate soma above) with a reward-modulated rule
  (each synapse keeps an eligibility bit, its input times its unit's last
  output, and a global reward token that sweeps the net applies the
  eligible changes), which needs only local state and one broadcast; or
  (b) a feedback-alignment rule that sends the output error down fixed
  random wires to the hidden units' buses, which needs one error port per
  hidden soma and keeps every update local. Either adds an error field to
  every synapse and a second bus per unit, so states grow by a factor of
  about 3 per hidden synapse.
- **The learning rate is a rate**, so annealing it is a time-dependent
  rate (`time_basis/3`) or a field the teacher lowers; a rate small
  against the settling time also removes the stale comparisons above.
- **The teacher** is outside the model here (the test, or a person
  flipping switches). A world timer (`happen/3`) could present patterns
  from a truth table kept in the world's memory, so the board would train
  itself in the viewer.
