:- module(rd_site, [ site_tables/3,      % +Model, +CT, -Site (none if no site reactions)
                     site_class_of/4,    % +Site, +CT, +Code, -Class (0: none)
                     site_outcome/4,     % +Site, +Word, +OldCode, -NewCode
                     holes_decode/7      % +CT, +Code, +KnownMask, +Offset, -Term, +Holes0, -Holes
                   ]).

/** <module> Site reactions: one cell changes, at a rate set by its neighbours.

r(A, C, Rate) :- Body changes a single cell from A to C. Its body may call
tally(Pattern, N): N is the number of the cell's neighbours whose state
matches Pattern. Each distinct answer is an event; answers reaching the same
C add. A count runs from 0 to k (the world's degree), so the clauses are
tabulated now, for each site class and each count. A class keys only the
fields site reactions read (see "Site classes" below), and an outcome
copies the rest from the old state, as pair reactions pass fields through.

A model may tally up to three patterns; a row is then a class and a count
for each. The patterns are found by running the bodies: one tallied for the
first time counts 0 until the tabulation is run again with it. Site
reactions have no effects. A rate is
constant, or reads declared basis functions (site_rate/5): it is then
stored as x(U, E), its bound and its expression, and thinned when chosen.
The uniformized kernel runs them (rd_codegen: an attempt whose draw falls
past the pair bound is a site attempt), and so do the direct (constant
rates only) and clocked kernels.

With bonds (bond_dir/4) a site reaction's output must be legal under
cell/1. release(home:P) and carry(home:P, home:Q) make bond fix-ups, run
when the outcome fires (site_program); a port dropped without release
leaves the partner's port dangling until the partner's next carry resets
it (lib/rd_load.pl carry_end).

A rate may be linear in a spike time basis, time_basis(Name, T, spike(P)):
R = A + C G with basis(Name, G). A is an asynchronous rate; C acts at each
spike, at times n P, on the board as it was just before it: a site whose
coefficients total S moves with probability 1 - exp(-S), to an outcome
chosen in proportion to its coefficient (C = inf: it moves surely). That is
synchronous: every site reads the old board, and each writes only itself.

A rate may also read the cell's key and idle indicators (key/2, idle/1:
rd_load). Then the rows are tabulated once for each corner, each indicator
the site clauses read at 0 or 1, and a row's counts end with its corner (bit
j: indicator j of Inds); the kernel finds a site's corner from its mask. An
outcome whose rate read a key carries bit 63 in its new state: the kernel
releases the site's latched taps when it fires (it has processed a key).

Site = site(Pats, K, incs(IncAlts, Incs), Rows, Omax, Ms, Spike, Inds,
classes(ClassAlts, NCl), Copies): Pats, the tallied patterns; IncAlts and
Incs, the neighbor classes (ca(AI, Comps, Base, Size) for each alternative)
and the increment of each, Inc = sum over the patterns j it matches of
(K+1)^(m-1-j), so that a row's index is Class (K+1)^m + the sum of its
neighbors' Incs; Rows, row(Class, Ns, [Word-Rate]) for the rows with
outcomes, Ns the counts in pattern order and Word the outcome (site_row);
Omax, the most outcomes in a row; Ms, the largest row total (Rows: the
asynchronous rates); Spike, none or spike(Period, SRows, SOmax), the
coefficients likewise; Inds, the indicators the rates read ('$idle', then
key names; [] if none); ClassAlts and NCl, the site classes (class 0: no
site reaction matches); Copies, the copy programs ([cp(From, To, Width)]).
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(rd_analyze).
:- use_module(rd_dir).
:- use_module(rd_texpr, [has_basis/1, basis_linear/1]).

site_tables(Model, CT, Site) :-
    % (an infinite coefficient: arithmetic may yield inf while tabulating)
    current_prolog_flag(float_overflow, F0),
    setup_call_cleanup(set_prolog_flag(float_overflow, infinity),
                       site_tables1(Model, CT, Site),
                       set_prolog_flag(float_overflow, F0)).
site_tables1(Model, CT, Site) :-
    model_site_clauses(Model, SCs),
    (   SCs == [] -> Site = none, nb_setval(rd_site_progs, [])
    ;   site_key_ranges(CT, SCs, Ranges0),
        site_tables2(Model, CT, SCs, Ranges0, Site) ).

% The tables for the given key ranges; when an outcome cannot copy a field
% the classes leave open (it moves it to a field of another type), the
% field becomes a key and the tables are made again.
site_tables2(Model, CT, SCs, Ranges, Site) :-
    nb_setval(rd_site_progs, []), nb_setval(rd_site_copies, []),
    catch(site_tables3(Model, CT, SCs, Ranges, Site0), rd_site_demote(AI, R), true),
    (   var(AI) -> Site = Site0
    ;   selectchk(AI-Rs, Ranges, Rest), \+ memberchk(R, Rs)
    ->  site_tables2(Model, CT, SCs, [AI-[R|Rs]|Rest], Site)
    ;   rd_error(site_copy_not_possible, R) ).

site_tables3(Model, CT, SCs, Ranges, Site) :-
    model_module(Model, M), model_degree(Model, K),
    site_classes(CT, Ranges, ClassAlts, NCl, Classes),
    nb_setval(rd_site_corner, []), nb_setval(rd_site_seen, []),
    site_fixpoint(Model, M, CT, SCs, Classes, K, [], Pats, RowsD),
    % the indicators the rates read: then the rows for each corner
    nb_getval(rd_site_seen, Seen0), sort(Seen0, Seen),
    ( selectchk('$idle', Seen, Keys) -> Inds = ['$idle'|Keys] ; Inds = Seen ),
    (   Inds == [] -> Rows0 = RowsD
    ;   length(Inds, NI), NC1 is (1 << NI) - 1,
        findall(row(C, Ns1, Os), ( between(0, NC1, Cn),
                                   findall(I-V, ( nth0(J, Inds, I), V is (Cn >> J) /\ 1 ), Vals),
                                   nb_setval(rd_site_corner, Vals),
                                   site_fixpoint(Model, M, CT, SCs, Classes, K, Pats, _, RowsC),
                                   member(row(C, Ns, Os), RowsC), append(Ns, [Cn], Ns1) ), Rows0),
        nb_setval(rd_site_corner, []) ),
    findall(row(C, Ns, As), ( member(row(C, Ns, Os), Rows0), findall(X-R, member(X-R-_, Os), As0),
                              exclude([_-R]>>(site_ub(R, U), U =:= 0), As0, As), As \== [] ), Rows),
    findall(row(C, Ns, Bs), ( member(row(C, Ns, Os), Rows0), findall(X-Q, member(X-_-Q, Os), Bs0),
                              exclude([_-Q]>>(Q =:= 0), Bs0, Bs), Bs \== [] ), SRows),
    spike_basis(Model, M, SCs, SRows, Spike0),
    inc_classes(CT, Pats, K, IncAlts, Incs),
    max_or(L, ( member(row(_, _, Os), Rows), length(Os, L) ), 0, Omax),
    max_or(T, ( member(row(_, _, Os), Rows), foldl([_-X, A0, A1]>>(site_ub(X, UX), A1 is A0 + UX), Os, 0, T) ), 0, Ms),
    (   Spike0 = period(Per)
    ->  max_or(L2, ( member(row(_, _, Os), SRows), length(Os, L2) ), 0, SOmax), Spike = spike(Per, SRows, SOmax)
    ;   Spike = none ),
    nb_getval(rd_site_copies, Copies),
    Site = site(Pats, K, incs(IncAlts, Incs), Rows, Omax, Ms, Spike, Inds, classes(ClassAlts, NCl), Copies).

%% ---------------------------------------------------------------------------
%% Site classes. A site's row is found from its class and its neighbours'
%% counts. The class of a state is its top-level alternative and the values
%% of the fields some site clause for that alternative reads (a key of the
%% clause, as rd_analyze classifies a pair reaction's fields, or a field its
%% pattern tests); the other fields are left open, and an outcome copies
%% them from the old state (or drops them). So a class stands for many
%% states, and wide states keep small tables.

% Ranges: AI-[r(Offset, Width, kc(Radix) | test)] for each alternative some
% site clause can match
site_key_ranges(CT, SCs, Ranges) :-
    CT = ct(_, TagW, Alts), length(Alts, NA), NA1 is NA - 1,
    TM is (1 << TagW) - 1, NotTM is \TM,
    findall(AI-R, ( member(sc(H, B, _), SCs), copy_term(H-B, r(PA, PC, PR)-B1),
                    rd_analyze:match(PA, CT, 0, a, Tests, Recs),
                    rd_analyze:combine_tests(Tests, a, MA, VA),
                    rd_analyze:classify(Recs, B1, PR, PC, none, KeyRecs, _),
                    between(0, NA1, AI), ( MA /\ TM =:= 0 -> true ; VA /\ TM =:= AI ),
                    (   member(KR, KeyRecs), rd_analyze:key_comp(KR, kc(_, O, Wd, Rx, _)), R = r(O, Wd, kc(Rx))
                    ;   M1 is MA /\ NotTM, rd_dir:mask_runs(M1, Runs), member(O-Wd, Runs), R = r(O, Wd, test)
                    ;   R = none ) ), Ps),
    findall(AI-Rs, ( between(0, NA1, AI), memberchk(AI-_, Ps),
                     findall(R, ( member(AI-R, Ps), R \== none ), Rs0), sort(Rs0, Rs) ), Ranges).

% Classes, numbered from 1 (0: a state no site clause matches):
% cls(Index, AI, State, Holes), AI its alternative, State the class's states as a term whose open
% fields are variables, Holes h(Vars, Offset, FieldType) for each open field;
% ClassAlts, ca(AI, Comps, Base, Size) for each alternative with classes
site_classes(CT, Ranges, ClassAlts, NCl, Classes) :-
    CT = ct(_, TagW, _),
    TM is (1 << TagW) - 1,
    foldl([AI-Rs, B0-As0, B1-[ca(AI, Comps, B0, Size)|As0]]>>(
              rd_dir:coalesce_ranges(Rs, Comps),
              foldl([k(_,_,_,R,_), P0, P1]>>(P1 is P0 * R), Comps, 1, Size),
              B1 is B0 + Size ),
          Ranges, 1-[], NCl-ClassAlts0),
    reverse(ClassAlts0, ClassAlts),
    ( NCl =< 1 << 20 -> true ; rd_error(site_classes_over_budget, NCl) ),
    findall(cls(Ix, AI, S, Hs),
            ( member(ca(AI, Comps, Base, Size), ClassAlts), S1 is Size - 1,
              findall(O-Wd, member(k(_, O, Wd, _, _), Comps), OWs),
              foldl([O-Wd, K0, K1]>>(K1 is K0 \/ (((1 << Wd) - 1) << O)), OWs, TM, Known),
              between(0, S1, Key), rd_dir:key_word(Comps, Key, 0, A0), A is A0 \/ AI,
              Ix is Base + Key,
              holes_decode(CT, A, Known, 0, S, [], Hs) ), Classes).

% holes_decode(+CT, +Code, +KnownMask, +Offset, -Term, +Holes0, -Holes): the
% term of the code's known bits, its open fields variables (fails if a
% known part is not a legal code)
holes_decode(ct(_, TagW, Alts), A, Known, Off, T, H0, H) :-
    I is (A >> Off) /\ ((1 << TagW) - 1), nth0(I, Alts, Alt),
    alt_holes_copy(Alt, T, Fs),
    foldl(holes_field(A, Known, Off, TagW), Fs, H0, H).
holes_field(A, Known, Off, TagW, fld(Hs, FOff, FT), H0, H) :-
    Abs is Off + TagW + FOff, field_type_width(FT, Wd), FM is ((1 << Wd) - 1) << Abs,
    (   Wd =:= 0 -> H = H0, ( FT = sub(CT2) -> Hs = [X], holes_decode(CT2, A, Known, Abs, X, [], []) ; FT = joint(_, [Hs]) )
    ;   FM /\ Known =:= FM
    ->  V is (A >> Abs) /\ ((1 << Wd) - 1),
        (   FT = sub(CT2) -> Hs = [X], holes_decode(CT2, A, Known, Abs, X, H0, H)
        ;   FT = joint(_, Tuples), nth0(V, Tuples, Hs), H = H0 )
    ;   FM /\ Known =:= 0 -> H = [h(Hs, Abs, FT)|H0]
    ;   FT = sub(CT2) -> Hs = [X], holes_decode(CT2, A, Known, Abs, X, H0, H)
    ;   rd_error(site_class_splits_a_field, field(Abs, Wd)) ).

% holes_encode(+CT, +Term, +Off, -Bits, +Holes0, -Holes): an output's code,
% its open fields (variables) left 0 and listed as h(Vars, Offset, FieldType)
holes_encode(ct(_, TagW, Alts), T, Off, Bits, H0, H) :-
    nth0(I, Alts, alt(S0, Fs0, _)), copy_term(S0-Fs0, S-Fs), subsumes_term(S, T), S = T, !,
    B0 is I << Off,
    foldl(holes_enc_field(Off, TagW), Fs, B0-H0, Bits-H).
holes_enc_field(Off, TagW, fld(Hs, FOff, FT), B0-H0, B-H) :-
    Abs is Off + TagW + FOff,
    (   FT = sub(CT2), Hs = [X], nonvar(X) -> holes_encode(CT2, X, Abs, B1, H0, H), B is B0 \/ B1
    ;   ground(Hs), FT = joint(_, Tuples) -> joint_index(Tuples, Hs, V), B is B0 \/ (V << Abs), H = H0
    ;   ground(Hs), FT = sub(CT2), Hs = [X] -> encode(CT2, X, V), B is B0 \/ (V << Abs), H = H0
    ;   B = B0, H = [h(Hs, Abs, FT)|H0] ).

% An output's code and its copy program (an index in rd_site_copies, 0 for
% none): each open field of the output must be an open field of the class's
% state, of the same type; otherwise that field of the state becomes a key
out_code(CT, AI, SHs, L, C, Code, Cp) :-
    (   holes_encode(CT, C, 0, Code, [], CHs) -> true ; rd_error(site_output_not_a_state, line(L, C)) ),
    maplist(copy_op(AI, SHs, L, C), CHs, Ops0), msort(Ops0, Ops),
    (   Ops == [] -> Cp = 0
    ;   nb_getval(rd_site_copies, Cs0),
        ( nth1(Cp, Cs0, Q), Q == Ops -> true ; append(Cs0, [Ops], Cs1), nb_setval(rd_site_copies, Cs1), length(Cs1, Cp) ),
        ( Cp < 1 << 15 -> true ; rd_error(site_copy_programs_over_budget, Cp) ) ).
copy_op(AI, SHs, L, C, h(Vs, DOff, DFT), cp(SOff, DOff, Wd)) :-
    (   member(h(SVs, SOff, SFT), SHs), SVs == Vs
    ->  ( SFT == DFT -> field_type_width(SFT, Wd) ; open_key(AI, SOff, SFT) )
    ;   member(h(SVs, SOff, SFT), SHs), member(V, Vs), member(SV, SVs), V == SV
    ->  open_key(AI, SOff, SFT)
    ;   rd_error(site_output_not_a_state, line(L, C)) ).
open_key(AI, Off, FT) :-
    field_type_width(FT, Wd), field_type_maxcode(FT, Mx), R is Mx + 1,
    throw(rd_site_demote(AI, r(Off, Wd, kc(R)))).

% The class of a state code, as the kernel finds it (site_class: rd_codegen)
site_class_of(Site, ct(_, TagW, _), Code, Class) :-
    arg(9, Site, classes(ClassAlts, _)),
    AI is Code /\ ((1 << TagW) - 1),
    (   memberchk(ca(AI, Comps, Base, Size), ClassAlts)
    ->  foldl([k(_, O, Wd, _, St), K0, K1]>>(K1 is K0 + ((Code >> O) /\ ((1 << Wd) - 1)) * St), Comps, 0, Key),
        ( Key < Size -> Class is Base + Key ; Class = 0 )
    ;   Class = 0 ).

% An outcome word applied to the old state: its code with the open fields
% copied (the program bits and bit 63 dropped)
site_outcome(Site, Word, Old, New) :-
    arg(10, Site, Copies),
    ( Word = sw(New0, Mt) -> Cp is (Mt >> 48) /\ 32767 ; Cp is (Word >> 48) /\ 32767, New0 is Word /\ 0xFFFFFFFF ),
    (   Cp =:= 0 -> New = New0
    ;   nth1(Cp, Copies, Ops),
        foldl([cp(F, T, Wd), A0, A1]>>(A1 is A0 \/ (((Old >> F) /\ ((1 << Wd) - 1)) << T)), Ops, New0, New) ).

%% ---------------------------------------------------------------------------
%% Neighbour increments. A neighbour adds, to a site's row index, the sum
%% over the patterns j it matches of (K+1)^(m-1-j); it is found from the
%% neighbour's class for the patterns: its alternative and the fields some
%% pattern tests or names twice. IncAlts: ca(AI, Comps, Base, Size) for every
%% alternative; Incs: the increment of each class, in class order.
inc_classes(CT, Pats, K, IncAlts, Incs) :-
    CT = ct(_, TagW, Alts), length(Alts, NA), NA1 is NA - 1,
    TM is (1 << TagW) - 1, NotTM is \TM,
    findall(AI-R, ( member(P0, Pats), copy_term(P0, P),
                    rd_analyze:match(P, CT, 0, n, Tests, Recs),
                    rd_analyze:combine_tests(Tests, n, MA, VA),
                    between(0, NA1, AI), ( MA /\ TM =:= 0 -> true ; VA /\ TM =:= AI ),
                    (   member(Rc, Recs), pattern_key(Rc, Recs), rd_analyze:key_comp(Rc, kc(_, O, Wd, Rx, _)), R = r(O, Wd, kc(Rx))
                    ;   M1 is MA /\ NotTM, rd_dir:mask_runs(M1, Runs), member(O-Wd, Runs), R = r(O, Wd, test) ) ), Ps),
    findall(AI-Rs, ( between(0, NA1, AI), findall(R, member(AI-R, Ps), Rs0), sort(Rs0, Rs) ), Ranges),
    foldl([AI-Rs, B0-As0, B1-[ca(AI, Comps, B0, Size)|As0]]>>(
              rd_dir:coalesce_ranges(Rs, Comps),
              foldl([k(_,_,_,R,_), P0, P1]>>(P1 is P0 * R), Comps, 1, Size),
              B1 is B0 + Size ),
          Ranges, 0-[], NIc-IncAlts0),
    reverse(IncAlts0, IncAlts),
    ( NIc =< 1 << 20 -> true ; rd_error(site_neighbour_classes_over_budget, NIc) ),
    length(Pats, NP),
    findall(Inc, ( member(ca(AI, Comps, _, Size), IncAlts), S1 is Size - 1,
                   findall(O-Wd, member(k(_, O, Wd, _, _), Comps), OWs),
                   foldl([O-Wd, K0, K1]>>(K1 is K0 \/ (((1 << Wd) - 1) << O)), OWs, TM, Known),
                   between(0, S1, Key), rd_dir:key_word(Comps, Key, 0, A0), A is A0 \/ AI,
                   (   holes_decode(CT, A, Known, 0, S, [], _)
                   ->  foldl([P, J0-I0, J1-I1]>>( J1 is J0 + 1,
                                 ( \+ S \= P -> I1 is I0 + (K + 1) ** (NP - 1 - J0) ; I1 = I0 ) ),
                             Pats, 0-0, _-Inc0),
                       Inc is integer(Inc0)
                   ;   Inc = 0 ) ), Incs).

% a field a pattern constrains: one it gives a value (in part) or names twice
pattern_key(whole(V, _, _, _), Recs) :- !, ( nonvar(V) -> true ; rec_var_twice(V, Recs) ).
pattern_key(joint(Hs, _, _, _, _), Recs) :-
    ( \+ rd_analyze:is_set_of_vars(Hs) -> true ; member(V, Hs), rec_var_twice(V, Recs) ), !.
rec_var_twice(V, Recs) :-
    findall(x, ( member(R, Recs), rd_analyze:rec_vars(R, Vs), member(X, Vs), X == V ), [_, _|_]).

%% ---------------------------------------------------------------------------

% Tabulate with the patterns known so far; a body that tallies a new one
% counts it 0, and the tabulation is run again with it.
site_fixpoint(Model, M, CT, SCs, Classes, K, Pats0, Pats, Rows) :-
    length(Pats0, NP0),
    findall(row(Ix, Ns, Outs)-New,
            ( member(cls(Ix, AI, S, Hs), Classes), legal_state(M, S),
              length(Ns, NP0), maplist({K}/[N]>>between(0, K, N), Ns),
              site_row(Model, M, CT, SCs, AI, S, Hs, Pats0, Ns, Outs, New) ),
            RowsNew),
    findall(P, ( member(_-New, RowsNew), member(P, New) ), P1),
    append(Pats0, P1, P2), variants(P2, Pats1),
    length(Pats1, NP1),
    ( NP1 =< 3 -> true ; rd_error(site_reactions_tally_at_most_three_patterns, Pats1) ),
    (   NP1 > NP0 -> site_fixpoint(Model, M, CT, SCs, Classes, K, Pats1, Pats, Rows)
    ;   Pats = Pats0, findall(R, ( member(R-_, RowsNew), R = row(_, _, Os), Os \== [] ), Rows) ).

max_or(X, G, Default, Max) :-
    ( aggregate_all(max(X), G, M0) -> Max = M0 ; Max = Default ).

% The outcomes of the class S (alternative AI, open fields Hs) with counts
% Ns for patterns Pats: [Word-Rate-Coef], distinct answers adding per new
% state, identities and zero rates left out; New, patterns tallied that are
% not among Pats. Word: the new state's code (open fields 0), the bond
% fix-up program in bits 32..47, the copy program in bits 48..62, and bit
% 63 when an answer reaching it read a key; for a state of more than 32
% bits, sw(Code, Meta), the code apart from those bits (long_sites/1).
site_row(Model, M, CT, SCs, AI, S, Hs, Pats, Ns, Outs, New) :-
    nb_setval('$rd_tally_seen', []),
    Bonds = ( current_predicate(M:bond_dir/4) -> true ; false ),
    findall((Code-Cp-Pg-Same)-(RA-Kd)-RC-New1,
            ( member(sc(H, B, L), SCs), copy_term(H-B, r(A, C, R)-B1), A = S,
              run_bounded(Model,
                  findall(Code0-Cp0-Same0-R-New0-Pg0,
                          ( b_setval('$rd_tally', tally(Pats, Ns, [])), with_effects(M:B1, Es),
                            site_program(L, Es, Pg0),
                            b_getval('$rd_tally', tally(_, _, New0)),
                            % (with bonds, cell/1 may rule out some port
                            % values: the output must be legal, not only of
                            % the type)
                            ( call(Bonds), legal_state(M, C) -> true
                            ; call(Bonds) -> rd_error(site_output_illegal, line(L, C))
                            ; true ),
                            out_code(CT, AI, Hs, L, C, Code0, Cp0),
                            ( C == S -> Same0 = true ; Same0 = false ) ), As),
                  site(L)),
              member(Code-Cp-Same-R0-New1-Pg, As),
              indicators_at(R0, R, Kd),
              site_rate(R, L, R0, RA, RC) ),
            Raw0),
    nb_getval('$rd_tally_seen', Seen),
    findall(P, ( ( member(_-_-_-Nw, Raw0), member(P, Nw) ) ; member(P, Seen) ), New),
    findall(X-RA-RC-Kd, ( member(X-RA0-RC0-_, Raw0), RA0 = RA-Kd, RC = RC0 ), Raw1), sort(Raw1, Raw),    % one event per distinct answer
    % (an outcome is a new state with the bond fix-ups its proof made, Pg, a
    % program index, 0 for none: one unchanged state with no fix-ups is no
    % outcome)
    findall(X, ( member(X-RA-RC-_, Raw), X = _-_-Pg-Same, ( Same == false ; Pg =\= 0 ), ( site_ub(RA, UA), UA > 0 ; RC > 0 ) ), Xs0), sort(Xs0, Xs),
    findall(Cf-SA-SC, ( member(X, Xs), findall(RA, member(X-RA-_-_, Raw), RAs), site_rate_sum(RAs, SA),
                        findall(RC, member(X-_-RC-_, Raw), RCs), sum_list(RCs, SC),
                        X = Code-Cp-Pg-_, Mt0 is (Pg << 32) \/ (Cp << 48),
                        % (bit 63: an answer reaching it read a key, and firing processes it)
                        ( member(X-RA1-RC1-key, Raw), ( site_ub(RA1, U1), U1 > 0 ; RC1 > 0 ) -> Mt is Mt0 \/ (1 << 63) ; Mt = Mt0 ),
                        ( long_sites(CT) -> Cf = sw(Code, Mt) ; Cf is Code \/ Mt ) ), Outs).

% A state of more than 32 bits: an outcome keeps its code apart from its
% program bits (rd_codegen stores both: a long entry)
long_sites(ct(W, _, _)) :- W > 32.

% A site rate: A + C G, G the spike basis, if any. A is a number, or, when
% it reads other declared basis functions (time_basis/3: a day and night,
% say), x(U, E): E over the time, U its bound over all t >= 0 (as a pair
% reaction's time-dependent rate, rd_analyze rate_value/5); the kernels
% store U and thin the outcome by E(t)/U when it is chosen. C is a
% number (the spike coefficient may not depend on time).
site_rate(R, L, R0, RA, RC) :-
    ( nb_current(rd_time_bases, Defs) -> true ; Defs = [] ),
    findall(N, member(N-spike(_), Defs), Spikes),
    (   \+ ( sub_term(X, R), compound(X), X = '$basis'(N), \+ memberchk(N, Spikes) ), lin(R, RA, RC) -> true
    ;   has_basis(R)
    ->  ( basis_linear(R) -> true ; rd_error(basis_not_linear, line(L, R0)) ),
        spike_subst(R, Spikes, 0, RS0),
        site_spike_coef(R, Spikes, L, R0, RC),
        rd_analyze:rate_value(RS0, site-L-R0, R0, none, RA)
    ;   rd_error(site_rate_not_a_number, line(L, R0)) ),
    ( site_ub(RA, UA), UA >= 0, RC >= 0 -> true ; rd_error(site_rate_not_a_number, line(L, R0)) ).

% the spike coefficient: the rate with the spike basis 1, less it with the
% spike basis 0, the other bases 0 (the rate is linear in them)
site_spike_coef(R, Spikes, L, R0, C) :-
    (   Spikes == [] -> C = 0
    ;   spike_subst(R, Spikes, 1, R1), spike_subst(R, Spikes, 0, R2),
        other_bases_zero(R1, Z1), other_bases_zero(R2, Z2),
        ( catch(C is Z1 - Z2, _, fail) -> true ; rd_error(site_rate_not_a_number, line(L, R0)) ) ).
spike_subst(X, Spikes, V, Y) :- compound(X), X = '$basis'(N), memberchk(N, Spikes), !, Y = V.
spike_subst(X, _, _, X) :- \+ compound(X), !.
spike_subst(X, Spikes, V, Y) :- X =.. [F|As], maplist([A, B]>>spike_subst(A, Spikes, V, B), As, Bs), Y =.. [F|Bs].
other_bases_zero(X, 0) :- compound(X), X = '$basis'(_), !.
other_bases_zero(X, X) :- \+ compound(X), !.
other_bases_zero(X, Y) :- X =.. [F|As], maplist(other_bases_zero, As, Bs), Y =.. [F|Bs].

% a site rate's bound: itself, or U of x(U, E)
site_ub(R, R) :- number(R), !.
site_ub(x(U, _), U).

% distinct answers reaching one outcome add: numbers, or a time-dependent
% sum x(sum of bounds, sum of expressions)
site_rate_sum(Rs, S) :-
    (   maplist(number, Rs) -> sum_list(Rs, S)
    ;   foldl([R, U0-E0, U1-E1]>>( R = x(U, E) -> U1 is U0 + U, E1 = E0 + E ; U1 is U0 + R, E1 = E0 + R ), Rs, 0.0-0, U-E2),
        S = x(U, E2) ).

% The spike basis the site reactions use (at most one), and its period.
spike_basis(Model, M, SCs, SRows, Spike) :-
    findall(N, ( member(sc(_, B, _), SCs), sub_term(X, B), compound(X), X = basis(N, _), atom(N) ), Ns0),
    findall(N, ( member(sc(r(_, _, R), _, _), SCs), sub_term(X, R), compound(X), X = '$basis'(N) ), Ns1),
    append(Ns0, Ns1, Ns2), sort(Ns2, Ns3),
    % (the spike bases among them: the others make rates time-dependent)
    model_time_bases(Model, Defs0),
    ( include([N0]>>memberchk(N0-spike(_), Defs0), Ns3, NsS), NsS \== [] -> Ns = NsS ; Ns = Ns3 ),
    (   SRows == [] -> Spike = none
    ;   Ns = [N] -> model_time_bases(Model, Defs),
        (   memberchk(N-spike(P), Defs), number(P), P > 0 -> Spike = period(P)
        ;   rd_error(site_basis_not_a_spike, N-'a site reaction may use a basis time_basis(Name, T, spike(Period))') )
    ;   rd_error(site_reactions_one_spike_basis, Ns) ),
    _ = M.

% A site outcome's effects: none (program 0), or bond fix-ups (release/1,
% carry(home:P, home:Q)), given the index of their program in rd_site_progs
% (1..); any other effect is an error
site_program(_, [], 0) :- !.
site_program(L, Es, Pg) :-
    ( forall(member(E, Es), E = bondfix(_, _, _, _, _, _)) -> true ; rd_error(site_reaction_with_effects, line(L, Es)) ),
    msort(Es, P),
    nb_getval(rd_site_progs, Ps0),
    ( nth1(Pg, Ps0, Q), Q == P -> true ; append(Ps0, [P], Ps1), nb_setval(rd_site_progs, Ps1), length(Ps1, Pg) ).

% A rate with its indicators at the current corner (unknown ones 0), noting
% the indicators it reads, and whether it read a key
indicators_at(R0, R, Kd) :-
    findall(I, ( sub_term(X, R0), ( X == '$idle' -> I = '$idle' ; compound(X), X = '$key'(I) ) ), Is),
    (   Is == [] -> R = R0, Kd = none
    ;   nb_getval(rd_site_seen, S0), append(S0, Is, S1), nb_setval(rd_site_seen, S1),
        nb_getval(rd_site_corner, Vals), ind_subst(R0, Vals, R),
        ( member(I, Is), I \== '$idle' -> Kd = key ; Kd = none ) ).
ind_subst(X, Vals, V) :- X == '$idle', !, ( memberchk('$idle'-V, Vals) -> true ; V = 0 ).
ind_subst(X, Vals, V) :- compound(X), X = '$key'(K), !, ( memberchk(K-V, Vals) -> true ; V = 0 ).
ind_subst(X, _, X) :- \+ compound(X), !.
ind_subst(X, Vals, Y) :- X =.. [F|As], maplist({Vals}/[A, B]>>ind_subst(A, Vals, B), As, Bs), Y =.. [F|Bs].

% A rate as A + C G, G the spike basis ('$basis'(_)): A and C numbers (C may
% be inf).
lin(X, X, 0) :- number(X), !.
lin(inf, inf, 0) :- !.
lin('$basis'(_), 0, 1) :- !.
lin(X + Y, A, C) :- !, lin(X, A1, C1), lin(Y, A2, C2), A is A1 + A2, C is C1 + C2.
lin(X - Y, A, C) :- !, lin(X, A1, C1), lin(Y, A2, C2), A is A1 - A2, C is C1 - C2.
lin(X * Y, A, C) :- !, lin(X, A1, C1), lin(Y, A2, C2),
    (   C1 =:= 0 -> mul(A1, A2, A), mul(A1, C2, C)
    ;   C2 =:= 0 -> mul(A1, A2, A), mul(C1, A2, C)
    ;   fail ).
lin(X / Y, A, C) :- !, lin(X, A1, C1), lin(Y, A2, 0), A2 =\= 0, A is A1 / A2, C is C1 / A2.

variants([], []).
variants([P|Ps], [P|Vs]) :- exclude(=@=(P), Ps, Rest), variants(Rest, Vs).

mul(X, Y, Z) :- ( ( X =:= 0 ; Y =:= 0 ) -> Z = 0 ; Z is X * Y ).     % (0 inf is 0 here)
