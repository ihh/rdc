:- begin_tests(ca_compile).
:- use_module('../compiler/compile.pl').
:- use_module(library(http/json)).

compile_model(Name,Model) :-
    atomic_list_concat(['models/',Name,'.pl'],File),
    tmp_file_stream(text,Target,Stream),close(Stream),
    setup_call_cleanup(true,
      (ca_compile:compile_file(File,Target),
       setup_call_cleanup(open(Target,read,S),json_read_dict(S,Model),close(S))),
      delete_file(Target)).

test(voter_two_rules) :-
    compile_model(voter,Model),length(Model.rules,2),
    assertion(Model.lambda =:= 0.5),
    assertion(Model.certificate.candidate_upper_bound =:= 2).

test(factored_cavern) :-
    compile_model(small_cavern,Model),
    length(Model.rules,4),
    get_dict('role/1',Model.tables,Roles),
    assertion(Roles == [["builder"],["farmer"],["quarryman"]]),  % JSON atoms read back as strings
    assertion(Model.certificate.runtime_recursion =:= 0).

test(nondeterministic_table) :-
    compile_model(finite_relation,Model),
    assertion(abs(Model.lambda - 0.3) < 1e-12),
    Model.rules = [Rule],
    assertion(Rule.max_answers =:= 3).

test(reject_unbound_output, [throws(error(instantiation_error,_))]) :-
    ca_compile:compile_file('models/invalid_unbound.pl','/dev/null').

test(reject_unproven_recursive_static_relation,
     [throws(error(domain_error(only_ground_static_facts_supported,_),_))]) :-
    ca_compile:compile_file('models/invalid_recursive.pl','/dev/null').

:- end_tests(ca_compile).
