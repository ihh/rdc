# Running the simulation on the GPU

On hold (2026-11-25): interesting, but lower priority than the agents; the
measurements and both optimizations (CPU threads, GPU) wait.

An investigation (2026-11-25), not implemented. `wgpu_plan.md` put this on
hold as an alternative use of the GPU ("art worlds"); this note asks whether
it can be done without giving up what the compiler guarantees, what it
would take, and whether WebGPU is worth it (mostly not: see "Is WebGPU a
win?"; the same exact scheme on CPU threads looks better).

## The constraint

Every kernel samples one law, the continuous-time Markov chain of spec
section 3, exactly (up to the declared, bounded perturbations of section 4).
A GPU engine must too, or declare itself an approximation. Updating
disjoint neighbourhoods in parallel is the right instinct, but which
neighbourhoods, and when, decides whether the law survives.

## Why the obvious schemes fail

- Many uniformized attempts at once. The uniformized kernel draws bonds one
  after another; their order is part of the law. Attempts on overlapping
  bonds, run together, become simultaneous, which the chain never does.
- Sublattice (checkerboard) updates. Colour the lattice so that same-colour
  sites share no bond, and update one colour at a time in short windows.
  Within a window the colours take turns rather than interleaving in time,
  so the result is a time-discretized approximation, with an error that
  shrinks with the window (the semirigorous synchronous sublattice method of
  Shim and Amar 2005 bounds it). Useful, but not exact.

## An exact scheme: local minima of per-site event times

The clocked kernel already keeps a next event time per site. Fire, in
parallel, every site whose next event time is the smallest among all sites
within its conflict radius (Lubachevsky 1987 gives this rule for
asynchronous cellular arrays). Such events do not touch each other's sites
or inputs, so they commute, and no earlier event can affect them: running
them together gives the same result as running every event in time order,
one at a time. Repeat the pass until the target time.

The conflict radius is 2 for pair reactions. An event initiated at i reads
and may write i and its partner j, a neighbour; two events conflict when
their bonds share a site, which needs their initiators within distance 2.
Site reactions (tally/2) read the neighbours of the site they write, so
radius 2 also covers a site event against a pair event or another site
event. The ball of radius 2 has 13 sites on the von Neumann lattice and 25
on Moore.

Everything the clocked law needs is local:

- per-site gamma clocks, renewed after a site's own attempt and when its
  state changes (spec section 3);
- thinning against the per-state bound, with the outcome drawn from the
  site's row;
- time-dependent rates, by thinning at the event time.

Parallelism: with independent next times, a site is a local minimum of its
ball with probability about 1/13 (von Neumann) or 1/25 (Moore). A pass over
a million sites fires about 77,000 events on von Neumann, each needing the
13 times of its ball (one pass of reads, best tiled through workgroup
memory), then the event itself and fresh times for the sites it changed.
How many events a second that gives on browser GPUs has to be measured; the
CPU kernels manage about 40 million uniformized attempts a second, so the
GPU pays where boards are large (512 x 512 and up).

## Testing it exactly

Events that commute may run in any order, so with random numbers drawn per
site and per event (a counter-based generator keyed by site and event
count, Philox or similar) the parallel engine and a sequential engine that
processes events strictly in time order produce the same sample path, bit
for bit, apart from rounding. That is a stronger check than the statistical
comparisons the CPU kernels have: a CPU reference of the scheme with
per-site streams, then the GPU kernel against it on small boards, path for
path.

## What it would take

- Code generation. WGSL kernels from the same intermediate tables the
  WebAssembly kernels use: dispatch on state fields, row lookup, outcome
  walk. The compiler's tables carry over; the instruction emission is new.
- No 64-bit integers in WGSL. States wider than 32 bits need two-word
  arithmetic for masks and shifts; a first version can take models with at
  most 32 state bits (cavern_large needs 19).
- No f64 in WGSL. Event times and rates in f32 lose precision: times would
  be kept relative to a periodically advanced epoch, and outcome thresholds
  quantized at 2^-24 rather than the CPU's 2^-32, a perturbation spec
  section 4 would have to declare (or emulate f64 at a cost).
- No floating-point atomics. Gain counters become scaled integer atomics;
  cursor moves, atomic slot updates.
- Callbacks (reactions whose rest runs in Prolog) need the run to stop at
  the event, which a parallel pass cannot do cheaply; modules with them stay
  on the CPU kernels at first.
- Spikes (synchronous site reactions) are one data-parallel pass, the
  easiest part.
- The game layer edits between slices. Triggers that read the board need it
  on the CPU each tick: a readback (256 KiB for a 256 x 256 board of 32-bit
  states), or a list of changed cells kept by the kernel.
- Painting and other edits write the GPU buffer and give the edited sites
  fresh times, as the CPU event kernels do.
- The GPU is shared: a game that trains or runs learned agents on the GPU
  competes with a GPU simulation. The plan's owner setting (fast
  simulation for art worlds, agents for agent worlds) stays the right
  choice.

## Is WebGPU a win?

Probably not, for the simulation. The exact scheme is sound, but browser
GPUs are a poor fit for it:

- Most of each pass is wasted. Only about one site in 13 (von Neumann) or
  25 (Moore) fires per pass, yet every pass touches every site, idle regions
  as much as busy ones. The CPU direct kernel skips idle sites entirely,
  which is where it wins on sparse boards.
- WGSL's limits each cost something: 32-bit states (or slower two-word
  arithmetic), f32 times and probabilities (a precision loss the spec would
  have to declare), no float atomics, and tens of microseconds of overhead
  per dispatch, over hundreds of passes per time unit.
- Readback is asynchronous. The game layer edits the board between slices
  every tick, and mapAsync cannot be waited for synchronously, so each tick
  would wait on a GPU round trip or run a frame behind.
- Most players have integrated GPUs, whose memory bandwidth is close to the
  CPU's, so a bandwidth-bound scan gains little.
- A rough estimate with workgroup tiling: a few hundred million events a
  second in principle on a million-cell board, perhaps tens of millions in
  practice; the same order as one CPU core's 40 million uniformized
  attempts a second, and only for large, busy boards on a good GPU.

Where the GPU does win: spikes (synchronous site reactions), one
data-parallel pass with no conflicts and no wasted work; and very large,
dense worlds on a discrete GPU.

The same scheme runs on CPU threads. The local-minimum rule is exact for
any number of workers. WebAssembly threads over a SharedArrayBuffer keep
u64 and f64 (no new perturbation for the spec), give the game layer
synchronous access to the board, and reuse the code generator (the same
WebAssembly, a different scheduler); around 4 to 6 times faster on an
8-core machine if the parallelism holds. Better still, partition the board
into strips, one per thread, each running the ordinary event-driven kernel
inside its strip and coordinating only at the strip edges by the
local-minimum rule, so idle regions stay free. The page needs cross-origin
isolation (COOP and COEP headers) for SharedArrayBuffer.

The GPU's natural job here is the agents: convolutions and dense layers of
policy-value networks, batched over many agents, are what GPUs do best,
with none of the problems above. That keeps `wgpu_plan.md`'s framing: the
GPU for agents, simulation speed from the CPU.

## Recommendation

1. A CPU reference of the local-minimum scheme with per-site random
   streams, checked statistically against the existing kernels, and
   measuring the parallelism actually available per pass on the bundled
   models. Its numbers decide the rest.
2. CPU threads: the scheme over WebAssembly threads, best as strips each
   running the event-driven kernel, checked path for path against the
   reference.
3. The GPU only where it clearly pays, if the measurements support it:
   spikes, and very large dense worlds. A WGSL kernel would start with
   constant-rate pair models of at most 32 state bits, checked path for
   path against the reference.

Small game boards (64 x 64 and under) stay on one CPU thread, where they are
already fast.

## References

- B. D. Lubachevsky (1987). Efficient parallel simulations of asynchronous
  cellular arrays. Complex Systems 1(6), 1099-1123; corrected version,
  arXiv:cs/0502039 (2005).
- Y. Shim and J. G. Amar (2005). Semirigorous synchronous sublattice
  algorithm for parallel kinetic Monte Carlo simulations of thin film
  growth. Physical Review B 71, 125432 (preprint arXiv:cond-mat/0406379;
  one later paper cites it as 115436, so check the article number against
  the APS record before citing it elsewhere).
