:- use_module(compile).
:- initialization(main, main).

main([Model,Output]) :- !,
    catch(ca_compile:compile_file(Model,Output), E,
          (print_message(error,E),halt(1))),
    format('Wrote factored residual program to ~w~n',[Output]),
    halt(0).
main(_) :-
    format(user_error,'Usage: swipl -q -s compiler/cli.pl -- MODEL.pl OUTPUT.json~n',[]),
    halt(2).
