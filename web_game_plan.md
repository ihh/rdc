# Web game plan

Where the worlds, rules and agents live once they leave one machine, and
the two forms of networked play, written down now so that the language and
runtime stay compatible with them (`rate_unification_plan.md` for the
server and terminal model they rest on). Neither form of networked play is
being built yet.

## Principles

- The network server is a store, never a simulator: it holds rules,
  worlds, moves and checkpoints, certifies moves, and enforces roles and
  locks. It never simulates the board or runs agents. Clients do both.
- "Server" in the language (the world: board, reactions, clocks, world
  timers) is a role that every client plays, replicating the same
  calculation from the same inputs. "Terminal" is one participant: a person
  or an agent, with a cursor, meters, keys, tools and timers.
- Everything that changes the world is a **move** made by a terminal: a key
  pressed or released, a spray along a line over a time, a cursor placed or
  removed, a cell written, a pause or resume. Given the rules, the seed, the
  starting world and the move list, every client computes the same world,
  bit for bit.

## The store

The live viewer and compiler page is backed by a REST API over a page
store. Rules, world states, move logs and agents are stored. You can publish
your rules and others can then use them.

There are three roles: Owner, Maintainer, Visitor. Spray and play tools can
be subsetted to each. Owners alone can edit rules. Editing rules keeps world
state where possible (a cell whose state the new rules do not have takes the
default state, which is also every cell's starting state and must be
specified). Owners alone can pause a shared world.

Server cost is very light: authentication, CRUD with locks that time out,
permissions, popular worlds and rule sets, minimal social features (a friend
table, invitation tokens and links, message boards on each world moderated
by owners and maintainers, announcements), and a few scheduled functions
(on AWS, Lambda) to update the popularity tables. Classic social games
(Farmville, Frontierville) are good targets for this framework. The web API
is documented so that agents can build to it.

## Local play (now)

One program is the server and every terminal: the person's (if any) and the
agents' (up to the game's budget, `agents/2`). Terminals run their scripts
each tick in the order they were created, so a replay (seed plus move log)
is deterministic, apart from GPU reductions in agents' networks, which only
change which moves an agent makes, not what a move does.

## Asynchronous networked play (future)

One player at a time has the world.

1. **Check out:** a client takes a short-lived lock on the world, which a
   higher role can break. It downloads the latest committed state (and the
   rules).
2. **Play:** the client runs everything: the world, the person's terminal,
   and every agent terminal in the budget, on its own GPU or CPU. Other
   clients may watch through a light broadcast of its moves.
3. **Commit:** it posts the new state with the move log that produced it
   and a hash of each, and releases the lock. Commits are automatic.
4. **Undo:** each role can undo the commits of the roles beneath it. With the
   move log a reviewer can replay a commit before accepting or undoing it.

The store needs only CRUD, locks with timeouts, roles and the broadcast.

## Simultaneous networked play (future)

Several clients share a world in real time. The pattern is a move-certifying,
timestamping server with a periodic beacon and a chain of client-posted
checkpoints.

**Time.** World time is counted in integer ticks of fixed simulated length,
agreed per world. The server maps wall time to ticks while the world runs
and stops counting while it is paused. Ticks need 64 bits, and travel as
strings in JSON.

**Moves.** A client sends "terminal U makes move X at tick T", authenticated
as U. The server answers with a rejection (the role does not allow it; T is
too far in the past) or a certificate: move number n (monotonic per world),
tick T′ (T, or the current tick if T was in the future), and X. Moves are
totally ordered by (tick, move number), so two moves at one tick need no
timestamp adjustment. Certificates are broadcast to every client, which can
tell from the move numbers whether it missed one, and can fetch any range of
certified moves. A move that lasts (a held key, a spray over a time) is a
start move and an end move, or one move with a duration.

**What the server can and cannot check.** It checks identity, role, tick and
order, and whether the world is paused (rule edits are allowed only while
the owner has paused it). It cannot check anything that depends on the
world's state, since it never simulates and cursors move inside the
simulation (`swap`): whether a spawn or placement would land on an occupied
cell, or whether a cell satisfies a request's condition. Those checks are
part of the world's law instead. A request (spawn, write, spray, key
change) may carry a condition on the cell it concerns, as a conditional
update does in a database; every client evaluates the condition, and the
cursor rule, when it applies the certified move, the same way at the same
tick, and applies the move only if they hold. The requesting terminal
learns the outcome from its own simulation, at once if it predicted it.

**Clients.** Each client simulates the world predictively: its own moves at
the tick it asked for, other terminals assumed idle until their moves
arrive. When a certificate contradicts its prediction (a move it had not
seen, or its own move at a different tick) it rewinds to a snapshot before
that tick and re-simulates. Snapshots are taken every so many ticks; the
late window (how far in the past a move may be dated) bounds how far a
client ever rewinds.

**Beacons and checkpoints.** The server broadcasts a beacon every few
seconds (current tick, latest move number), so clients stay in step.
Checkpoints cover fixed, half-open windows of ticks and are posted only
after a settlement delay, once every move in the window is certified.
Clients post the world state at the end of a window with the hash of the
window's move list and the hash of the previous checkpoint, forming a
chain. The state everyone agrees on is the one most clients posted; a
higher role's checkpoint overrules lower ones (the owner's say is final).

**Terminal scripts and agents.** World timers run on every client, as part
of the replicated world. A terminal's timers run only on the client that
hosts the terminal, and their effects (a write, a placement) reach the
others as that terminal's moves. Clients offer to host agent terminals, up
to the game's budget per client and fewer if their GPU is weak or absent;
an agent's key changes (only changes, never repeated states) are certified
moves like a person's, so GPU nondeterminism never splits the replicas.
When a client disconnects, or stays silent past a timeout, its terminals'
cursors are removed, and their cells go idle and behave by their idle
rates.

**Ending and restarting.** A terminal's `finish/1` ends its own session; a
world timer's ends the world for everyone, and only an owner or maintainer
can restart it. Death is final for a character: a person whose cursor is
removed chooses a character and spawns again.

**Spectators.** Before it has a cursor, a terminal sees the whole board or
nothing, as the world says (`spectators/1`, whole board by default). Since
every client simulates the whole board, fog of war is presentation, not
security.

**Authentication.** Standard: each request carries a signed token
identifying the terminal's owner, and terminals are bound to clients.

**Serverless.** The certifier fits AWS Lambda with API Gateway WebSockets
and DynamoDB (a sequence counter per world, a move table keyed by world and
move number, a checkpoint table), at the cost of some latency.

### Hosted by the lock holder: simultaneous play on a CRUD store

The two modes combine. A player checks the world out as in asynchronous
play, and their own device then runs the beacon and timestamping service
for the others while the lock lasts. The server's load stays at the
asynchronous mode's level: authentication, CRUD with locks, roles, and the
commit, undo and boot that go with them. Moves never pass through it.

* **Authority.** The lock holder already has full authority over the world
  until it commits, so stamping everyone's moves on their device adds no
  trust that the asynchronous mode does not already give it. The holder
  could favour itself, but it could equally commit any board. The same
  remedies apply to both: a higher role can boot the holder or undo its
  commits, and the stamped move log lets anyone replay and check a
  session.
* **Transport.** Other clients connect to the holder directly, for
  instance over WebRTC data channels. The short signalling exchange that
  sets those connections up can go through the CRUD store by brief
  polling (offers and answers kept as records on the world). Most networks
  connect directly with free STUN servers. A minority need a TURN relay,
  which is the one part of this design that costs bandwidth.
* **Lifetime.** The session lives on the holder's device: if it sleeps or
  drops, the simultaneous session ends. Periodic automatic commits and the
  lock's timeout bound what is lost, and the store can hand the lock (and
  so the hosting) to another player.
* **Fairness.** Times are measured against the holder's clock, so the
  holder plays with no latency and the others with their round-trip time:
  the arrangement of a game hosted on one player's machine, fine for
  casual play. A session that needs neutral timing uses the hosted
  certifier above.
* **Same protocol.** Everything in this section about ticks, beacons,
  checkpoints, move numbers and rollback applies unchanged; only the
  certifier's location changes, from a server to the lock holder's device,
  and its checkpoints become the holder's commits.

### From sokoscript

`~/sokoscript` (`lambda/boards.js`, `docs/architecture.md`) is an unfinished
prototype of the same idea for a different simulator: a Lambda certifier
with DynamoDB, WebSocket fan-out, integer ticks (2^32 a second, BigInt),
moves accepted within 100 ms before to 250 ms after the server's clock and
nudged by one tick on a collision, and checkpoint blocks over 600 s windows
posted 10 s after the window closes, each carrying the hash of its move
list and of the previous block, chosen by the number of claimants. Worth
keeping: fixed checkpoint windows with a settlement delay; hashing the
move list as well as the state; a total order with no ties; preconditions
on writes. What it lacks and this plan adds: move numbers and missed-update
detection, beacons, rejection by role, prediction with rollback, pause
(its board time is wall time), moves that last, the owner's authority, and
agent hosting. Its pitfalls to avoid: a rejected event that ends a time
slice and a random generator rewound by reference made its trajectories
depend on how evolution was sliced; inclusive window bounds put boundary
moves in two blocks; it hashes with MD5.

## Sharing rules and worlds (future)

Players publish rule modules and worlds, and build on one another's. The
sandbox (`viewer/sandbox.html`, `models/sandbox/`) is a small local version:
modules declare what they need, the page closes the set, saved worlds keep
the state each code stands for, and the last build is cached.

**Rules compose by addition.** A model's law is a sum of rates over its
clauses, so the union of two rule sets adds their generators, and the sum
is always a well-defined process. Two modules never contradict each other;
their rates add. Running someone else's rules is also safe: rules have no
side effects, compile-time enumeration runs under step limits, and tables
under budgets that fail with an error.

**Modules form a Merkle DAG.** A module's identity is the hash of its
canonical source together with the identities of the modules it needs, so
an identity fixes everything the module depends on, and a change anywhere
below it is a new node. The space of possible modules is unbounded; the
published ones are a finite part of it. A world uses a set of modules closed
under "needs" (a down-closed subgraph), and is identified by that set, its
grid and its seed.

- **Versions** are nodes: editing a module publishes a new identity and
  leaves the old one in place, so a world keeps running on the versions it
  was made with. A fork is a new node with the same ancestors.
- **Player namespaces** give names to identities: `player/module` is a
  mutable pointer to a hash (like a Git branch), owned by that player and
  moved only by them. A world refers to hashes, never to names, so moving
  a name cannot change a world; a world that wants the newest version asks
  for it.
- **Canonical representation.** The hash is taken over the clauses as
  terms, not over the text: read, with variables numbered in order of
  appearance and layout and comments dropped. Clause order is kept, since
  the first answer decides `color/2`, `key_latch/2` and other single-valued
  predicates. A module's declared needs are part of what is hashed, as
  identities. The compiler's version is not part of a module's identity,
  but it is part of a build's.
- **State namespaces.** Each module's states are qualified by its
  identity, so two modules may both define `ball`. Only an agreed core
  (empty, wall, the player) is shared, itself a module that the others
  need. A module controls `cell/1` legality only within its own namespace,
  so one module cannot make another's states illegal.
- **Extension points.** A predicate that other modules add clauses to
  (`core_thing/1`, `poly_kind/1` in the sandbox) changes how rules already
  in the world behave: photons bounce off something new. That is intended,
  and such a predicate is a published interface: a module of its own,
  which both its users and its contributors need.
- **Grids are stored by state, not code.** Codes change whenever the
  module set changes (the sandbox's saves already handle this: each save
  keeps the state each code stands for). A cell whose state the new set
  lacks takes the default state.
- **Builds are cached** under the hash of the sorted module identities and
  the compiler's version, in the store and in the browser, so a popular
  combination compiles once and then loads in well under a second. Compile
  cost grows with the number of distinct state shapes in the union (the
  sandbox's merge time rose steeply past 16), which a shared catalogue
  will have to watch.

What consistency does not cover is taste: a module whose rules erase
everything is well-defined. That is for curation (roles, popularity,
moderation in the store), not proof.

**Every world carries a cost estimate**, in three layers, so that the
store can label it, a lock holder's device can be checked before it takes
the lock, agents' budgets can be set, and a combination of modules has a
predicted cost before anyone runs it.

1. *Worst case.* The uniformized kernel's attempts are a Poisson process
   at |Λ|·k·M per unit of simulated time, each costing at most the
   certified τ_max instructions, so at the world's fixed tick length the
   compute per tick is bounded in expectation, with Poisson tails. The
   runtime moves to another kernel only when its certified estimate is 1.5
   times cheaper, so the bound carries over, as far as the certificates
   match measured costs. Site reactions and clocks add their own certified
   bounds; rates that read key indicators count them at 1, as the thinning
   does.
2. *Expected.* The event rate is the sum over neighbouring pairs of
   q(a, b): N·k·Σ p_a p_b q(a, b) in mean field, or with neighbour
   correlations from the pair approximation, which matters for anything
   that clusters (liquids, polymers). Run forward from the world's own
   grid (`rdmf`), it gives a cost curve over time rather than one number,
   and each kernel's cost along it is its rate times its certified cost
   per attempt or event (the runtime's `kernelCosts()` does the same with
   a measured event rate). Costs move a lot during a run: on
   `cavern_tiny` the ratio between kernels went from 40 at the start to
   1.8 a few time units later.
3. *Measured.* A published world records what its runs cost, which
   catches what the estimates miss: structure mean field cannot see, and
   how hard players push their keys.

## Peer-to-peer content (future)

Most of what the store holds can travel between peers, because it is
addressed by content. A blob named by its own hash is self-certifying: an
untrusted peer may serve it, and the receiver checks it by hashing what
arrives. That covers module sources and their dependency DAG, saved worlds
and grids, move logs and checkpoints, and trained pets' weights (the
largest blobs, which gain most). In browsers this is WebRTC data channels,
in the manner of WebTorrent, with the store kept as a fallback seed so that
content stays available when no peer has it.

What stays central is what changes or needs one arbiter:

- **Signalling and relays.** WebRTC needs a server to introduce peers, STUN,
  and TURN relays for peers behind strict NATs; TURN is the one real
  bandwidth cost.
- **Names.** `player/module` is a mutable pointer to a hash. A signature by
  the player's key proves who set it, not that it is the newest: a peer
  could replay an old signed pointer. Freshness needs a sequence number
  checked against an authority, which the store provides cheaply, as Git
  hosts do for branches.
- **The hosting lock.** Who runs a shared world needs one arbiter. Live play
  can be peer-to-peer around it: the lock holder relays moves to the other
  players over WebRTC, and the store grants the lock and keeps checkpoints.
- **Curation.** The index, popularity, moderation and a blocklist of hashes.
  Takedown is weaker once content is spread among peers; a curated index
  still decides what people find.

Two properties of rdc help. Determinism makes auditing cheap: a checkpoint
names its predecessor, its move list and the hash of the resulting state,
so any peer can replay from a trusted checkpoint and compare, and a host
that reports a false outcome is caught by whoever replays it. Compiled
builds can be verified, at a price: the browser compiler produces the
native compiler's bytes, so a peer's WebAssembly for a module set can be
checked by compiling it again, but that takes 7 to 30 s, which defeats the
fetch. So builds come signed by the store's builder, spot-checked by
recompiling now and then, or peers exchange only sources and each compiles
its own. A WebAssembly module runs sandboxed in the browser either way: a
bad build can misbehave, not escape, and a replay that disagrees exposes
it.

Peers see one another's IP addresses, so peer-to-peer sharing is opt-in, or
among friends. Phones, on battery and metered data, mostly download; desktops
and the store do most of the serving.

## Pets: one interface for every agent (future)

The system taking shape is a gym that runs on phones: players train
virtual pets in shared worlds whose entities are told apart by how they
behave more than by how they look. A pet is an agent terminal, playing by
the same rules and keys as a person. For pets to move between worlds, and
between owners, a network's shape must not depend on the world. So every
agent has one fixed interface, and each world binds a subset of it; the
rest is masked.

**Actions: one fixed set of keys,** in a fixed order:

- the four cursor keys;
- typewriter keys: a to z, 0 to 9, space and enter (38);
- four tool slots. Which kind of tool goes in which slot is left to
  convention, as it develops.

That is 46 logits. A world's keys map onto them by their browser codes
(`key_code/2`): arrows to the cursor keys, single characters and space and
enter to the typewriter keys, and a game's tools to slots by a declaration
(say `tool_slot(N, Tool)`). A key outside the set is a compile error for a
world that offers itself to agents. The logits of keys the world does not
bind are masked out before sampling, and in training, so a pet never
presses a key that does nothing and learns nothing from one.

**Observation: one maximum frame.** The cell input is a fixed square, the
largest view any world gives an agent (say radius 7, 15 by 15 cells, at the
patch size of the atlas, 4 pixels), each cell its rendered tile and the
visible and remembered flags. A world whose view is smaller fills the rest
with zeros, which the visible flag already reads as unseen; a larger view
is cropped to the frame, centred on the cursor. The side vector has fixed
slots too: a maximum number of meters and of drive features, each with a
mask bit, meters matched to slots by name (a convention, like tools).

**Agents choose their own size within it.** A small network crops the
frame to its own radius, and a large one pads it, so the frame is the
exchange format and not a constraint on architecture. The interface
signature then depends only on the frame, the patch size and the version of
the key layout, and every pet fits every world that offers itself to
agents, needing only fine-tuning for what it has not seen.

**Memory.** If entities are told apart by behaviour, a pet must see them
over time. Today's networks (convolutions and dense layers) see one frame
per decision, and the remembered flag marks only cells seen before. Frames
stacked over the last few decisions, or a small recurrent layer, would let
a pet learn what a thing does, not only what it looks like.

The planned form is a convolutional state space model, built from a
selective SSM ([selectssm](https://github.com/ihh/selectssm): Mamba in JAX
and in Rust with a WebGPU backend, sharing golden test vectors). The
convolutional encoder makes a feature map of each frame; a causal
`SelectiveSSM` runs over time at every cell of the map, the cells as the
batch with parameters shared; and before each step the state map is
shifted by the cursor's own move, which the game knows exactly, so the
memory stays aligned with the view as the pet moves. Acting needs only the
one-step recurrence, at a cost per decision that does not grow with
history; training uses the chunked scan, each chunk starting from a stored
state with a few steps of warm-up. The complex-SSM option (data-dependent
rotation) suits behaviour with cycles and phases, which a real diagonal
SSM tracks poorly. The layer would be ported to the trainer's network code
(`runtime/rd_nn_ref.mjs` and its WebGPU kernels, with the Prolog reference
`lib/rd_learn_ref.pl`) and checked against selectssm's fixtures, JAX the
oracle; building the Rust to WASM is the alternative. The SSM state becomes
part of a pet's saved state and of a world's snapshot.

Selective SSMs across agents rather than across time (arXiv:2410.19382,
Multi-Agent Mamba) scale linearly with the number of agents, where
attention scales quadratically: one way for many pets in a world to
condition on each other.

## What the runtime must guarantee now

So that both forms stay possible without a redesign:

1. **Determinism.** The same rules, seed, starting world and move list give
   the same world bit for bit, on every browser. All randomness comes from
   seeded generators, none from `Math.random`; the game layer's random waits
   use arithmetic that is the same on every engine, not `Math.log`, whose
   results the JavaScript standard leaves to the engine (done:
   `runtime/rd_detmath.mjs`, a logarithm and exponential from exactly rounded
   operations, used by the triggers' gamma clocks).
2. **Fixed slicing.** Simulation advances in ticks of fixed simulated
   length, sliced at the same ticks on every client, with moves applied at
   tick boundaries. (The game layer does this already: tick k runs the world
   to t0 + (k + 1) dt whatever the frame rate. The tick length must be fixed
   per world, so the viewer's pace control is a local, solo setting.) (The kernels' waits are memoryless, so the law does not
   depend on slicing, but a sample path from a given generator can.)
3. **Every input is a move.** Key changes, sprays, placements, writes,
   pauses, logged with tick, terminal and move number: the replay log, made
   complete.
4. **Snapshots.** The whole replicated state (board, kernel and generator
   state, cells' clocks, world timers, cursors) can be saved and restored,
   for rewinds and checkpoints, and hashed canonically.
   (Not started; for when this plan is taken up. Proposed form: one JSON
   document with the game layer's state, namely the world's and each
   terminal's memory (already JSON terms), stock meters, terminals'
   cursors, keys, latches, remembered cells and timers, world timers, the
   tick, pending messages and sprays, and the two generators' states; the
   grid and the kernel's state (its generator, clock times and event tree,
   cursor map) as base64 blobs inside it; a canonical form of the document
   for the hash. The board stays binary: one code per site, not a term.)
5. **World-state rules in the law.** Cursor clashes and write preconditions
   are decided by the replicated world, not by a server.
