:- module(rd_cache, [ cache_begin/2,      % +Model, +Options
                      cache_end/0,
                      cache_context/1,    % -Hash: the compile's context (compiler sources, world, ...)
                      cached/3,           % +Key, :Goal, ?Value: Value from the cache, or by Goal
                      cache_peek/3,       % +Key, -Value, -Inferences: an entry, if there is one (kept)
                      cache_put/3,        % +Key, +Value, +Inferences: keep an entry
                      cache_touch/1,      % +Key: keep an entry (if there is one) without reading it
                      cache_enabled/0,
                      cache_stats/2       % -Hits, -Misses
                    ]).

/** <module> The compile cache: per-clause analyses and merged groups.

A compile is staged: the analysis of each reaction clause (its unfolding
and its cases) and the merging of each dispatch group depend only on their
own inputs, so each is looked up by a hash of those inputs before it is
computed, and the result kept. Layout and code generation (the link) always
run. Editing one rule then re-tabulates that rule (and re-merges the groups
its cases reach); every other clause and group comes from the cache.

An entry is entry(Hash, v(Inferences, Value)), Value kept serialized
(fast_term_serialized/2: a string, a third of the term's size), and
Inferences the share of the compile's inference budget its computation
counted, which a hit counts again (rd_load add_inferences/2), so that
whether a compile stays within its budget does not depend on what the
cache holds. used(Hash, Generation) records the last compile that used it.
Keys are variant hashes of the inputs together with the compile's context
(cache_context/1): the source text of the compiler's modules, so that a
changed compiler never reads an old entry. Entries live in memory for as
long as the Prolog process does (the browser's compiler instance compiles
one edit after another) and, natively, in a file for each output
directory, out/.rdc-cache/HASH (out/ of the compiler, HASH from the output
directory's absolute path, so that a build into viewer/models leaves
nothing there), read at the start of a compile and written at the end with
the entries this compile used (so the file holds one model's entries, and
does not grow from compile to compile). --no-cache turns it off.
*/

:- use_module(library(readutil)).
:- use_module(library(lists)).

:- meta_predicate cached(+, 0, ?).

:- dynamic entry/2, used/2, generation/1, enabled/0, cache_file/1, hits/1, misses/1.
generation(0).

%!  cache_begin(+OutDir, +Options)
%   Start a compile: a new generation; the file's entries are read when
%   this process has not read them yet.
cache_begin(Out, Opts) :-
    retractall(enabled), retractall(cache_file(_)),
    retractall(hits(_)), retractall(misses(_)), assertz(hits(0)), assertz(misses(0)),
    (   memberchk(cache(false), Opts) -> true
    ;   assertz(enabled),
        retract(generation(G0)), G is G0 + 1, assertz(generation(G)),
        context_hash(C), nb_setval(rd_cache_context, C),
        (   file_cache(Out, F)
        ->  assertz(cache_file(F)), read_file_entries(F, G0)
        ;   true ) ).

% Natively the cache is a file as well; the browser's compiler keeps it in
% memory only (its instance lives from one compile to the next), unless
% nb_setval(rd_cache_file, File) names a file (which the viewer saves)
file_cache(Out, F) :-
    (   nb_current(rd_cache_file, F0) -> F0 \== false, F = F0
    ;   current_prolog_flag(arch, A), sub_atom(A, _, _, _, emscripten) -> fail
    ;   module_property(rd_cache, file(Src)), file_directory_name(Src, Lib), file_directory_name(Lib, Root),
        directory_file_path(Root, 'out/.rdc-cache', Dir),
        absolute_file_name(Out, AbsOut), variant_sha1(AbsOut, H), sub_atom(H, 0, 16, _, H16),
        directory_file_path(Dir, H16, F),
        catch(make_directory_path(Dir), _, fail) ).

% the entries of a cache file whose context is this compile's (a file left
% by another compiler is ignored), once per process and file. They belong
% to the previous generation: one this compile does not use is not written
% back.
:- dynamic file_read/1.
read_file_entries(F, G) :-
    (   file_read(F) -> true
    ;   assertz(file_read(F)), read_file_entries1(F, G) ).
read_file_entries1(F, G) :-
    (   exists_file(F)
    ->  catch(setup_call_cleanup(open(F, read, S, [type(binary)]), read_entries(S, G), close(S)), _, true)
    ;   true ).

% The file: cache(Context), then Hash-Value for each entry, then end. Each
% entry is read and kept in turn, so the whole cache is never one term.
read_entries(S, G) :-
    fast_read(S, T0),
    (   T0 = cache(C), nb_getval(rd_cache_context, C) -> read_entries1(S, G) ; true ).
read_entries1(S, G) :-
    fast_read(S, T),
    (   T = H-V -> ( entry(H, _) -> true ; assertz(entry(H, V)), assertz(used(H, G)) ), read_entries1(S, G)
    ;   true ).

%!  cache_end
%   End a compile: the entries it did not use are dropped, and the rest
%   written to the file.
cache_end :-
    (   enabled, generation(G)
    ->  forall(( used(H, G0), G0 =\= G ), ( retractall(used(H, _)), retractall(entry(H, _)) )),
        (   cache_file(F)
        ->  nb_getval(rd_cache_context, C),
            catch(setup_call_cleanup(open(F, write, S, [type(binary)]), write_entries(S, C), close(S)), _, true)
        ;   true )
    ;   true ).

write_entries(S, C) :-
    fast_write(S, cache(C)),
    forall(entry(H, V), fast_write(S, H-V)),
    fast_write(S, end).

cache_context(C) :- nb_getval(rd_cache_context, C).

cache_enabled :- enabled.

cache_stats(H, M) :- ( hits(H) -> true ; H = 0 ), ( misses(M) -> true ; M = 0 ).

key_hash(Key, H) :- nb_getval(rd_cache_context, C), variant_sha1(C-Key, H).

% (used by this compile)
use(H) :- generation(G), ( used(H, G) -> true ; retractall(used(H, _)), assertz(used(H, G)) ).

%!  cached(+Key, :Goal, ?Value)
%   Value for Key (a term holding every input of Goal): from the cache if
%   an entry has it, else by running Goal once (which binds Value), and
%   kept. Goal must be deterministic in effect: its Value is the only
%   result that is kept. Nothing is kept when Goal throws.
cached(Key, Goal, Value) :-
    (   enabled
    ->  key_hash(Key, H),
        (   entry(H, v(N, S))
        ->  use(H),
            ( N =:= 0 -> true ; rd_load:add_inferences(N, cached) ),
            fast_term_serialized(V, S), Value = V, count(hits)
        ;   ( getenv('RDC_CACHE_MISSES', _) -> functor(Key, KF, KA), format(user_error, "%%rdc-miss ~w/~w ~w~n", [KF, KA, H]) ; true ),
            inferences_used(U0), once(Goal), inferences_used(U1), N is U1 - U0,
            count(misses), put(H, Value, N) )
    ;   once(Goal) ).

put(H, Value, N) :-
    fast_term_serialized(Value, S),
    retractall(entry(H, _)), assertz(entry(H, v(N, S))), use(H).

%!  cache_peek(+Key, -Value, -Inferences)
%   The entry for Key, if there is one, which this compile then keeps; its
%   inferences are the caller's to count.
cache_peek(Key, Value, N) :-
    enabled, key_hash(Key, H), entry(H, v(N, S)), use(H),
    fast_term_serialized(Value, S).

%!  cache_put(+Key, +Value, +Inferences)
cache_put(Key, Value, N) :- ( enabled -> key_hash(Key, H), put(H, Value, N) ; true ).

%!  cache_touch(+Key)
%   This compile keeps the entry for Key, if there is one, without reading it.
cache_touch(Key) :- ( enabled, key_hash(Key, H), entry(H, _) -> use(H) ; true ).

% (the inferences the compile has counted against its budget, rd_load
% run_bounded/3: an entry keeps its computation's share)
inferences_used(U) :- ( nb_current(rd_inferences, U0) -> U = U0 ; U = 0 ).

% (once: retract/1 can leave a choice point, which in a loop over the
% clauses kept every clause's work alive)
count(K) :- Old =.. [K, N], once(retract(Old)), N1 is N + 1, New =.. [K, N1], assertz(New).

% The compiler's sources (every rd_ module's file): a changed compiler
% never reads an old entry. (Model modules, rdm_ and rdu_, have no file.)
context_hash(C) :-
    (   nb_current(rd_cache_sources, C0) -> C = C0
    ;   findall(Mod, ( current_module(Mod), atom_concat(rd_, _, Mod), module_property(Mod, file(_)) ), Ms0),
        sort(Ms0, Ms),
        findall(Mod-T, ( member(Mod, Ms), module_property(Mod, file(F)), read_file_to_string(F, T, []) ), Ts),
        variant_sha1(Ts, C), nb_setval(rd_cache_sources, C) ).
