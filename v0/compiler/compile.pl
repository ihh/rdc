:- module(ca_compile, [compile_file/2, compile_file/3]).

/** <module> Prolog-first local-reaction compiler: bounded relational slice

This is a first implementation, NOT the complete finite-state Prolog language.
Input syntax uses normal Prolog facts and pure r/5 clauses. The compiler parses
terms itself, not consult/1, and does not execute arbitrary model code.

It compiles ground relation facts into small tables and r/5 clauses into
source-A indexed symbolic residual rules. No cell states or (A,B) pairs are
enumerated. It rejects unbounded/non-ground relation definitions, unsupported
predicates, and over-budget finite joins. A separate ontology-blind JavaScript
reference runner consumes the JSON IR. A WASM backend is not yet connected.
*/

:- use_module(library(http/json)).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(error)).

compile_file(Input, Output) :-
    compile_file(Input, Output, limits(256, 16384, 1024)).

% limits(MaxTableRows, MaxWorstCaseWork, MaxCandidates).
compile_file(Input, Output, limits(MaxRows, MaxWork, MaxCandidates)) :-
    ( forall(member(Budget,[MaxRows,MaxWork,MaxCandidates]),positive_integer(Budget)) -> true
    ; throw(error(domain_error(positive_integer_budget,limits(MaxRows,MaxWork,MaxCandidates)),_)) ),
    setup_call_cleanup(open(Input, read, In, [encoding(utf8)]),
                       read_clauses(In, Clauses), close(In)),
    partition(is_reaction, Clauses, RClauses, Other),
    ( RClauses = [_|_] -> true
    ; throw(error(existence_error(predicate, r/5), context(compile_file/3, Input))) ),
    extract_rates(Other, RateFacts, Facts),
    compile_tables(Facts, MaxRows, Tables),
    maplist(compile_reaction(Tables, RateFacts), RClauses, Rules, Certs),
    sum_certificates(Certs, 0, 0, 0, BoundWork, BoundCandidates, Lambda),
    ( BoundWork =< MaxWork -> true
    ; throw(error(resource_error(worst_case_work(BoundWork, MaxWork)), _)) ),
    ( BoundCandidates =< MaxCandidates -> true
    ; throw(error(resource_error(outcome_candidates(BoundCandidates, MaxCandidates)), _)) ),
    % The certificate is intentionally conservative and source-global.
    Dict = _{format:"ca-residual-v0", version:0, cell_encoding:"symbolic",
             sampling:"uniformization", lambda:Lambda,
             certificate:_{status:"structural_bound_only_not_wasm_instruction_certificate",
                           worst_case_steps:BoundWork,
                           candidate_upper_bound:BoundCandidates,
                           runtime_recursion:0,
                           runtime_heap_per_attempt:"bounded by runner; not yet verified WASM"},
             tables:Tables, rules:Rules},
    setup_call_cleanup(open(Output, write, Out, [encoding(utf8)]),
                       json_write_dict(Out, Dict, [width(120)]), close(Out)).

positive_integer(V) :- integer(V), V > 0.

read_clauses(In, Cs) :-
    read_term(In, Term, [syntax_errors(error)]),
    ( Term == end_of_file -> Cs=[]
    ; ( Term = (:-_) -> throw(error(permission_error(execute, directive, Term),_))
      ; true ),
      ( Term = (H :- B) -> true ; H=Term, B=true ),
      ( callable(H) -> true ; throw(error(type_error(callable,H),_)) ),
      Cs=[cl(H,B)|Rest], read_clauses(In,Rest)
    ).

is_reaction(cl(H,_)) :- functor(H,r,5).
is_rate(cl(H,true)) :- functor(H,rate,2).

extract_rates([], [], []).
extract_rates([cl(H,B)|Rest], Rates, Facts) :-
    ( is_rate(cl(H,B)) ->
        H = rate(Name, Value),
        ( atom(Name), number(Value), Value >= 0, Value =:= Value -> true
        ; throw(error(domain_error(finite_nonnegative_rate,H),_)) ),
        Rates=[Name-Value|R], Facts=F
    ; B == true, ground(H) ->
        Rates=R, Facts=[H|F]
    ; throw(error(domain_error(only_ground_static_facts_supported,cl(H,B)),_)) ),
    extract_rates(Rest,R,F).

sig(H, Key) :- functor(H,F,A), format(atom(Key),'~w/~d',[F,A]).

compile_tables(Facts, MaxRows, Dict) :-
    findall(K, (member(F,Facts),sig(F,K)), Keys0), sort(Keys0,Keys),
    findall(K-Rows,
      (member(K,Keys),
       findall(Args,(member(F,Facts),sig(F,K),F=..[_|Args]), Rows0),
       sort(Rows0,RawRows),
       maplist(encode_ground_row,RawRows,Rows), length(Rows,Len),
       (Len =< MaxRows -> true
       ; throw(error(resource_error(table_rows(K,Len,MaxRows)),_)) )),
      Pairs),
    dict_create(Dict, tables, Pairs).

compile_reaction(Tables, Rates, cl(r(A,B,C,D,RateTerm), Body), Rule, cert(W,N,L)) :-
    ( number(RateTerm) -> Rate=RateTerm
    ; atom(RateTerm), memberchk(RateTerm-Rate,Rates) -> true
    ; throw(error(existence_error(rate,RateTerm),_)) ),
    ( Rate >= 0 -> true ; throw(error(domain_error(nonnegative_rate,Rate),_)) ),
    body_goals(Body, Goals),
    term_variables((A,B,C,D,Goals), Vars),
    validate_goals(Goals, Tables, Vars, RowsPerGoal, JsonGoals),
    check_safe_modes(A,B,Goals,C,D),
    maplist(encode_term(Vars), [A,B,C,D], [JA,JB,JC,JD]),
    length(Goals, GCount),
    max_join_work(RowsPerGoal, BranchWork, MaxAnswers),
    % Conservative explicit bound for pattern unification and guard matching.
    term_size((A,B,C,D,Goals), TermSize),
    W is 16 + TermSize * (1 + BranchWork) + GCount * (1 + BranchWork),
    N is MaxAnswers,
    L is Rate * MaxAnswers,
    Rule=_{a:JA,b:JB,c:JC,d:JD,rate:Rate,guards:JsonGoals,
           max_answers:MaxAnswers,worst_case_steps:W}.

% Safety analysis of logical variable modes: all output variables must be
% bound by A,B, a finite static relation, or a supported equality guard.
% Comparison guards must receive fully instantiated arguments.
check_safe_modes(A,B,Goals,C,D) :-
    term_variables((A,B), Initial),
    propagate_modes(Goals,Initial,Bound),
    ( term_ground_in_vars((C,D),Bound) -> true
    ; throw(error(instantiation_error,context(r/5,unbound_output_variable))) ).

term_ground_in_vars(T, Bound) :-
    term_variables(T,Vars),
    forall(member(V,Vars),member_var(V,Bound)).

propagate_modes([],Bound,Bound).
propagate_modes([G|Gs],Bound0,Bound) :-
    G =.. [F|Args],
    ( F == eq, Args=[L,R] ->
        ( term_ground_in_vars(L,Bound0) ->
            term_variables(R,RV), append(Bound0,RV,Bound1)
        ; term_ground_in_vars(R,Bound0) ->
            term_variables(L,LV), append(Bound0,LV,Bound1)
        ; throw(error(instantiation_error,context(eq/2,unbound_equality))) )
    ; memberchk(F,[neq,lt,le,gt,ge]) ->
        ( term_ground_in_vars(Args,Bound0) -> Bound1=Bound0
        ; throw(error(instantiation_error,context(F,unbound_comparison))) )
    ; term_variables(Args, Vs), append(Bound0,Vs,Bound1) ),
    propagate_modes(Gs,Bound1,Bound).

member_var(V,[H|_]) :- V==H, !.
member_var(V,[_|T]) :- member_var(V,T).

body_goals(true,[]) :- !.
body_goals((A,B), Goals) :- !,body_goals(A,X),body_goals(B,Y),append(X,Y,Goals).
body_goals(G,[G]).

validate_goals([],_,_,[],[]).
validate_goals([G|Rest],Tables,Vars,[Rows|Ns],[J|Js]) :-
    ( callable(G) -> true ; throw(error(type_error(callable,G),_)) ),
    sig(G,K), G =.. [_|Args],
    ( builtin_key(K) -> Rows=1, Mode="builtin"
    ; get_dict(K,Tables,Tuples) -> length(Tuples,Rows), Mode="table"
    ; throw(error(existence_error(static_relation,K),_)) ),
    encode_goal(Vars,pending(Mode,K,Args),J),
    validate_goals(Rest,Tables,Vars,Ns,Js).

builtin_key('eq/2').
builtin_key('neq/2').
builtin_key('lt/2').
builtin_key('le/2').
builtin_key('gt/2').
builtin_key('ge/2').

% Re-encode guards with the clause's variable identity mapping.
% An intermediate term containing Prolog variables is never written to JSON.
encode_goal(Vars,pending(Mode,K,Args),D) :-
    maplist(encode_term(Vars),Args,Enc),
    D=_{mode:Mode,pred:K,args:Enc}.

encode_term(Vars,T,Dict) :-
    ( var(T) -> nth0(I,Vars,El),El==T,!,Dict=_{k:"var",id:I}
    ; integer(T) -> Dict=_{k:"num",v:T}
    ; float(T) -> Dict=_{k:"num",v:T}
    ; atom(T) -> Dict=_{k:"atom",v:T}
    ; compound(T) ->
        T=..[F|Args],maplist(encode_term(Vars),Args,Encoded),
        Dict=_{k:"term",f:F,args:Encoded}
    ).

term_size(T,N) :-
    ( var(T) -> N=1
    ; atomic(T) -> N=1
    ; T=..[_|Args],maplist(term_size,Args,Ns),sum_list(Ns,S),N is S+1 ).

max_join_work(Sizes,W,N) :-
    join_cost(Sizes,1,0,W,N).
join_cost([],Current,W,W,Current).
join_cost([Size|Rest],Prev,Acc,W,N) :-
    Current is Prev * Size,
    W1 is Acc + Current + Prev,
    join_cost(Rest,Current,W1,W,N).

sum_certificates([], W, N, L, W, N, L).
sum_certificates([cert(W,N,L)|Rest], W0,N0,L0,WF,NF,LF) :-
    W1 is W0+W,N1 is N0+N,L1 is L0+L,
    sum_certificates(Rest,W1,N1,L1,WF,NF,LF).

% JSON ground data encoding matches the runtime's term representation.
encode_ground_row(Row,Encoded) :- maplist(encode_ground_value,Row,Encoded).
encode_ground_value(T,V) :-
    ( number(T) -> V=T
    ; atom(T) -> V=T
    ; compound(T) ->
        T=..[Functor|Args],maplist(encode_ground_value,Args,Vals),
        V=_{f:Functor,args:Vals} ).
