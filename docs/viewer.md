# The front end: viewer, sandbox and trainer

Reference for the pages in `viewer/`. The [README](../README.md#the-front-end)
has a short guide. The trainer page is described in
[games.md](games.md#learned-agents).

## Viewer

`viewer/index.html` loads compiled modules from `viewer/models/` (built by
`make viewer`) and runs them on the main thread with a per-frame time budget.
It colors cells with the model's `color/2`, initializes from `init/2` (or
uniform legal states, or clumps), paints with a brush or a spray (cells
scattered in the disc at a set rate while the pointer is held; shift-click
picks a cell's state), decodes the state under the cursor, lists the
commonest colors, shows the kernel in use, and with "measure" checked swaps
in the profiling build and plots the live instruction histogram against the
certificate. Models with at most 24 states offer every state as a brush.
Speed is set in sweeps or in simulated time units per second; the forest-fire
model (`models/bench/fire.pl`) starts in time units, since its attempts stand
for very different spans of time under different kernels. Serve the directory
over HTTP (`python3 -m http.server`) to use it locally.

`tools/demo.sh MODEL.pl [rdc options]` compiles any model into
`viewer/models/local/` (untracked), lists it first in the model menu, and
serves the directory (`PORT`, default 8000; `PACE=time` for time units).

### Editing and compiling in the browser

"Edit model source" under the board opens the model's Prolog. "Compile and run"
(Cmd/Ctrl-Enter) compiles it in a Web Worker with the same compiler, on the
WebAssembly build of SWI-Prolog in `viewer/compiler/` (about 2.2 MB gzipped,
downloaded the first time the editor opens). If the state space and world are
unchanged the board carries over and simulated time restarts; otherwise the
board resets. Rejections and syntax errors appear under the editor. "Stop"
ends a long compile. `make web-check` runs every model through the browser
compiler and compares it with native `swipl`: `model.wasm` must be byte-identical
and `model.json` equal up to how SWI-Prolog versions spell floats.

### Animation

When cells are drawn as tiles (icons, a view, or sight), the viewer animates
what it can infer from one frame to the next, and nothing in the simulation
changes for it: an icon that leaves a cell and appears in exactly one
neighboring cell slides there, and an icon whose angle (`icon/3`'s
`face/1` and `turn/1`) changes turns. "The same icon" means the same art and
color in the state's first icon, so a move that also changes the state (or
its other icons, such as a runner's pointer and hit points) still slides.
Moves it cannot pair up (several hops between frames, crossings, a change
of icon) jump as before. The "animate" box turns it off, as does the
browser's reduced-motion setting.

A slide lasts until the icon can next move, when the simulation knows that.
A cell whose state has a clock declared waits out the clock's delay after
it enters the state, and then, armed, attempts after exponential gaps at
its bound (see Per-cell clocks). In a game, a slide into a cell whose delay
is running takes the time from now to the end of the delay (the cell's
leaf in the event tree, read by `Simulation.pendingClock(i)`, which draws no
random numbers and builds nothing, so it changes no trajectory), plus the
mean gap of its first attempt and one game tick, and it moves at constant
speed. The next step then comes as the slide ends: a Pipeline runner
holding an arrow (a delay of Gamma(1000, 1/6 s), within half a percent of
167 ms, and first attempts a fraction of a millisecond after) moves
continuously at 6 cells a second instead of sliding and stopping. If the
game runs slower than real time the slide stretches with it. An icon that
steps into a cell a timed slide has just left (a snake's body behind its
head) slides with it; every other slide takes 90 ms and eases out.

Camera: a view's camera eases (80 ms) toward where the followed
character's icon is drawn, slide included, so it moves with the slides. When
the character moves along a straight line that its steps only approximate,
as a line drawn on a grid does, the camera follows the line itself:
* the goal line: walking to a goal (tap to go, `models/lib/goto.pl`, whose
  `route/6` keeps nearest the straight line to the goal; or the sandbox's
  tap goal), the camera sits on the straight line from where the walk set
  off to the goal, as many steps from the goal as the icon is (the world's
  distance: the larger coordinate on the Moore world, their sum on the von
  Neumann world, hex distance on hex). A detour round an obstacle (the icon
  more than 1.6 cells off the line) starts a new line from there;
* the drift line: the model's drift table (`game.drift`, below) gives the
  character's state, with the latest key its terminal holds (else no key),
  either a line, the drift v per move and the offset c from its cell to the
  line as it arrives, or an expected displacement. On a line the camera
  sits at c - v (1 - e) from the cell while the slide into it runs
  (progress e), a point that advances by exactly v a move from the first
  step, whatever the period (a 7:24 slope included); with an expected
  displacement it leads the icon by it. The point is weighted toward the
  icon from 1 cell away and dropped past 2, so a forced turn (a bounce)
  moves the camera off the line until the new state's entry takes over;
* the cycle line, for what the table does not cover: when the last steps
  repeat with a period of 1 to 6 seen twice running (north, north,
  north-east, ...), the camera sits on the line through the mean of the
  last period's positions, which advances by exactly the mean step per
  move. It needs no knowledge of the program, only the moves.
Once the character stops (150 ms after a slide ends with no next step; 400
ms on the drift line, whose next step can come a little late when the
game's ticks fall behind) the camera eases back onto the icon.

#### Static drift: where movers go in open space

`lib/rd_drift.pl` predicts from the rules, at compile time, where every
mover goes when nothing is in its way, and writes it to `model.json` as
`game.drift` (games only; `model.wasm` is unchanged by it):

* **Movers and groups.** A pair reaction moves its initiator when the
  target's new state has the initiator's functor and the initiator's own
  new state does not (`pj(...) + X => Y + pj(...)`), or when it swaps. The
  initiator patterns of the move clauses are merged by least general
  generalization while they unify or share a shape (functor, and the
  functor of each compound argument): each merged pattern is a group
  (`pj(_, go, _, _, _)`; a snake's `hd(_, go, ...)` and `hd(_, veer(_), ...)`
  are two). A state no group matches (a stalled projectile) has no entry.
* **Free space.** Every neighbor holds one atomic state (Pipeline's
  `floor`), the one that lets the most groups move. A state's transitions
  are the moves and in-place changes its pair reactions give against it in
  each direction, and its site reactions, each rate an expression over the
  key indicators, evaluated with no key held and with each key alone held
  (the latest-held-key semantics). An in-place change of functor (a snake's
  head with floor where its body should be would become a lone head) and a
  transition out of every group (a projectile falling, a death) are left
  out.
* **Motion fields.** Of a group's variables, the motion fields are the
  least set such that varying any other one (the rest fixed, the state
  legal) never changes the state's jump probabilities, to 0.001, to each
  pair (direction or none, the next state's group and motion fields), in
  any scenario; a state that cannot move in a scenario matches anything
  there, so a field that only stops a mover or scales its speed is not one.
  The set is a fixpoint over a moving base state (a character's starting
  state where one fits) and the base with each motion field varied, on
  domains read from the cell type; whole states are never enumerated. A
  group whose motion fields have more than 1,024 combinations keeps those
  with the fewest values that fit and takes the rest from the base.
* **Chains.** Over motion keys each scenario gives a Markov chain. A key
  whose chain is deterministic follows a path into a cycle (or to an end):
  its entry is the line, v = the cycle's steps summed over its P moves and
  c = the mean of p_m - v m over them (p_m the position before move m),
  carried back along the path by c_prev = c_next + step - v. A stochastic
  chain's entry is the expected displacement over 0.4 time units, solved
  from du/dt = mu + Q u by 64 steps of RK4 in plain IEEE arithmetic (so the
  browser's compiler writes the same numbers), a declared clock's mean added
  to each state's holding time.

The table: `{horizon, scenarios, entries, rows, table, kinds}`. `table` is
a keyed table (as `view/2`'s, `runtime/rd_keyed.mjs`) over the groups'
motion fields, its values row indices or null; `rows[i][s]` is an index
into `entries` for scenario `s` (`scenarios[0]` is `"none"`, then the keys
that change some row) or null; an entry is `{v: [vq, vr], c: [cq, cr],
steps: [d, ...]}` (a line: the drift per move, the offset on arrival, the
next period's directions) or `{e: [eq, er]}` (the expected displacement),
in the world's lattice offsets. `kinds` lists each group's pattern, its
motion fields, those cut to fit, and whether it moves in free space
(`free`) or only by its neighbors (`neighbors`).

In Pipeline the table gives lines for projectiles (rays and darts straight,
`bres` the 1:2 and 2:1 programs: `pj(bres, go, 0, 7, _)` drifts (1, -0.5)
a move with steps east, north-east), flames (straight), the snake's head
(straight on its beat; a side arrow held turns it onto the arrow's line; a
veer steps aside and goes on), the lone head and the runner (the held
arrow's line; the runner keyed by its hit points, facing and impulse), thrown
objects (straight until they land) and pushed crates, bags and swung doors
(the one cell they move). Fragments and gas get an expected displacement of
zero (they wander), and so does a shoved runner holding an arrow get the
mean of the two motions. Movement decided by neighbors gets nothing or
nothing useful: a snake's tail (it follows its body), riders in pipes (the
pipe's segments steer them; in open floor they step out), rope (hauls and
tension come from the rope's partners) and pushes (a crate moves only when
something walks into it). It adds about 15 s to Pipeline's compile.
`tests/test_drift.mjs` checks the table of `models/test/drift.pl`: the
7:24 walker's 24 phases and a Bresenham projectile's 24 programs exactly,
and a randomly veering walker's expected displacement against the closed
form of its chain and against the module run 3,000 times from each heading;
`tests/test_viewer_drift.mjs` follows the 7:24 walker on the viewer page in
headless Chrome, where the camera strays about 0.05 cells across the line
from the second step (the icon 0.88; 0.7 without the table).

`tests/test_viewer_page.mjs` plays Pipeline on the viewer page in headless
Chrome at phone and desktop widths (the status screen, the 16-cell view,
timed slides, zoom, pinch, pan and recentering, the description panel);
`tests/test_viewer_goto.mjs` walks `models/test/route.pl`'s walker by the Go
to button and cancels a walk with a key; and
`tests/test_pending_clock.mjs` checks `pendingClock` against the runner's
steps and that reading it leaves the board unchanged.

### Editor and REPL

The source editor highlights Prolog (rdc's own words, such as `r`, `cell`,
`key` and `gain`, in their own color) and numbers its lines. A compile that
fails at a line (a syntax error, or a rejection naming a clause) marks the
line in the gutter, selects it and scrolls to it; "go to line" in the message
does the same. Below it, `?-` runs a query in the browser compiler against the
model the last compile loaded, even one rejected later on (`lib/rd_repl.pl`):
the model's own predicates, the builtins a model may use, and
`channels(A, B, Ch)`, `r(A, B, C, D, R)` (the reactions as relations, summed
over clauses), `cells(L)` and `bound(M)`. Up and down recall earlier queries;
anything else (`halt`, file access) is refused.

### Painting tools

These predicates are optional display and input metadata. They do not change
`model.wasm`, its certificate or the statistical law.

```prolog
palette(sand). palette(wall).        % placeable states, in this order
tool(wall, brush).                   % brush and/or spray (default both)
tool_radius(wall, 0, 2, 1).          % min, max, default radius, first match wins
tool_radius(_, 1, 8, 4).
tool_rate(sand, 10, 500, 50).        % spray: cells per wall-clock second
overwrites(sand, empty).             % sand may replace only empty
supply(sand, 20, 2.5).               % stock 20, +2.5 per unit of simulated time
```

Defaults: the `init/2` states, plus every state if there are at most 24; both
tools; radius 0 to 32 (3); rate 1 to 10,000 (100); a particle with no matching
`overwrites/2` clause replaces anything; unlimited supply. The spec's section G
gives the exact rules.

`palette/1` limits the built-in tools to the states it lists. Beside them, a
model may write tools in Prolog: each name in `paint(Tool, X, Y) :- Body` is
a palette entry, and its body runs at each site its brush or spray covers,
with the reads and effects of a world script (all or none). The built-in
tools, with `overwrites/2` and `supply/3`, could themselves be written this
way, at a cost: a model with `paint/3` is a game (it ticks in real time and
runs its scripts in Prolog), and each site costs a Prolog call (about 0.1
ms). In `models/test/stamp.pl` a tool named `plus` stamps a plus of five
blocks, if all five cells are empty:

```prolog
paint(plus, X, Y) :-
    forall(plus(DX, DY), ( X1 is X + DX, Y1 is Y + DY, read(X1, Y1, empty) )),
    forall(plus(DX, DY), ( X1 is X + DX, Y1 is Y + DY, write(X1, Y1, block) )).
```

A stamp is best used with brush radius 0, which runs it once per click.

## Playing a game in the viewer

With `view/2` the camera follows the cursor, easing toward it as it moves
(see "Camera" under Animation). The camera is not part of the game:
nothing in a model reads or moves it. On
hex worlds the viewer draws hexagonal tiles, and sight and icon facing
follow the hex geometry. The viewer's terminal joins as the character chosen
on the status screen (each card shows its starting state's icon, or its
color), or watches. While it plays, the character's keys are buttons on
the board, held as long as they are pressed, for touch screens. A
character's keys are those read by the rates of reactions whose source is a
state of its kind (the functor of its starting state), and the compiler
gives each a direction: the one in which it moves the character (an `r/6`
clause for that direction reads it and swaps the cursor to the neighbor),
or else the one direction any reaction reads it in
(gems' w, a, s and d drop a stone to one side). Four keys whose directions
are up, left, right and down and which the same clauses read form a
compass: the arrows that walk, the four drop keys. A key with no direction
may act relative to where the character faces (its icon's `face(Dir)`, or
else the way its one state-dependent moving key takes it): forward or
backward (it swaps the cursor toward the facing direction or away), left,
right or reverse (it turns the state a quarter counterclockwise, clockwise, or
about). Left and right keys form a keypad, with forward above, backward
below and reverse between when the character has them
(`models/test/tank.pl`).

### The status screen

The status screen is a modal page over the board, opened by the status
button on the board's right edge, by Escape, or by Tab on the board, and
closed by Resume or the same keys. It opens by itself when a game starts
(and on "Play again" or Reset), titled "Choose a character". It shows two
live maps side by side (the cells around the character, drawn as the board
is, and the whole level a pixel a cell, the character ringed), the
characters (a card restarts the game as that character, and closes the
screen), and what the character carries: its state, described as the panel
below describes a cell, then each of its arguments, a compound argument
(Pipeline's kit `k(Class, Dominant, Off, Buff)`, a bag) taken apart into
its own, each with its description and term. A held object is described by
the game's `describeTerm(Term, Terminal)` when the game layer has one, else
by its name with underscores as spaces; without names for the fields, a
number such as hit points or level shows as itself. The game waits while
the screen is open, as the Pause button makes it wait (no ticks run, and
the clock skips the time on resuming, so nothing happens to the character
meanwhile); at the start, the one tick that places the character runs
first, so that the screen can show it. The play screen itself has no
cards.

### The play view, zoom and tap to go

While the viewer's terminal plays, the board takes the screen's width and
height, and a view
is drawn at the screen's pixel density, 16 cells across the shorter side
(at most the `view/2` window's width; a catalogue entry's `"view": Cells`
or `?view=Cells` in the address sets another number) and as many cells
along the longer as fit. Joining selects the Move map tool, so a tap on the
board paints nothing and a drag pans the view; choosing a brush paints
again. The + and − buttons on the board's right edge, the wheel, and with
the Move map tool a two-finger pinch zoom the view, between 5 cells across
and the board's width (up to 64). A key that drives the character brings
the view back to it, panned and zoomed as when play began, over 300 ms. A
tap in the gaps of a compass or of the other keys' box presses nothing.

When the character may use the goto paint tool (`models/lib/goto.pl`;
`tool_for/2` decides who may), a Go to button (a map pin) shows above the
zoom buttons. Pressed, it arms the tool: the next tap on the board (a drag
still pans) sets the target, through the game's events, and the
terminal's timer walks the character there along `route/6`. The target is
ringed, with a dashed line from the character to it (the route keeps
nearest that line; the route itself is the script's and is not drawn).
A key that drives the character cancels the walk: the page uses the goto
tool on the character's own cell, whose route is empty, so the script
lets go of the arrows and clears the target. Since a script's `release/2`
lets go of keys the player may be holding, the page presses again, through
the game's key events, any game key it still holds down.

A panel at the top of the board describes the cell the character faces (its
icon's `face/1`, else the way it last stepped, else its own cell), or, with
the Move map tool, the cell under the pointer or the last touch, until a key
drives the character again: a short text, and below it the full state as a
Prolog term, which a tap on the panel hides or shows. The text comes from
the game's `describe(Site, Terminal)` when the game layer has one (`{text,
term}`, the text depending on the state and on who is looking); otherwise
it is the state's name with underscores as spaces. An unseen cell (`sight/2`)
is described as unseen.

### How a character's keys are found

The compiler finds these by running each reaction clause that can read a
key on the character's states, one state per class of the fields the
reactions and icons read (or, past 4,096 classes, the fields their
patterns test). A pair clause is run by the classes it distinguishes
itself rather than once per state with the partner unbound, which made
the body enumerate every partner it could build (for an attack on a
runner whose defense sums lookups on several fields, every combination of
them). For each way its patterns match (the source an alternative of the
character's kind, the partner any), the source's fields split into raw
keys (those the body or the rate reads, or that occur twice) and the
rest, which only outputs use; a body that sums one-field lookups is
rewritten as for derived keys, each sum one variable K and the lookups
gone from the body. The character's states are grouped by their raw keys'
values and their share of each sum, and the body runs once per group: the
raw keys bound, each partner field the body reads bound to each of its
values (a whole state of more than 4,096 values is left to the body),
each K set to the group's share plus each reachable sum of the partner's
other summed fields, the rest of the partner unbound. A state's new state
is the outcome's, its output-only fields filled in from the state. A
clause with no sums leaves the partner unbound, as before; every bundled
model's keys are the same. Guards on a partner's field now see it bound:
an attack whose rate needs `H2 > 1` was left out before (the comparison
failed with `H2` unbound) and is found now. A group whose run fails runs
its states one at a time as before. Site reactions run on each state.

The pad that moves the character sits in the
bottom left corner; other pads and every other key (a round button with
its name) sit in the bottom right. The viewer never looks at a key's name
except to label its button. `runtime/rd_game.mjs` runs the tick loop
(joins and keys, the simulation to the tick's end with the timers ringing on
the way, cursors, latches and gains read back after each slice, meters) at
60 ticks a second and has no DOM code.

### The frame budget

The viewer and the sandbox give the ticks at most 70% of the display's
frame interval, 12 ms at 60 Hz (`Game.tickWithin`). On a module that stops exactly at a time (clocked and
switching modules), a tick that runs out of time is left part done, its
simulation stopped at a time inside the slice, and goes on in the next
frame; keys, paint and joins that arrive meanwhile wait for the next tick,
as they do between ticks, and the pieces end exactly where they say, so
the game is the one whole ticks give (`tests/test_snake.mjs` plays a game
cut into ticks with deadlines already passed and gets the same board). On
other modules a tick runs whole, and the budget limits how many run in a
frame. A board that needs more real time than it simulates therefore slows the game
down and leaves the page responsive. The HUD then shows the game's speed
relative to real time over the last second (`speed 0.17x`) while it is
below 0.95.

## Sandbox

`viewer/sandbox.html` (on the site,
<https://ihh.github.io/rdc/viewer/sandbox.html>)
puts you straight into a world of your own. It is the viewer in a mode with
no catalog (`viewer/sandbox.mjs` drives `viewer.mjs` through its `sandbox`
export): the page composes a model from rule modules in `models/sandbox/`,
compiles it in the compiler worker with the usual progress display, and runs
it as a game whose one character is your player, steered by the arrow keys
or the on-screen compass. The modules' painting states make up the brush
palette.

The world fills the screen, fitted without margins, with everything else
on top of it: meters as numbers at the top, a tool strip (down the left
side, or across the top on a narrow screen) whose first tool, Move, is
chosen at the start and leaves the board alone when touched, so a stray
touch paints nothing; the brushes after it; Pause and a menu button in the
top right corner; the key pads at the bottom; and the compiler's status,
which fades a few seconds after its last news. The menu button slides a
settings page over from the right, a scrolling list of collapsible
sections: the world (new world, size), the picker of worlds, games and
demos, the rule modules, the brush's settings and the saved worlds.

A camera looks at the board. Its zoom runs from the whole map to the view
around your player (`view/2`, else 7 cells each way), the scale moving
geometrically between them; far out the board is drawn one pixel a cell,
close in as tiles with icons and bonds, crossfading between 8 and 14 pixels
a cell. By default it snaps: in to your player when it joins, slowly out to
the map when it dies. The wheel and a two-finger pinch zoom by hand until
the next of those, and the map and grid buttons (the grid square or hex,
as the world is) jump all the way out and in. Midway, faint miniviews of
the two ends show in the right corners. The brushes fade as the view
closes in, and the key pads show at half strength far out. With the move
tool, a drag pans and a tap sends your player there: the page presses the
compass keys for it (through the game's key events, so replays keep them),
toward the larger component of the displacement, until it arrives, stops
moving for 1.5 s, or you press a key yourself.

The bundled games and demos of `viewer/models/index.json` load from the
picker under "Worlds, games and demos", or from a link (`#game=snake`):
their prebuilt modules and, for a game, its scripts, with no compile. They
run on their own rules; Recompile returns to the module world. Saved
worlds head the same picker and remember which game they were, so a saved
snake world loads as snake. The polymer and membrane modules draw their
bonds (`bond_style/2`).
`tests/test_sandbox_page.mjs` drives the page in headless Chrome.

| Module | What it adds |
|---|---|
| `core` | `world(moore)`, `empty`, `wall`, the player (always included) |
| `polymers` | monomers `poly(Kind, In, Out)` that drift carrying their bonds, bond and unbond (`assemble.pl`) |
| `diamond` | a seed that builds a closed loop of four monomers (`diamond.pl`); needs polymers |
| `tendril` | a tip that grows a polymer by a Markov chain over phases (`spurt.pl`); needs polymers |
| `birthdeath` | internal insertion and deletion on the polymers (`indel.pl`); needs polymers |
| `photons` | `ph(Kind, D)`: travel, stall, scan, bounce off anything not empty (`photons.pl`) |
| `bresenham` | line followers `bl(Kind, A, T)`: straight lines and slopes of 1:2 and 2:1, bouncing off anything not empty by reflecting their step program (`bresenham.pl`) |
| `hunters` | crawl along a heading, turn, catch the player they face (after `gems.pl`) |
| `boxes` | crates the player pushes, by impulse and wait (after `pusher.pl`) |
| `liquid` | evaporation and condensation by `tally/2` (`liquid.pl`) |
| `membrane` | closed rings with orthogonal ports that hold particles inside (`membrane.pl`) |

The default set is core, polymers, diamond, tendril, photons, hunters and
boxes. Modules compose by convention. Each names its states under its own
functor and its helpers with its own prefix (`poly_`, `ph_`, `box_`, ...),
so nothing collides; the only shared states are core's. A module declares
itself in header comments (`% sandbox:`, `% title:`, `% needs:`, `% bonds:`,
palette labels), which `viewer/sandbox_modules.mjs` reads to order the
includes and tick dependencies. Hooks with clauses in several files let
modules extend one another: `poly_kind/1` (each builder adds the kinds of
monomer it lays, which then drift and bond like any other) and
`core_thing/1` (each module lists the skeletons of its states, so photons
and boxes can match "anything but empty" by skeleton without reading every
state's fields, which kept the photons' tables from growing to 560,000
rows). Each module's `begin/0` clause scatters a few of its things on empty
cells of a new world. The liquid's evaporation is a site reaction
(`tally/2`), which runs beside the bond modules. The snake is not a
module yet; since bonds now run with declared clocks, it could become one.

Keeping the number of distinct state skeletons at 16 or fewer matters: past
that the dispatch tests only A's tag and table merging took 60 s for every
module together. Natively every module together now compiles in 33 s
(19.5 s before the line followers). In headless Chrome the default set
compiles in 7.2 s; every module took 11.4 s before the line followers and
has not been timed since. Compiled builds are cached in
IndexedDB under a hash of every source the compiler reads, so a returning
visitor's world is back in under 0.1 s. Save and Load keep named worlds in
localStorage: module set, size, the grid's codes as base64, and the term each
code stands for, so a world still loads when a newer compiler encodes the
states differently. Loading compiles (or fetches) the world's own module set
first. The world you leave is saved too and restored on your next visit.
Recompiling with more modules keeps the world on the board; New world
rebuilds it. The URL hash names the module set (`#modules=polymers+photons`),
so a link opens the same rules.

The line followers are the costliest module to compile. Each of their
bounce reactions makes a case for every skeleton in `core_thing/1`, and
their turn field is a key the photons' cases do not have: natively, every
module together compiles in 33 s with them against 19.5 s without (the
same machine, back to back). The first version took 43 s: its reactions
called five or six helpers each, and the compiler weighs unfolding every
helper call, so each reaction now calls two or three. Their state is a
product of independent fields (kind, step and turn) rather than a joint
field of the 24 programs, which merges into fewer units: 109 against 172
for every module, and with core alone 9 against 43, at 1,379 instructions
per attempt in the worst case against 1,916.

`tests/test_sandbox.mjs` compiles each module with core and its needs, the
default set and every module together, then plays each world for 20 to 30
seconds, checking after every half second that every bond is mutual and that
photons, line followers, boxes, hunters, walls and liquid keep their
numbers, and that the player pushes a box.
