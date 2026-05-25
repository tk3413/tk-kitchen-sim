-module(customer_SUITE).
-behaviour(ct_suite).

-export([all/0, suite/0, init_per_suite/1, end_per_suite/1,
         init_per_testcase/2, end_per_testcase/2]).
-export([starts_in_waiting_state/1,
         arrive_transitions_to_ordering/1,
         receive_food_transitions_to_eating/1,
         eating_transitions_to_done/1,
         status_query_is_synchronous/1]).

suite() ->
    [{timetrap, {seconds, 30}}].

all() ->
    [starts_in_waiting_state,
     arrive_transitions_to_ordering,
     receive_food_transitions_to_eating,
     eating_transitions_to_done,
     status_query_is_synchronous].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(kitchen_sim),
    Config.

end_per_suite(_Config) ->
    application:stop(kitchen_sim),
    ok.

init_per_testcase(_TestCase, Config) ->
    {ok, Pid} = customer_sup:start_customer(),
    [{customer_pid, Pid} | Config].

end_per_testcase(_TestCase, Config) ->
    Pid = proplists:get_value(customer_pid, Config),
    case is_process_alive(Pid) of
        true  -> exit(Pid, kill);
        false -> ok
    end.

%% DoD: customer starts in waiting state
starts_in_waiting_state(Config) ->
    Pid = proplists:get_value(customer_pid, Config),
    {ok, waiting} = customer:status(Pid).

%% DoD: arrive/1 transitions waiting -> ordering
arrive_transitions_to_ordering(Config) ->
    Pid = proplists:get_value(customer_pid, Config),
    ok = customer:arrive(Pid),
    {ok, ordering} = customer:status(Pid).

%% DoD: receive_food/2 transitions ordering -> eating
receive_food_transitions_to_eating(Config) ->
    Pid = proplists:get_value(customer_pid, Config),
    ok = customer:arrive(Pid),
    TicketId = make_ref(),
    ok = customer:receive_food(Pid, TicketId),
    {ok, eating} = customer:status(Pid).

%% DoD: eating state eventually transitions to done (process exits normally)
eating_transitions_to_done(Config) ->
    Pid = proplists:get_value(customer_pid, Config),
    Ref = erlang:monitor(process, Pid),
    ok = customer:arrive(Pid),
    ok = customer:receive_food(Pid, make_ref()),
    %% eating state uses a timer; wait for normal exit
    receive
        {'DOWN', Ref, process, Pid, normal} -> ok
    after 10000 ->
        ct:fail(customer_did_not_reach_done_state)
    end.

%% DoD: status/1 is a synchronous query (must not block)
status_query_is_synchronous(Config) ->
    Pid = proplists:get_value(customer_pid, Config),
    {ok, waiting} = customer:status(Pid),
    ok = customer:arrive(Pid),
    {ok, ordering} = customer:status(Pid).
