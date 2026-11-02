# Prolog-first compilation experiment (v0)

This is a **small, real source project**, not a full implementation of the proposed
Prolog-to-WASM compiler. Its purpose is to move the **compiler front end and
factorization logic into Prolog** and preserve a clean boundary between symbolic
world programs and an ontology-independent residual executor.

## What it does

1. Reads ordinary Prolog syntax using `read_term/3`, without consulting or
   executing the user's source program.
2. Accepts ground facts for finite static relations, e.g. `porous(door).`
3. Accepts `r(A,B,C,D,Rate)` clauses and conjunctions of static relation goals
   and limited equality/order guards.
4. Uses Prolog's own term representation and variable identity to compile
   structural unification, even over nested compound terms.
5. Materializes **only the static fact relations** as tables. It does **not**
   enumerate cell states or pairs of states.
6. Produces factored, A-indexable residual rules in JSON. The reference
   runner lazily specializes matching clauses on the source state A.
7. Computes conservative maxima for table-join alternatives and an abstract
   logical-work budget. Over-budget programs **fail at compile time**.
8. Samples multiple enabled reactions by additive rate using a global
   uniformization bound. Distinct reaction clauses or table solutions
   contribute separate rate channels. Repeated identical static facts are
   deduplicated (set semantics).

## Requirements

- **SWI-Prolog** to run the Prolog compiler and its tests.
- **Node.js** to run the standalone residual reference executor/tests.

The SWI compiler has **not been executed in the authoring environment**, which
lacks a Prolog interpreter. The Node residual-engine tests have been run and
pass. Treat the Prolog code as experimental until you run its tests locally.

## Compile and inspect

From this directory:

```bash
swipl -q -s compiler/cli.pl -- models/voter.pl output/voter.json
swipl -q -s compiler/cli.pl -- models/small_cavern.pl output/cavern.json
swipl -q -s compiler/cli.pl -- models/finite_relation.pl output/finite.json
swipl -q -g run_tests -t halt -s tests/test_compiler.pl
node tests/test_runtime.mjs
```

After compilation, a source-state `A` can be specialized on demand:

```js
import {readCompiled} from './runtime/residual.mjs';
const model = readCompiled('./output/voter.json');
console.log(model.bindA('zero'));
console.log(model.sample('zero','one',0.1));
```

The `lambda` value is a **conservative bound**, not necessarily efficient for
large nondeterministic relations. Time calibration and exact rate preservation
are distinct from the event sampler's selection of outcomes.

## Current language fragment

- Ground static relational facts: `porous(cave).`, `role(farmer).`
- Named finite nonnegative numeric rates: `rate(move,0.1).`
- Finite, nonrecursive static fact lookups in reaction guards.
- Atomic and nested compound terms, multiple logic variables, unification.
- Guards: `eq/2`, `neq/2`, `lt/2`, `le/2`, `gt/2`, `ge/2`.
- Finite nondeterminism from multiple matching relation tuples.
- Clause-specific finite join bounds, output variable groundness checks.

The following are **not yet supported**, despite being part of the intended
language specification: recursive predicates; arithmetic constraints and
range-generated domains; nonground static clauses; arbitrary Prolog built-ins;
user-defined state validity via `cell/1`; dynamic ontologies; automatic
minimal-key specialization; native WASM code emission; certified CPU
instruction counts; comprehensive untrusted-source sandboxing.

## Resource-bound limitation

The emitted `certificate` is a **structural bound** on table enumeration and a
conservative abstract-work estimate. It is **not** yet a machine-verified
instruction count or a guaranteed sweeps/second lower bound. The JavaScript
reference evaluator still allocates candidate objects; the proposed certified
fast WASM backend will not.

Every residual program has bounded **logical** enumeration, because it can
iterate over only finite table rows without recursive calls. A later backend
must verify the actual generated instruction sequence, bounded temporary
storage, and code size before it can claim our full fast-backend contract.

## Next milestones

1. Compile arbitrary **pure finite recursive predicates** with tabled
   evaluation or finite least fixed points, rejecting unproven termination.
2. Infer narrower predicate dependencies, independent factor projections and
   shared specializations; choose compact tables vs decision DAGs by cost.
3. Lower residual IR to a small *allocation-free* WASM VM or specialized
   machine code; certify maximum operations, temporary storage, and code size.
4. Prove compiled vs reference stochastic-generator equality on small models.
5. Recompile the full medieval cavern world **without introducing special
   geological, occupational, or economic engine primitives**.

The complete initial general-purpose lab remains available separately as
`prolog-ca-lab-bundle.zip`. This experiment is a compiler-development branch,
not yet a drop-in replacement for its runnable browser interface.
