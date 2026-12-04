:- module(rd_analyze, [ analyze/3,          % +Model, +Options, -IR
                        analyze_clauses/4,  % +Model, +Options, +RClauses, -IR
                        analysis_setup/4,   % +Model, +Options, -CT, -Width
                        analysis_finish/5,  % +Options, +CT, +Width, +Cases, -IR
                        traced_clause/5,    % +Model, +Options, +CT, +RClause, -Case (nondet)
                        clause_plan_size/4, % +Model, +CT, +RClause, -EstimatedEntries
                        clauses_overlap/4,  % +Model, +Opts, +CT, +CombinedRClause
                        ir_outcomes/4,      % +IR, +ACode, +BCode, -Channels
                        merge_direction_irs/2, % +[IR per direction], -IR
                        dir_shift/1,        % -Shift: direction bits sit at b >> Shift (models with r/6)
                        print_ir_summary/1,
                        raw_new/2,          % ?TabKey, ?Pairs: the tabulations of the clause being analyzed (rd_unfold)
                        match/6, classify/7, key_comp/2, strides/3, enum_keys/4,
                        kc_radix/2, kc_stride/2
                      ]).

/** <module> Factored residual compilation of reaction clauses.

For each clause r(A,B,C,D,Rate) :- Body and each way its input patterns A and B
can match alternatives of the cell type, we build a CASE:

  tests   (Mask,Value) pairs on the A and B codes (alternative tags, constants)
  fields  every input field reached by the match is classified as
            key   - read by Body/Rate, repeated, or not copyable: its code is
                    part of the table index
            copy  - appears once in the input, not in Body/Rate, and lands on a
                    field of identical type in C or D: its bits are moved
            drop  - not used again
  table   for every combination of key-field values, the SET of outcomes
          (Rate, CBits, DBits), obtained by running Body in the tabled model.
          C = CBits | copies(A,B), D = DBits | copies(A,B).

Table size is the product of key-field ranges, never |cells|^2. Copy-through
fields cost nothing however large their domain. A copy candidate that would
land somewhere its value cannot be bit-copied is demoted to a key field and the
case is re-tabulated. Budgets are enforced before any enumeration.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).
:- use_module(library(aggregate)).
:- use_module(library(assoc)).
:- use_module(rd_texpr).
:- use_module(rd_derived).
:- use_module(rd_lower).

%% Rates of outcomes are numbers, or x(Upper, Expr) for time-dependent rates
%% (Expr over '$t', Upper its certified bound over t >= 0; see rd_texpr).
rate_ub(R, R) :- number(R), !.
rate_ub(x(U, _), U).

% An outcome's mass where bounds are taken for one key value at a time
% (rd_kv, set by rd_codegen while it bounds each value of a cursor's key
% state L): a rate with indicators at that value's bound; else its bound.
% A unit of code's bound likewise (its leaf table bv, one entry per value).
rate_mass(R, U) :-
    (   R = x(_, E), nb_current(rd_kv, V), V \== none, has_indicator(E) -> texpr_key_ub(E, V, U)
    ;   rate_ub(R, U) ).
% the sum of a row's outcomes' masses, in order from A0 (a plain loop: it
% runs for every row of every unit, in each bound)
mass_sum([], T, T).
mass_sum([o(R,_,_,_)|Os], A0, T) :- rate_mass(R, U), A1 is A0 + U, mass_sum(Os, A1, T).
code_bound(cspec(_, _, Leaves, B), BV) :-
    (   nb_current(rd_kv, V), V \== none,
        ( memberchk(leaf(bv, f64, Vs), Leaves) -> true ; memberchk(leaf(bv, f64, Vs, _), Leaves) )
    ->  nth0(V, Vs, BV)
    ;   BV = B ).

rate_at(R, _, R) :- number(R), !.
rate_at(x(_, E), T, V) :- texpr_eval(E, T, V).

% time(T) goals at the top level of a reaction body: removed, T kept unbound.
time_split(B, B, []) :- var(B), !.
time_split((A, B), C, Ts) :- !, time_split(A, A1, T1), time_split(B, B1, T2), append(T1, T2, Ts),
    ( A1 == true -> C = B1 ; B1 == true -> C = A1 ; C = (A1, B1) ).
time_split(time(T), true, [T]) :- !.
time_split(input(N, V), V = '$in'(N), []) :- !.     % a game input (rd_texpr)
time_split(G, G, []).

opt(Opts, Name, Default, V) :- Opt =.. [Name, V], ( memberchk(Opt, Opts) -> true ; V = Default ).

%!  analyze(+Model, +Options, -IR)
%   IR = ir(CT, Width, Cases, Bound, Stats)
analyze(Model, Opts, IR) :-
    model_rclauses(Model, RCs),
    analyze_clauses(Model, Opts, RCs, IR).

analyze_clauses(Model, Opts, RCs, IR) :-
    analysis_setup(Model, Opts, CT, W),
    length(RCs, NRC),
    findall(Case, ( nth1(IRC, RCs, RC), rd_progress(clauses, IRC, NRC), traced_clause(Model, Opts, CT, RC, Case) ), Cases0),
    analysis_finish(Opts, CT, W, Cases0, IR).

% the cell type and width, and the globals the tabulation reads
analysis_setup(Model, Opts, CT, W) :-
    infer_cell_type(Model, CT),
    ct_width(CT, W),
    % (64 bits by default; --wide lifts the limit, and a state wider than 64
    % bits then takes several words, rd_type ct_words/2; --max-width=N sets
    % another)
    ( opt(Opts, wide, false, true) -> DefW = none ; DefW = 64 ),
    ( opt(Opts, max_width, DefW, MaxW), MaxW \== none, W > MaxW
    ->  rd_error(state_encoding_too_wide, bits(W, MaxW, hint('compile with --wide to allow several words per cell')))
    ;   true ),
    model_time_bases(Model, TBs), nb_setval(rd_time_bases, TBs),
    ( model_world(Model, world(_, _, WOffs, _)) -> nb_setval(rd_world_offs, WOffs) ; nb_setval(rd_world_offs, []) ),
    cell_check_for(Model).

% the cases of all clauses: numbered, within budget, and the bound
analysis_finish(Opts, CT, W, Cases0, ir(CT, W, Cases, Bound, stats(NCases, TotalEntries, TotalOutcomes))) :-
    number_cases(Cases0, 0, Cases),
    length(Cases, NCases),
    aggregate_all(sum(S), (member(C, Cases), case_table_size(C, S)), TotalEntries0),
    TotalEntries is TotalEntries0,
    aggregate_all(sum(N), (member(C, Cases), case_outcome_count(C, N)), TotalOutcomes0),
    TotalOutcomes is TotalOutcomes0,
    opt(Opts, max_total_table, 1 << 23, MaxTot),
    ( TotalEntries =< MaxTot -> true ; rd_error(tables_over_budget, entries(TotalEntries, MaxTot)) ),
    CT = ct(_, TopTagW, _),
    TopMask is (1 << TopTagW) - 1,
    nb_setval(rd_top_tag_mask, TopMask), nb_setval(rd_width, W),
    % (bound(false): one direction's IR, merged with the others' before
    % its bound is wanted)
    ( memberchk(bound(false), Opts) -> Bound = 0.0 ; uniformization_bound(Cases, Bound) ).

% With --trace (env RDC_TRACE=1), report each clause's tabulation time and
% table sizes, to find the clauses that dominate compilation.
traced_clause(Model, Opts, CT, RC, Case) :-
    (   getenv('RDC_TRACE', _)
    ->  RC = rc(I, _, _, Line, _),
        statistics(cputime, T0),
        findall(C, clause_case(Model, Opts, CT, RC, C), Cs),
        statistics(cputime, T1), DT is T1 - T0,
        findall(Sz, ( member(C, Cs), case_table_size(C, Sz) ), Szs), sum_list(Szs, SzT),
        length(Cs, NC),
        format(user_error, "  clause ~w (line ~w): ~w cases, ~D table entries, ~3f s~n", [I, Line, NC, SzT, DT]),
        member(Case, Cs)
    ;   clause_case(Model, Opts, CT, RC, Case) ).

number_cases([], _, []).
number_cases([case(_,I,L,T,K,R,Cp,Inf)|Cs], N, [case(N,I,L,T,K,R,Cp,Inf)|Cs2]) :-
    N1 is N+1, number_cases(Cs, N1, Cs2).

case_table_size(case(_,_,_,_,KCs,_,_,_), S) :- kcs_size(KCs, 1, S).

% the product of the key components' radices
kcs_size([], S, S).
kcs_size([K|Ks], S0, S) :- kc_radix(K, R), S1 is S0 * R, kcs_size(Ks, S1, S).

% A key component: kc(Src, Off, Width, Radix, Stride), a raw field, or
% kd(Tables, Box, Stride), a derived key (lib/rd_derived.pl): the sum of
% Tables[field] over its outer fields, t(Src, Off, Width, Values) each, in
% 0 .. Box-1 for every code
kc_radix(kc(_,_,_,R,_), R).
kc_radix(kd(_,R,_), R).
kc_stride(kc(_,_,_,_,St), St).
kc_stride(kd(_,_,St), St).
% a component's digit for codes A and B (fails out of range)
kc_digit(kc(S,O,W,R,_), A, B, X) :- src(S, A, B, C), X is (C >> O) /\ ((1 << W) - 1), X < R.
kc_digit(kd(Ts,_,_), A, B, X) :- foldl(kd_term(A, B), Ts, 0, X).
kd_term(A, B, t(S,O,W,Vs), X0, X1) :- src(S, A, B, C), I is (C >> O) /\ ((1 << W) - 1), nth0(I, Vs, V), X1 is X0 + V.
case_outcome_count(case(_,_,_,_,_,Rows,_,_), N) :- rows_outcomes(Rows, 0, N).
rows_outcomes(code(_, _), N, N) :- !.
rows_outcomes([], N, N).
rows_outcomes([_-Os|Rs], N0, N) :- length(Os, L), N1 is N0 + L, rows_outcomes(Rs, N1, N).

%% ---------------------------------------------------------------------------
%% Matching input patterns against the cell type (nondeterministic: one
%% solution per combination of alternatives the pattern can select)

% match(+Pattern, +CT, +Off, +Src, -Tests, -Recs)
match(P, CT, Off, Src, [], [whole(P, Src, Off, CT)]) :- var(P), !.
match(P, ct(_, TagW, Alts), Off, Src, Tests, Recs) :-
    functor(P, PN, PA),
    alt_with_functor(Alts, PN, PA, 0, I, Alt),
    copy_term(Alt, alt(S, Fs, _)),
    P = S,
    ( TagW > 0 -> M is ((1 << TagW) - 1) << Off, V is I << Off, T0 = [t(Src,M,V)] ; T0 = [] ),
    foldl(match_field(Src, Off, TagW), Fs, T0-[], Tests-Recs).

% alt_with_functor(+Alts, +Name, +Arity, +I0, -I, -Alt): the alternatives
% (with their indices, in order) whose skeleton has functor Name/Arity or is
% a variable; any other cannot match a term with that functor, so it is
% skipped before it is copied
alt_with_functor([Alt|As], N, A, I0, I, Out) :-
    Alt = alt(S, _, _),
    (   ( var(S) -> true ; functor(S, N, A) )
    ->  ( I = I0, Out = Alt ; I1 is I0 + 1, alt_with_functor(As, N, A, I1, I, Out) )
    ;   I1 is I0 + 1, alt_with_functor(As, N, A, I1, I, Out) ).

match_field(Src, Off, TagW, fld(Hs, FOff, FT), T0-R0, T-R) :-
    Abs is Off + TagW + FOff,
    (   FT = sub(CT2), Hs = [H]
    ->  match(H, CT2, Abs, Src, T1, R1), append(T0, T1, T), append(R0, R1, R)
    ;   FT = joint(W, Tuples),
        T = T0, append(R0, [joint(Hs, Src, Abs, W, Tuples)], R) ).

combine_tests(Tests, Src, M, V) :-
    foldl({Src}/[t(S,Mi,Vi), M0-V0, M1-V1]>>( S == Src -> M1 is M0 \/ Mi, V1 is V0 \/ Vi ; M1 = M0, V1 = V0 ),
          Tests, 0-0, M-V).

%% ---------------------------------------------------------------------------
%% One case of one clause

clause_case(Model, Opts, CT, rc(I, H, Body, Line, Names), Case) :-
    copy_term(t(H, Body, Names), t(r(PA,PB,PC,PD,PR), B0, N1)),
    time_split(B0, B1, TVs),
    match(PA, CT, 0, a, TA, RA),
    match(PB, CT, 0, b, TB, RB),
    append(TA, TB, Tests), append(RA, RB, Recs),
    combine_tests(Tests, a, MA, VA), combine_tests(Tests, b, MB, VB),
    head_description(PA, PB, PC, PD, PR, N1, Desc),
    classify(Recs, B1, PR, PC, PD, KeyRecs0, PassRecs0),
    % the code lowering (lib/rd_lower.pl): forced (--lower=code,
    % --lower-lines), or chosen (--lower=auto) where the clause's table on
    % raw keys would pass the case budget (lower_above/2); a clause it
    % cannot lower is tabulated
    LowerCase = lower_case(Model, Opts, CT, KeyRecs0, PassRecs0, t(PA,PB,PC,PD,PR-TVs,B1,N1), I-Line-Desc, code(LSpec, LStats)),
    CodeCase = case(_, I, Line, tests(MA, VA, MB, VB), [], code(LSpec, LStats), [], info(Desc, LKeyNames, [])),
    (   I \= _-overlap,                        % (not the unfolder's overlap checks)
        lower_mode(Opts, Line, LM), LM \== (table), ct_width(CT, CW), CW =< 64,
        keys_size(KeyRecs0, LS0),
        (   LM == code -> true
        ;   lower_above(Opts, Above), LS0 > Above,
            true ),
        % (the lowering may take 64 inferences for each raw entry, between
        % 1 and 64 million, a tenth of what tabulating takes; forced, 64
        % million)
        ( LM == auto -> Cap is max(1_000_000, min(64_000_000, 64 * LS0)) ; Cap = 64_000_000 ),
        setup_call_cleanup(nb_setval(rd_lower_cap, Cap), call(LowerCase), nb_setval(rd_lower_cap, 8_000_000)),
        ( LM == code -> true ; code_pays(LS0, LStats) )
    ->  lowered_note(N1, I, Line, KeyRecs0, LStats, LKeyNames), Case = CodeCase
    ;   I \= _-overlap, lower_mode(Opts, Line, auto), ct_width(CT, CW), CW =< 64
    ->  % (--lower=auto: a clause whose table passes the budget only once
        % its uncopyable fields are keys, or whose body passes the
        % compile's inference budget, is lowered after all)
        catch(clause_case_table(Model, Opts, CT, I, Line, Desc, MA, VA, MB, VB, PA, PB, PC, PD, PR, TVs, N1, Recs, B1, KeyRecs0, PassRecs0, Case),
              rd(Kind, Detail),
              (   memberchk(Kind, [case_table_over_budget, compile_budget_exceeded]), call(LowerCase)
              ->  lowered_note(N1, I, Line, KeyRecs0, LStats, LKeyNames), Case = CodeCase
              ;   throw(rd(Kind, Detail)) ))
    ;   clause_case_table(Model, Opts, CT, I, Line, Desc, MA, VA, MB, VB, PA, PB, PC, PD, PR, TVs, N1, Recs, B1, KeyRecs0, PassRecs0, Case) ).

% (--lower=auto keeps a unit of code where its paths are few for its
% table: at most one path for every 256 raw entries, or any number where
% the raw table has more than 65,536 entries (tabulating that many is the
% work in proportion to the states this avoids). A clause whose paths are
% many is one the table's classes and merging shrink: Pipeline's clauses
% that read a runner's kit through several lookups have a path for every
% 16 to 20 raw entries.)
code_pays(Raw, lower(paths(NP), _, _, _, _)) :- ( Raw > 1 << 16 -> true ; NP * 256 =< Raw ).

lowered_note(N1, I, Line, KeyRecs0, LStats, LKeyNames) :-
    maplist(rec_name(N1), KeyRecs0, LKeyNames), keys_size(KeyRecs0, LTab),
    format(user_error, "lowered to code: clause ~w (line ~w), key ~w (a table of ~D entries): ~w~n", [I, Line, LKeyNames, LTab, LStats]).

% (--lower=auto: code where the table on raw keys would have more than
% 4,096 entries, or --lower-above=N. The raw size is all that is known
% before tabulating, and tabulating it is work in proportion to it: past
% 4,096 entries the body runs for every tuple of fields whose product grows
% with the state count, where a unit of code runs it once. Classes and
% merging often make the stored table far smaller, and a unit of code is
% not merged, so below that the table is kept.)
lower_above(Opts, Above) :-
    (   memberchk(lower_above(Above), Opts) -> true
    ;   nb_current(rd_lower_opts, LOs), memberchk(lower_above(Above), LOs) -> true
    ;   Above = 4096 ).

clause_case_table(Model, Opts, CT, I, Line, Desc, MA, VA, MB, VB, PA, PB, PC, PD, PR, TVs, N1, Recs, B1, KeyRecs0, PassRecs0, Case) :-
    derived_choice(Model, Recs, N1, B1, PR, PC, PD, TVs, KeyRecs0, PassRecs0, B2, PR2, KeyRecs1, PassRecs1),
    % (with derived keys, a row is filled for each reachable sum whatever
    % the raw keys, and with bonds cell/1 can make a sum unreachable with
    % some raw values: an output that row gives may be illegal although no
    % legal input gives it, so the clause is then tabulated on raw keys,
    % which reports the error if a legal input does give it)
    (   KeyRecs1 \== KeyRecs0,
        catch(tabulate_loop(Model, Opts, CT, KeyRecs1, PassRecs1, t(PA,PB,PC,PD,PR2-TVs,B2,N1), I-Line-Desc,
                            KeyComps, Rows, Copies, Demoted, FinalKeys),
              rd(illegal_output_state, _), fail)
    ->  true
    ;   tabulate_loop(Model, Opts, CT, KeyRecs0, PassRecs0, t(PA,PB,PC,PD,PR-TVs,B1,N1), I-Line-Desc,
                      KeyComps, Rows, Copies, Demoted, FinalKeys) ),
    Rows \== [],
    maplist(rec_name(N1), FinalKeys, KeyNames),
    maplist(rec_name(N1), Demoted, DemotedNames),
    Case = case(_, I, Line, tests(MA, VA, MB, VB), KeyComps, Rows, Copies,
                info(Desc, KeyNames, DemotedNames)).


%% Estimated cost of a clause: sum over its cases of (product of key-field
%% ranges + a fixed per-case overhead standing for the case's tests and
%% scan), from matching and classification alone.
clause_plan_size(Model, CT, rc(_, H, Body, _, Names), Size) :-
    findall(S, ( copy_term(H-Body-Names, r(PA,PB,PC,PD,PR)-B1-N1),
                 match(PA, CT, 0, a, _, RA), match(PB, CT, 0, b, _, RB),
                 append(RA, RB, Recs),
                 classify(Recs, B1, PR, PC, PD, KeyRecs0, _),
                 (   derived_on
                 ->  time_split(B1, Bt, TVs),
                     derived_choice(Model, Recs, N1, Bt, PR, PC, PD, TVs, KeyRecs0, [], _, _, KeyRecs, _)
                 ;   KeyRecs = KeyRecs0 ),
                 keys_size(KeyRecs, S0),
                 S is S0 + 32 ), Ss),
    sum_list(Ss, Size).

%% Derived keys (lib/rd_derived.pl): a clause whose body sums one-field
%% lookups is keyed on the sum where that makes its table smaller; on the
%% raw keys otherwise, so a clause the recognition does not fire on (or
%% does not shrink) compiles exactly as before. Off with --no-derived
%% (rd_derived = false), and for a clause that carries or releases bonds
%% (its computed copies are checked against the fields of its cases).
derived_on :- \+ nb_current(rd_derived, false).

derived_choice(Model, Recs, Names, B1, PR, PC, PD, TVs, K0, P0, B2, PR2, K, P) :-
    (   derived_on,
        \+ ( sub_term(X, B1), compound(X), functor(X, F, _), memberchk(F, ['$rd_carry', '$rd_release', '$rd_site_carry']) ),
        derived_rewrite(Model, Recs, Names, B1, PR, PC, PD, TVs, B2a, PR2a, DRecs),
        classify(Recs, B2a, PR2a, PC, PD, K1, P1),
        keys_size(K0, S0), append(K1, DRecs, KD), keys_size(KD, S1),
        S1 < S0
    ->  B2 = B2a, PR2 = PR2a, K = KD, P = P1
    ;   B2 = B1, PR2 = PR, K = K0, P = P0 ).

% the raw key records and the derived ones (kept last)
split_keys(Recs, Raw, Der) :- partition([R]>>(R = derived(_, _, _, _)), Recs, Der, Raw).

% the table size of a list of key records: the raw radices times each
% derived record's box over its outer terms
keys_size(Recs, S) :-
    split_keys(Recs, Raw, Der),
    maplist(key_comp, Raw, KCs), kcs_size(KCs, 1, S0),
    derived_boxes(Der, Raw, Bs),
    foldl([B, P0, P1]>>( B == none -> P1 = P0 ; P1 is P0 * B ), Bs, S0, S).

%% True if the (combined) clause has at least one non-empty case.
% (a tabulation of the combined clause stops at its first outcome,
% rd_overlap_found: tabulate/8)
clauses_overlap(Model, Opts, CT, RC) :-
    catch(( clause_case(Model, Opts, CT, RC, _) -> true ), rd_overlap_found, true).

rec_name(_, R, Name) :- derived_rec_name(R, Name), !.
rec_name(Names, R, Name) :-
    rec_vars(R, Vs),
    (   Vs = [V], member(N=V0, Names), V0 == V -> Name = N
    ;   R = whole(_, Src, Off, _) -> format(atom(Name), '~w@~w', [Src, Off])
    ;   R = joint(_, Src, Off, _, _), format(atom(Name), '~w@~w(joint)', [Src, Off]) ).

rec_vars(whole(V,_,_,_), [V]).
rec_vars(joint(Hs,_,_,_,_), Vs) :- term_variables(Hs, Vs).
rec_vars(derived(K,_,_,_), [K]).

head_description(PA, PB, PC, PD, PR, Names, Desc) :-
    copy_term(Names-r(PA,PB,PC,PD,PR), N2-H2),
    maplist([N=V]>>(var(V) -> V = '$VAR'(N) ; true), N2),
    term_variables(H2, Anon), maplist(=('$VAR'('_')), Anon),
    format(atom(Desc), '~W', [H2, [quoted(true), numbervars(true)]]).

%% classify(+Recs, +Body, +Rate, +C, +D, -KeyRecs, -PassRecs)
% carry/2 ('$rd_carry'/7) reads the ports of its input states only to move
% them to an output: a field it carries and the body does not otherwise use
% is passed through (a computed copy, '$cmap'), not a key, so that port
% fields do not multiply the tables.
classify(Recs, Body, PR, PC, PD, KeyRecs, PassRecs) :-
    carry_free(Body, Body1, CarryIns),
    term_variables(Body1-PR, BodyVars),
    term_variables(PC-PD-CarryIns, OutVars),
    foldl(rec_vars_acc, Recs, [], AllInVarsRev),
    classify_recs(Recs, AllInVarsRev, BodyVars, OutVars, KeyRecs, PassRecs).

rec_vars_acc(R, Acc, Acc2) :- rec_vars(R, Vs), append(Vs, Acc, Acc2).

carry_free(G, G, []) :- var(G), !.
carry_free((X, Y), (X1, Y1), Is) :- !, carry_free(X, X1, I1), carry_free(Y, Y1, I2), append(I1, I2, Is).
carry_free((X ; Y), (X1 ; Y1), Is) :- !, carry_free(X, X1, I1), carry_free(Y, Y1, I2), append(I1, I2, Is).
carry_free((X -> Y), (X1 -> Y1), Is) :- !, carry_free(X, X1, I1), carry_free(Y, Y1, I2), append(I1, I2, Is).
carry_free(G, true, [A-B]) :- compound(G), G = '$rd_carry'(_, _, A, B, _, _, _), !.
carry_free(G, G, []).

classify_recs([], _, _, _, [], []).
classify_recs([R|Rs], AllIn, BodyVars, OutVars, Keys, Pass) :-
    (   R = whole(V, _, _, _)
    ->  occurrences(V, AllIn, Occ),
        (   Occ > 1                -> Keys = [R|K1], Pass = P1
        ;   member_eq(V, BodyVars) -> Keys = [R|K1], Pass = P1
        ;   member_eq(V, OutVars)  -> Keys = K1, Pass = [R|P1]
        ;   Keys = K1, Pass = P1 )
    ;   R = joint(Hs, _, _, _, _),
        term_variables(Hs, HVs),
        (   ( \+ is_set_of_vars(Hs)
            ; member(X, HVs), ( member_eq(X, BodyVars) ; occurrences(X, AllIn, O), O > 1 ) )
        ->  Keys = [R|K1], Pass = P1
        ;   member(X, HVs), member_eq(X, OutVars)
        ->  Keys = K1, Pass = [R|P1]
        ;   Keys = K1, Pass = P1 )
    ),
    classify_recs(Rs, AllIn, BodyVars, OutVars, K1, P1).

is_set_of_vars(Hs) :- maplist(var, Hs), term_variables(Hs, Vs), length(Hs, N), length(Vs, N).
occurrences(V, L, N) :- occurrences(L, V, 0, N).
occurrences([], _, N, N).
occurrences([X|Xs], V, N0, N) :- ( X == V -> N1 is N0 + 1 ; N1 = N0 ), occurrences(Xs, V, N1, N).
member_eq(X, [Y|T]) :- ( X == Y -> true ; member_eq(X, T) ).

%% ---------------------------------------------------------------------------
%% Tabulation with demotion of non-copyable pass-through fields

tabulate_loop(Model, Opts, CT, KeyRecs, PassRecs, Clause, Where, KeyComps, Rows, Copies, Demoted, FinalKeys) :-
    tabulate(Model, Opts, CT, KeyRecs, PassRecs, Clause, Where, Result),
    (   Result = demote(Idxs)
    ->  split_by_index(PassRecs, 0, Idxs, Dem, Pass2),   % no findall: keep variable identity
        split_keys(KeyRecs, Raw, Der), append([Raw, Dem, Der], Keys2),
        tabulate_loop(Model, Opts, CT, Keys2, Pass2, Clause, Where, KeyComps, Rows, Copies, Dem2, FinalKeys),
        append(Dem, Dem2, Demoted)
    ;   Result = ok(KeyComps, Rows, Copies), Demoted = [], FinalKeys = KeyRecs ).

split_by_index([], _, _, [], []).
split_by_index([R|Rs], K, Idxs, In, Out) :-
    ( memberchk(K, Idxs) -> In = [R|In1], Out = Out1 ; In = In1, Out = [R|Out1] ),
    K1 is K+1, split_by_index(Rs, K1, Idxs, In1, Out1).

key_comp(whole(_, Src, Off, CT), kc(Src, Off, W, Radix, _)) :-
    ct_width(CT, W), ct_maxcode(CT, Max), Radix is Max + 1.
key_comp(joint(_, Src, Off, W, Ts), kc(Src, Off, W, Radix, _)) :- length(Ts, Radix).

strides([], _, []).
strides([kc(S,O,W,R,St)|T], St, [kc(S,O,W,R,St)|T2]) :- !, St2 is St*R, strides(T, St2, T2).
strides([kd(Ts,R,St)|T], St, [kd(Ts,R,St)|T2]) :- St2 is St*R, strides(T, St2, T2).

% (derived records, lib/rd_derived.pl, are tabulated after the raw keys:
% each binds its variable to the sum for the raw keys' values and each
% reachable value of its outer terms)
tabulate(Model, Opts, CT, KeyRecs0, PassRecs, t(PA,PB,PC,PD,PR-TVs,Body,Names), I-Line-Desc, Result) :-
    split_keys(KeyRecs0, RawRecs, DRecs), append(RawRecs, DRecs, KeyRecs),
    maplist(key_comp, RawRecs, KCsR0),
    derived_prepare(DRecs, RawRecs, Preps), derived_kds(Preps, KDs0),
    append(KCsR0, KDs0, KCs0), strides(KCs0, 1, KCs),
    length(KCsR0, NR), length(KCsR, NR), append(KCsR, KDs, KCs),
    kcs_size(KCs, 1, TableSize),
    opt(Opts, max_case_table, 1 << 20, MaxT),
    (   TableSize =< MaxT -> true
    ;   maplist(rec_name(Names), KeyRecs, KN),
        maplist(kc_radix, KCs, Radices),
        rd_error(case_table_over_budget, clause(I, Line, Desc, key(KN, Radices), size(TableSize, MaxT))) ),
    maplist(pass_value, PassRecs, PVs),
    model_module(Model, M), cell_check_for(Model),
    raw_memo(t(PA,PB,PC,PD,PR-TVs,Body), KeyRecs, PVs, TabKey, Old),
    nb_setval(rd_raw_reused, 0), statistics(inferences, J0),
    % (the unfolder's overlap test, I-overlap, asks only whether the
    % combined clause has an outcome: the tuples are run in order until one
    % gives one, and a clause with none has no rows. A case whose rows are
    % not empty overlaps, and so does one whose processing raises an
    % error, which the test takes as not disjoint.)
    (   I = _-overlap
    ->  (   catch(run_bounded(Model,
                      once(( enum_keys(RawRecs, KCsR, 0, Key0), derived_enum(Preps, KDs, Key0, _),
                             inputs_can_be_legal(PA, PB), with_effects(M:Body, _) )),
                      clause(I, Line)),
                  error(instantiation_error, _),
                  ( TVs \== [] -> rd_error(time_used_outside_rate, clause(I, Line, Desc))
                  ; rd_error(instantiation_error_in_body, clause(I, Line, Desc)) ))
        ->  throw(rd_overlap_found)
        ;   Probe = none )
    ;   Probe = run ),
    % With time(T) in the body, T stays unbound: using it outside the rate
    % (in a guard) raises an instantiation error, reported as such.
    (   Probe == none -> Raw0 = []
    ;   catch(run_bounded(Model,
              findall(Key-Vals-N-Outs,
                      ( enum_keys(RawRecs, KCsR, 0, Key0), derived_enum(Preps, KDs, Key0, Key),
                        inputs_can_be_legal(PA, PB),
                        rec_values(KeyRecs, Vals),
                        raw_outs(Old, Vals, M, Body, o(PVs, PA, PB, PC, PD, PR-TVs), N, Outs) ),
                      Raw0),
              clause(I, Line)),
          error(instantiation_error, _),
          ( TVs \== [] -> rd_error(time_used_outside_rate, clause(I, Line, Desc))
          ; rd_error(instantiation_error_in_body, clause(I, Line, Desc)) )) ),
    statistics(inferences, J1), raw_budget(Model, J1 - J0, clause(I, Line)),
    raw_keep(TabKey, Raw0, Raw),
    forall(( member(_-Outs1, Raw), member(o(_,_,_,_,_,_,Gs1), Outs1) ), no_game_effects(Gs1, clause(I, Line))),
    process_rows(Raw, CT, PassRecs, I-Line-Desc, Rows0, CopySets, Demote),
    (   Demote \== [] -> sort(Demote, Idxs), Result = demote(Idxs)
    ;   consistent_copies(CopySets, PassRecs, Copies, Bad),
        (   Bad \== [] -> Result = demote(Bad)
        ;   exclude([_-[]]>>true, Rows0, Rows1), keysort(Rows1, Rows),
            Result = ok(KCs, Rows, Copies) ) ).

% The raw memo (rd_unfold, clause_entry): the outcomes of the body for each
% tuple of key values, as terms, kept with the clause in the compile cache
% apart from the cell type. An edit to cell/1 changes every code and so
% every case, but rarely what a body gives for given inputs: a clause's
% cases are re-made under the new type with the old outcomes of each tuple
% they share, and the body runs only for tuples it has not seen (the new
% values of a field it reads). A tabulation is known by the clause with its
% patterns as matched (each field a hole), which holes are keys and which
% are passed through (TabKey); a tuple by its key values. Each tuple keeps
% the inferences its run took, which a reuse counts toward the budget.
% rd_raw_old: memo(Assoc) of TabKey to the old pairs Vals-(N-Outs), or off
% (no memo: a tabulation outside a clause's analysis).
raw_memo(T, KeyRecs, PVs, TabKey, Old) :-
    (   nb_current(rd_raw_old, memo(A))
    ->  maplist(rec_vars, KeyRecs, KVs), variant_sha1(T-KVs-PVs, TabKey),
        ( get_assoc(TabKey, A, Pairs) -> ord_list_to_assoc(Pairs, Old) ; Old = none )
    ;   TabKey = none, Old = none ).

% a pass-through field's value in the outcomes: its variable, or a joint
% field's list of holes (copied whole when an output has the same list on
% a field of the same type)
pass_value(whole(V, _, _, _), V).
pass_value(joint(Hs, _, _, _, _), Hs).

rec_values([], []).
rec_values([R|Rs], [V|Vs]) :- rec_value(R, V), rec_values(Rs, Vs).
rec_value(whole(V, _, _, _), V).
rec_value(joint(Hs, _, _, _, _), Hs).
rec_value(derived(K, _, _, _), K).

raw_outs(Old, Vals, M, Body, o(PVs, PA, PB, PC, PD, PRT), N, Outs) :-
    (   Old \== none, get_assoc(Vals, Old, N-Kept)
    ->  unkept(Kept, PA, PB, Outs),
        nb_getval(rd_raw_reused, R0), R1 is R0 + N, nb_setval(rd_raw_reused, R1)
    ;   statistics(inferences, I0),
        % (the inputs, which messages alone read, joined to each outcome
        % after: findall would copy them into every one)
        findall(k(PVs, PC, PD, PRT, Gs), with_effects(M:Body, Gs), Ks),
        statistics(inferences, I1), N is I1 - I0,
        unkept(Ks, PA, PB, Outs) ).

% An outcome is kept without its inputs, which the tuple's key values give
% and which only messages read: k(PVs, C, D, Rate-TimeVars, Effects)
kept([], []).
kept([o(PVs, _, _, PC, PD, PRT, Gs)|Os], [k(PVs, PC, PD, PRT, Gs)|Ks]) :- kept(Os, Ks).
unkept([], _, _, []).
unkept([k(PVs, PC, PD, PRT, Gs)|Ks], PA, PB, [o(PVs, PA, PB, PC, PD, PRT, Gs)|Os]) :- unkept(Ks, PA, PB, Os).

% the reused tuples' inferences count as if they had run: toward the
% clause's limit and the compile's
raw_budget(Model, Actual, What) :-
    nb_getval(rd_raw_reused, R),
    (   R =:= 0 -> true
    ;   Model = model(_, _, _, MOpts, _),
        ( memberchk(inference_limit(Lim), MOpts) -> true ; Lim = 50_000_000 ),
        ( Actual + R =< Lim -> true ; rd_error(compile_budget_exceeded, What-Lim) ),
        add_inferences(R, What) ).

% the rows Key-Outs, and the tuples kept for the clause's memo
:- dynamic raw_new/2.
raw_keep(TabKey, Raw0, Raw) :-
    raw_split(Raw0, Raw, Ps0),          % (no findall: it would copy every outcome twice)
    (   TabKey == none -> true
    ;   keysort(Ps0, Ps), retractall(raw_new(TabKey, _)), assertz(raw_new(TabKey, Ps)) ).
raw_split([], [], []).
raw_split([Key-Vals-N-Outs|T], [Key-Outs|R], [Vals-(N-Kept)|P]) :- kept(Outs, Kept), raw_split(T, R, P).

% Models with bonds: a port is a field of its own (rd_type), so the type
% holds some states cell/1 forbids; rows whose inputs cannot be legal are
% skipped, and outputs are checked against cell/1. rd_cell_check: the
% model's module and whether it checks (set per model: unfolding tabulates
% before the analysis does, and the browser compiles one model after
% another).
cell_check_for(Model) :-
    model_module(Model, MM),
    (   nb_current(rd_cell_check, MM-_) -> true
    ;   model_hclauses(Model, hclauses(HCs0, _)),
        ( memberchk(hc(bond_dir(_, _, _, _), _, _), HCs0) -> C = MM ; C = none ),
        nb_setval(rd_cell_check, MM-C) ).
cell_check(C) :- ( nb_current(rd_cell_check, _-C0) -> C = C0 ; C = none ).
inputs_can_be_legal(PA, PB) :-
    (   cell_check(none) -> true
    ;   cell_check(M), legal_state(M, PA), legal_state(M, PB) ).

enum_keys([], [], Key, Key).
enum_keys([R|Rs], [kc(_,_,_,_,St)|Ks], K0, Key) :-
    (   R = whole(V, _, _, CT) -> type_member(CT, V, Code)
    ;   R = joint(Hs, _, _, _, Ts) -> nth0(Code, Ts, Hs) ),
    K1 is K0 + Code*St,
    enum_keys(Rs, Ks, K1, Key).

% Rows0: Key-[o(Rate,CBits,DBits,Gains)], deduplicated (set semantics per
% clause): a clause defines a set of answers, and each distinct answer, with
% its rate and its effects (gain/2, move/1), is an event. Proofs reaching the
% same (C, D) at different rates or with different effects are different
% events: the board sees the sum of their rates, and a firing commits to one,
% with its effects.
process_rows([], _, _, _, [], [], []).
process_rows([Key-Outs|T], CT, PassRecs, Where, [Key-Os|Rows], CopySets, Demote) :-
    foldl(process_outcome(CT, PassRecs, Where), Outs, []-([]-[]), Os0-(CS0-D0)),
    sort(Os0, Os1),                   % one event per distinct answer (set semantics)
    exclude(zero_rate, Os1, Os2),
    maplist(rate_first, Os2, Os),
    process_rows(T, CT, PassRecs, Where, Rows, CS1, D1),
    append(CS0, CS1, CopySets), append(D0, D1, Demote).

zero_rate(o(_,_,R,_)) :- rate_ub(R, U), U =:= 0.
rate_first(o(C,D,R,G), o(R,C,D,G)).

process_outcome(CT, PassRecs, I-Line-Desc, o(PVs, PA, PB, PC, PD, PR-TVs, Gs00), Os-(CS-Dm), [o(Cb,Db,Rate,Gs)|Os]-(CS2-Dm2)) :-
    maplist(bondsym_located(PVs, PassRecs), Gs00, Gs0),
    (   maplist(=('$t'), TVs) -> true
    ;   rd_error(time_variable_bound_in_body, clause(I, Line, Desc)) ),
    (   ( sub_term(X, PC-PD), X == '$t' ) -> rd_error(time_in_output, clause(I, Line, Desc)) ; true ),
    rate_value(PR, I-Line-Desc, PA, PB, Rate),
    % an outcome whose rate reads a key processes it: firing releases the
    % cell's latched taps (rd_codegen, unlatch)
    (   Rate = x(_, RE), sub_term(KX, RE), compound(KX), KX = '$key'(_) -> sort([unlatch|Gs0], Gs) ; Gs = Gs0 ),
    (   encode_top(CT, PC, PVs, c, Cb, CopC), encode_top(CT, PD, PVs, d, Db, CopD)
    ->  (   cell_check(CM), CM \== none, ground(PC-PD), \+ ( legal_output(CM, PC), legal_output(CM, PD) )
        ->  rd_error(illegal_output_state, clause(I, Line, Desc, inputs(PA, PB), outputs(PC, PD)))
        ;   true ),
        append(CopC, CopD, Cops), msort(Cops, CopsS),
        CS2 = [CopsS|CS], Dm2 = Dm
    ;   ( ground(PC-PD) -> rd_error(illegal_output_state, clause(I, Line, Desc, inputs(PA, PB), outputs(PC, PD)))
        ; ( \+ ground(PC-PD), term_variables(PC-PD, OVs),
            term_variables(PVs, PVVs), \+ (member(V, OVs), \+ member_eq(V, PVVs)) ) -> true
        ; rd_error(unbound_output, clause(I, Line, Desc, inputs(PA, PB), outputs(PC, PD))) ),
        term_variables(PC-PD, OVs2),
        % (a joint field first: an output that splits its holes is the
        % likelier cause, and the other fields then stay copies)
        findall(K, ( nth0(K, PVs, PV), term_variables(PV, PVs1), member(V, PVs1), member_eq(V, OVs2) ), Ks0), sort(Ks0, Ks1),
        include([K]>>( nth0(K, PVs, PV), is_list(PV) ), Ks1, KJs),
        ( KJs \== [] -> Ks = KJs ; Ks = Ks1 ),
        Cb = 0, Db = 0, CS2 = CS, append(Ks, Dm, Dm2) ).

% a carried bond whose direction is a pass-through field: the field's place
% (bondsym(From, Src, Off, FieldCT, End, To, M, Kind))
% (PVs: the outcome's pass-through variables, copied with it by findall)
bondsym_located(PVs, PassRecs, bondsym(From, V, End, To, M, Kind), bondsym(From, Src, Off, FCT, End, To, M, Kind)) :- !,
    (   nth0(K, PVs, V1), V1 == V, nth0(K, PassRecs, whole(_, Src, Off, FCT)) -> true
    ;   rd_error(carried_port_not_a_field, bondsym(From, End, To)) ).
bondsym_located(_, _, G, G).

% (a number, the common case, goes straight to the last clause's test)
rate_value(PR, I-Line-Desc, PA, PB, Rate) :-
    number(PR), !,
    Rate is float(PR),
    ( Rate >= 0, Rate < inf -> true
    ; rd_error(rate_not_finite_nonnegative, clause(I, Line, Desc, inputs(PA,PB), Rate)) ).
% sinusoidal/3 is expanded to a cosine first
rate_value(PR0, Where, PA, PB, Rate) :-
    ground(PR0), sub_term(X, PR0), compound(X), X = sinusoidal(_, _, _), !,
    texpr_desugar(PR0, PR), rate_value(PR, Where, PA, PB, Rate).
% declared basis functions: linear use checked, definitions substituted
rate_value(PR0, I-Line-Desc, PA, PB, Rate) :-
    ground(PR0), has_basis(PR0), !,
    (   basis_linear(PR0) -> true
    ;   rd_error(basis_not_linear, clause(I, Line, Desc, inputs(PA,PB), PR0)) ),
    nb_getval(rd_time_bases, Defs), expand_basis(PR0, Defs, PR),
    rate_value(PR, I-Line-Desc, PA, PB, Rate).
rate_value(PR, I-Line-Desc, PA, PB, Rate) :-
    ground(PR), sub_term(X, PR), ( X == '$t' ; X == '$idle' ; compound(X), ( X = '$in'(_) ; X = '$key'(_) ) ), !,
    texpr_check(PR, clause(I, Line, Desc)),
    texpr_bounds(PR, Lo, Hi),
    (   Lo \== ninf, Lo >= 0 -> true
    ;   rd_error(time_rate_may_be_negative, clause(I, Line, Desc, inputs(PA,PB), PR, lower(Lo))) ),
    (   Hi \== inf -> true
    ;   rd_error(time_rate_unbounded, clause(I, Line, Desc, inputs(PA,PB), PR)) ),
    U is float(Hi),
    ( U =:= 0 -> Rate = 0.0 ; Rate = x(U, PR) ).
rate_value(PR, I-Line-Desc, PA, PB, Rate) :-
    (   number(PR) -> R0 = PR
    ;   ground(PR), catch(R0 is PR, _, fail) -> true
    ;   rd_error(rate_not_numeric, clause(I, Line, Desc, inputs(PA,PB), PR)) ),
    Rate is float(R0),
    ( Rate >= 0, Rate < inf -> true
    ; rd_error(rate_not_finite_nonnegative, clause(I, Line, Desc, inputs(PA,PB), Rate)) ).


% An output state's code, kept for a ground state (its copies are none)
% while the cell type is the same: the outcomes of a clause give the same
% new states over and over. So is whether it is legal, in a model with
% bonds. (enc_memo(Hash, Term, b(Bits, Copies) | bad), legal_memo(Hash,
% Module-Term, Bool); forgotten at the start of each model's analysis,
% rd_unfold model_ir/5, which has one cell type)
:- dynamic enc_memo/3, legal_memo/3.
encode_top(CT, T, PVs, Dst, Bits, Copies) :-
    (   ground(T)
    ->  term_hash(T, H),
        (   enc_memo(H, T1, R0), T1 == T -> true
        ;   ( encode_out(CT, T, PVs, 0, Dst, B1, C1) -> R0 = b(B1, C1) ; R0 = bad ), assertz(enc_memo(H, T, R0)) ),
        R0 = b(Bits, Copies)
    ;   encode_out(CT, T, PVs, 0, Dst, Bits, Copies) ).
encode_reset :- retractall(enc_memo(_, _, _)), retractall(legal_memo(_, _, _)).
legal_output(M, T) :-
    term_hash(M-T, H),
    (   legal_memo(H, MT, R), MT == M-T -> true
    ;   ( legal_state(M, T) -> R = true ; R = false ), assertz(legal_memo(H, M-T, R)) ),
    R == true.

%% encode_out(+CT, +Term, +PassVars, +Off, +Dst, -Bits, -Copies)
%  Encode an output term whose only variables are pass-through variables.
%  Each such variable must sit exactly on a field; it yields a copy op
%  cp(VarIndex, Dst, DstOff, DstCT).
encode_out(CT, T, PVs, Off, Dst, 0, [cp(K, Dst, Off, CT)]) :- var(T), !,
    nth0(K, PVs, V), V == T, !.
% a carried port: the input field V through the direction map of carry/2
encode_out(CT, T, PVs, Off, Dst, 0, [mp(K, Dst, Off, CT, map(From, To, M))]) :-
    compound(T), T = '$cmap'(V, From, To, M), !,
    nth0(K, PVs, V1), V1 == V, !.
encode_out(ct(_, TagW, Alts), T, PVs, Off, Dst, Bits, Copies) :-
    functor(T, TN, TA),
    alt_with_functor(Alts, TN, TA, 0, I, Alt),
    alt_holes_copy(Alt, S, Fs),
    subsumes_term(S, T), S = T,
    foldl(encode_field(PVs, Off, TagW, Dst), Fs, 0-[], B0-Copies),
    !,
    Bits is B0 \/ (I << Off).

encode_field(PVs, Off, TagW, Dst, fld(Hs, FOff, FT), B0-C0, B-C) :-
    Abs is Off + TagW + FOff,
    (   FT = sub(CT2), Hs = [H]
    ->  encode_out(CT2, H, PVs, Abs, Dst, B1, C1), B is B0 \/ B1, append(C0, C1, C)
    ;   FT = joint(_, Ts), ground(Hs), joint_index(Ts, Hs, J)
    ->  B is B0 \/ (J << Abs), C = C0
    ;   FT = joint(_, _), nth0(K, PVs, PV), PV == Hs
    ->  B = B0, append(C0, [cp(K, Dst, Abs, FT)], C) ).

% All outcomes must copy the same pass-through fields to the same places, and
% each copy must preserve type (identical value set, identical encoding).
consistent_copies([], _, [], []) :- !.
consistent_copies([First|Rest], PassRecs, Copies, Bad) :-
    maplist(copy_key, First, FirstKey),
    % (each distinct list once: the outcomes of a case mostly copy alike)
    copy_keys(Rest, Keys0), sort(Keys0, Keys),
    findall(K, ( member(OtherKey, Keys),
                 OtherKey \== FirstKey,
                 ( member(C, FirstKey) ; member(C, OtherKey) ), arg(1, C, K) ), Bad1),
    findall(K, ( member(cp(K,_,_,DstCT), First), nth0(K, PassRecs, R), pass_type(R, SrcCT),
                 \+ SrcCT =@= DstCT ), Bad2),
    append(Bad1, Bad2, Bad0), sort(Bad0, Bad),
    findall(Cp, ( member(C0, First), located_copy(C0, PassRecs, Cp) ), Copies).
% a pass-through field's type, as an output field's (a joint field's type
% is its width and tuples)
pass_type(whole(_, _, _, CT), CT).
pass_type(joint(_, _, _, W, Ts), joint(W, Ts)).
copy_keys([], []).
copy_keys([Cs|Css], [Ks|Kss]) :- copy_key_list(Cs, Ks), copy_keys(Css, Kss).
copy_key_list([], []).
copy_key_list([C|Cs], [K|Ks]) :- copy_key(C, K), copy_key_list(Cs, Ks).
copy_key(cp(K, D, O, _), cp(K, D, O)).
copy_key(mp(K, D, O, _, Map), mp(K, D, O, Map)).
located_copy(cp(K, Dst, DOff, _), PassRecs, cp(Src, SOff, W, Dst, DOff)) :-
    nth0(K, PassRecs, R),
    (   R = whole(_, Src, SOff, SCT) -> ct_width(SCT, W)
    ;   R = joint(_, Src, SOff, W, _) ).
% a computed copy: the source field's code through a table of 16 four-bit
% entries packed in an i64 (15: the outcome cannot happen)
located_copy(mp(K, Dst, DOff, DCT, Map), PassRecs, mp(Src, SOff, W, Dst, DOff, DW, Packed)) :-
    nth0(K, PassRecs, whole(_, Src, SOff, SCT)), ct_width(SCT, W), ct_width(DCT, DW),
    port_map_table(SCT, DCT, Map, Packed).

%% ---------------------------------------------------------------------------
%% Uniformization bound M >= max over (A,B) of the total outgoing hazard
%% (identity outcomes included, as the kernel cannot skip them for free).
%%
%% Each case contributes, for every pair (IA,IB) of top-level alternatives of A
%% and B, the largest row total among rows consistent with that pair. Cases are
%% summed per pair, but only within groups that are pairwise compatible on
%% their mask tests: for any (A,B) the cases whose tests pass are pairwise
%% compatible, so  max_c sum_{c' compatible with c}  is a valid bound.
%% Per pair, c and c' range only over the cases with a positive value there
%% (the cases L_p): if the passing cases P meet L_p, any c in their
%% intersection bounds the total, and otherwise the total is 0. Entries are
%% indexed by what they name: both sides c(A,B), one side a(A) or b(B) (the
%% other is any), or neither; L_p for p = (A,B) is the union of c(A,B),
%% a(A), b(B) and the all entries. Only pairs whose L_p can differ are
%% visited: those with a c entry, those with an a or b entry paired with a
%% value no entry names (none), the cross pairs of a and b entries, and
%% (none, none). This costs about sum_p |L_p|^2 instead of cases^2 x pairs
%% (268 million steps for 256 random rules on 64 states).

%% ---------------------------------------------------------------------------
%% Directions (r/6). Each direction d has its own clause list (rd_load), and
%% so its own IR. They become one IR whose cases see the direction as three
%% bits of B above the state bits: the kernels pass b | d << 61 to the
%% dispatch. A case that appears identically in every direction (an r/5
%% clause's, or an r/6 clause's that does not depend on d) is kept once,
%% without direction bits. A case that appears identically in a set of
%% directions that some bits of d pick out (the even directions of the
%% Moore world, its orthogonal ones, are those whose lowest bit is 0) is
%% kept once too, testing just those bits. Any other case tests all its
%% direction's bits. Copies into outcomes have the state's width, so the
%% direction never reaches a written state.

dir_shift(61).

merge_direction_irs(IRs, ir(CT, W, Cases, Bound, stats(NCases, TotalEntries, TotalOutcomes))) :-
    IRs = [ir(CT, W, _, _, _)|_],
    dir_shift(Sh),
    % (a state of more than one word keeps the direction's bits free in word
    % 0: rd_type, layout_cell_type)
    ( ( W =< Sh ; W > 64 ) -> true ; rd_error(state_encoding_too_wide_for_directions, bits(W, Sh)) ),
    length(IRs, K),
    findall(H-D, ( nth0(D, IRs, ir(_, _, Cs, _, _)), member(C, Cs), case_hash(C, H) ), HDs0),
    sort(HDs0, HDs), group_pairs_by_key(HDs, HGs),
    findall(H-How, ( member(H-Ds, HGs), dir_set_test(Ds, K, How) ), Hows0),
    list_to_assoc(Hows0, Hows),
    IRs = [ir(_, _, Cs0, _, _)|_],
    findall(C, ( member(C, Cs0), case_hash(C, H), get_assoc(H, Hows, all) ), Common),
    DM is 7 << Sh,
    findall(case(N, I, L, tests(MA, VA, MB1, VB1), KC, R, Cp, Inf),
            ( nth0(D, IRs, ir(_, _, Cs, _, _)), member(case(N, I, L, tests(MA, VA, MB, VB), KC, R, Cp, Inf), Cs),
              case_hash(case(N, I, L, tests(MA, VA, MB, VB), KC, R, Cp, Inf), H), get_assoc(H, Hows, How),
              (   How = cube(M, V, D) -> MB1 is MB \/ (M << Sh), VB1 is VB \/ (V << Sh)
              ;   How == each -> MB1 is MB \/ DM, VB1 is VB \/ (D << Sh) ) ),
            Directed),
    append(Common, Directed, Cases0),
    number_cases(Cases0, 0, Cases),
    length(Cases, NCases),
    aggregate_all(sum(S), (member(C, Cases), case_table_size(C, S)), TotalEntries),
    aggregate_all(sum(N), (member(C, Cases), case_outcome_count(C, N)), TotalOutcomes),
    uniformization_bound(Cases, Bound).

% (by the source clause, not the branch of an unfolding, whose number can
% differ between directions: dir(D), orth(D) unfolds orth(D) into the fact
% for each direction)
case_hash(case(_, I, L, T, KC, R, Cp, Inf), H) :- clause_root(I, I0), variant_sha1(c(I0, L, T, KC, R, Cp, Inf), H).
clause_root(I, I0) :- ( atom(I), sub_atom(I, B, _, _, '.') -> sub_atom(I, 0, B, _, I0) ; I0 = I ), !.

% dir_set_test(+Ds, +K, -How): how a case found in the directions Ds (of
% 0..K-1, ascending) is tested: all (every direction, no test), cube(M, V,
% D0) (exactly the directions d with d /\ M = V, more than one, kept from
% the list of direction D0, the first) or each (a copy for each direction)
dir_set_test(Ds, K, all) :- length(Ds, K), !.
dir_set_test([D0|Ds], K, cube(M, V, D0)) :-
    Ds \== [],
    foldl([D, X0, X1]>>(X1 is X0 \/ (D xor D0)), Ds, 0, Diff),
    M is 7 /\ \ Diff, V is D0 /\ M,
    K1 is K - 1, aggregate_all(count, ( between(0, K1, D), D /\ M =:= V ), N),
    length([D0|Ds], N), !.
dir_set_test(_, _, each).

uniformization_bound([], 0.0) :- !.
uniformization_bound(Cases, Bound) :-
    Cases = [case(_,_,_,_,_,_,_,_)|_],
    maplist(case_top_profile, Cases, Profiles),
    Cs =.. [cs|Cases],
    findall(K-(I-V), ( nth1(I, Profiles, Pr), member(p(A,B,V), Pr), V > 0, entry_key(A, B, K) ), Es0),
    msort(Es0, Es), group_pairs_by_key(Es, ByKey), list_to_assoc(ByKey, Idx),
    findall(A-B, member(c(A,B)-_, ByKey), P1),
    findall(A-none, member(a(A)-_, ByKey), P2),
    findall(none-B, member(b(B)-_, ByKey), P3),
    findall(A-B, ( member(a(A)-_, ByKey), member(b(B)-_, ByKey) ), P4),
    append([P1, P2, P3, P4, [none-none]], Pairs),
    (   aggregate_all(max(S),
        ( member(A-B, Pairs),
          findall(IV, ( member(K, [c(A,B), a(A), b(B), all]), get_assoc(K, Idx, IVs0), member(IV, IVs0) ), L0),
          msort(L0, L1), max_per_case(L1, L),
          member(I-_, L), arg(I, Cs, C),
          aggregate_all(sum(X), ( member(I2-X, L), arg(I2, Cs, C2), compatible(C, C2) ), S) ),
        Bound0)
    ->  Bound is float(Bound0) ; Bound = 0.0 ).        % (max fails when there is nothing)

entry_key(A, B, K) :-
    (   A \== any, B \== any -> K = c(A,B)
    ;   A \== any -> K = a(A)
    ;   B \== any -> K = b(B)
    ;   K = all ).

% several entries of one case at a pair: its largest (as profile_value/4)
max_per_case([], []).
max_per_case([I-V|T], Out) :-
    (   T = [I2-V2|T2], I2 == I -> V3 is max(V, V2), max_per_case([I-V3|T2], Out)
    ;   Out = [I-V|Out1], max_per_case(T, Out1) ).

concrete_pairs(Ps0, Ps) :-
    findall(A, (member(A-_, Ps0), A \== any), As0), sort(As0, As1),
    findall(B, (member(_-B, Ps0), B \== any), Bs0), sort(Bs0, Bs1),
    ( As1 == [] -> As = [any] ; As = As1 ),
    ( Bs1 == [] -> Bs = [any] ; Bs = Bs1 ),
    findall(A-B, (member(A, As), member(B, Bs)), Ps).

profile_value(Profile, IA, IB, X) :-
    aggregate_all(max(V), ( member(p(A,B,V), Profile),
                            (A == any ; IA == any ; A == IA),
                            (B == any ; IB == any ; B == IB) ), X0),
    !, X = X0.
profile_value(_, _, _, 0).

% (a clause lowered to code: the largest sum of its rates over an arm, for
% the alternatives its tests give)
case_top_profile(case(_,_,_,tests(MA,VA,MB,VB),_,code(cspec(_, _, _, B), _),_,_), [p(IA,IB,B)]) :- !,
    top_alt(a, MA, VA, [], 0, IA), top_alt(b, MB, VB, [], 0, IB).
case_top_profile(case(_,_,_,tests(MA,VA,MB,VB),KCs,Rows,_,_), Profile) :-
    findall(p(IA,IB,T),
            ( member(Key-Os, Rows),
              top_alt(a, MA, VA, KCs, Key, IA),
              top_alt(b, MB, VB, KCs, Key, IB),
              aggregate_all(sum(U), (member(o(R,_,_,_), Os), rate_ub(R, U)), T) ),
            Ps0),
    msort(Ps0, Ps1), max_per_pair(Ps1, Profile).

max_per_pair([], []).
max_per_pair([p(A,B,V)|T], Out) :-
    ( T = [p(A2,B2,V2)|T2], A2 == A, B2 == B -> V3 is max(V,V2), max_per_pair([p(A,B,V3)|T2], Out)
    ; Out = [p(A,B,V)|Out1], max_per_pair(T, Out1) ).

compatible(case(_,_,_,tests(MA1,VA1,MB1,VB1),_,_,_,_), case(_,_,_,tests(MA2,VA2,MB2,VB2),_,_,_,_)) :-
    (VA1 xor VA2) /\ MA1 /\ MA2 =:= 0,
    (VB1 xor VB2) /\ MB1 /\ MB2 =:= 0.

% The top-level alternative of side Src implied by the case tests or by a key
% component that covers the whole cell; otherwise any.
top_alt(Src, M, V, KCs, Key, IA) :-
    nb_getval(rd_top_tag_mask, TM),
    (   TM =:= 0 -> IA = any
    ;   M /\ TM =:= TM -> IA is V /\ TM
    ;   member(kc(Src, 0, W, R, St), KCs), nb_getval(rd_width, W)
    ->  IA is ((Key // St) mod R) /\ TM
    ;   IA = any ).

%% ---------------------------------------------------------------------------
%% Reference interpreter for the IR (used to check the IR against rd_ref)

ir_outcomes(ir(CT, _, Cases, _, _), A, B, Channels) :-
    findall((C-D)-R,
            ( member(case(_,_,_,tests(MA,VA,MB,VB),KCs,Rows,Copies,_), Cases),
              A /\ MA =:= VA, B /\ MB =:= VB,
              foldl({A,B}/[KC,K0,K1]>>(kc_digit(KC, A, B, X), kc_stride(KC, St), K1 is K0 + X*St), KCs, 0, Key),
              memberchk(Key-Os, Rows),
              member(o(R0, Cb, Db, _), Os),
              ( nb_current(rd_time, Tnow) -> true ; Tnow = 0.0 ), rate_at(R0, Tnow, R), R > 0,
              apply_copies(Copies, c, A, B, Cb, Cc),
              apply_copies(Copies, d, A, B, Db, Dc),
              dir_shift(Sh), B0 is B /\ \ (7 << Sh),           % (b without direction bits, r/6)
              \+ (Cc =:= A, Dc =:= B0),
              decode(CT, Cc, C), decode(CT, Dc, D) ),
            Ps),
    keysort(Ps, Sorted), group_pairs_by_key(Sorted, Groups),
    maplist([K-Rs, K-S]>>sum_list(Rs, S), Groups, Channels).

src(a, A, _, A).
src(b, _, B, B).

apply_copies(Copies, Dst, A, B, Bits0, Bits) :-
    foldl({Dst,A,B}/[Cp,X0,X1]>>(
              Cp = cp(S,SO,W,D,DO), D == Dst -> src(S,A,B,V), X1 is X0 \/ (((V >> SO) /\ ((1<<W)-1)) << DO) ; X1 = X0),
          Copies, Bits0, Bits).

%% ---------------------------------------------------------------------------

print_ir_summary(ir(CT, W, Cases, Bound, stats(NC, Entries, Outs))) :-
    ct_count(CT, NStates),
    format('cell type: ~D legal states in ~w bits~n', [NStates, W]),
    print_type(CT, 2),
    format('~w residual cases, ~D table entries, ~D stored outcomes, uniformization bound M = ~4g~n',
           [NC, Entries, Outs, Bound]),
    forall(member(case(Id,I,Line,_,KCs,Rows,Copies,info(Desc,KN,DN)), Cases),
           ( case_table_size(case(Id,I,Line,_,KCs,Rows,Copies,_), Size),
             length(Rows, NR),
             aggregate_all(max(L), (member(_-Os,Rows), length(Os,L)), MaxL),
             include([C]>>(C = cp(_,_,_,_,_)), Copies, CpOnly), length(CpOnly, NCp),
             format('  case ~w  clause ~w (line ~w): ~w~n', [Id, I, Line, Desc]),
             format('      key ~w  table ~D (~D nonempty)  max outcomes/row ~w  copies ~w~n',
                    [KN, Size, NR, MaxL, NCp]),
             ( DN == [] -> true ; format('      demoted to key: ~w~n', [DN]) ) )).

%% Carried ports: the direction maps of carry/2 ---------------------------
%
% A carried bond's partner sits at the source cell plus the old direction
% D0; seen from the cell that receives the bond it is at D0 + pos(From) -
% pos(To), which must be a direction D1 the receiving port can hold, and
% must not be either cell of the pair. port_map_table(SrcCT, DstCT, Map, P):
% for each code of the source field, the code of the destination field (4
% bits each, 15 where the outcome cannot happen), packed in P. null stays
% null.
port_map_table(SCT, DCT, map(From, To, M), Packed) :-
    nb_getval(rd_world_offs, Offs),
    ct_width(SCT, SW), ct_width(DCT, DW),
    ( SW =< 4, DW =< 4 -> true ; rd_error(port_field_too_wide, widths(SW, DW)-'a carried port field may use at most 4 bits') ),
    NS is 1 << SW, NS1 is NS - 1,
    findall(E, ( between(0, NS1, C),
                 (   catch(decode(SCT, C, V), _, fail)
                 ->  ( carried_value(V, From, To, M, Offs, V1), catch(encode(DCT, V1, E0), _, fail) -> E = E0 ; E = 15 )
                 ;   E = 15 ) ), Es),
    foldl([E, I-P0, I1-P1]>>(P1 is P0 \/ (E << (4 * I)), I1 is I + 1), Es, 0-0, _-P1),
    length(Es, N), N1 is 16 - N, Fill is ((1 << (4 * N1)) - 1) << (4 * N),
    Packed is P1 \/ Fill.

carried_value(null, _, _, _, _, null) :- !.
carried_value(D0, From, To, M, Offs, D1) :-
    integer(D0), nth0(D0, Offs, d(OX, OY)), nth0(M, Offs, d(MX, MY)),
    side_xy(From, MX, MY, FX, FY), side_xy(To, MX, MY, TX, TY),
    PX is FX + OX, PY is FY + OY,
    \+ ( PX =:= 0, PY =:= 0 ), \+ ( PX =:= MX, PY =:= MY ),
    VX is PX - TX, VY is PY - TY, nth0(D1, Offs, d(VX, VY)), !.
side_xy(home, _, _, 0, 0).
side_xy(neighbour, MX, MY, MX, MY).
