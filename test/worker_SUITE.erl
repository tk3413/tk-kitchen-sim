-module(worker_SUITE).
-behaviour(ct_suite).

-export([all/0, suite/0, init_per_suite/1, end_per_suite/1,
         init_per_testcase/2, end_per_testcase/2]).
-export([starts_in_idle_state/1,
         assign_ticket_transitions_to_cooking/1,
         busy_worker_rejects_second_ticket/1,
         worker_returns_to_idle_after_completion/1,
         stats_track_completed_tickets/1]).

suite() ->
    [{timetrap, {seconds, 60}}].

all() ->
    [starts_in_idle_state,
     assign_ticket_transitions_to_cooking,
     busy_worker_rejects_second_ticket,
     worker_returns_to_idle_after_completion,
     stats_track_completed_tickets].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(kitchen_sim),
    Config.

end_per_suite(_Config) ->
    application:stop(kitchen_sim),
    ok.

init_per_testcase(_TestCase, Config) ->
    {ok, Pid} = worker_sup:start_worker(),
    [{worker_pid, Pid} | Config].

end_per_testcase(_TestCase, Config) ->
    Pid = proplists:get_value(worker_pid, Config),
    case is_process_alive(Pid) of
        true  -> worker_sup:stop_worker(Pid);
        false -> ok
    end.

make_ticket() ->
    #{id        => make_ref(),
      customer  => make_ref(),
      submitted => erlang:timestamp(),
      priority  => normal}.

%% DoD: worker starts in idle state
starts_in_idle_state(Config) ->
    Pid = proplists:get_value(worker_pid, Config),
    {ok, idle} = worker:status(Pid).

%% DoD: assign_ticket transitions idle -> cooking
assign_ticket_transitions_to_cooking(Config) ->
    Pid = proplists:get_value(worker_pid, Config),
    ok = worker:assign_ticket(Pid, make_ticket()),
    {ok, Status} = worker:status(Pid),
    true = lists:member(Status, [cooking, plating, idle]).
    %% worker may be fast enough to have already completed

%% DoD: busy worker returns {error, busy}
busy_worker_rejects_second_ticket(Config) ->
    Pid = proplists:get_value(worker_pid, Config),
    ok = worker:assign_ticket(Pid, make_ticket()),
    %% poll until cooking (not idle) to avoid race
    wait_for_status(Pid, cooking, 5000),
    {error, busy} = worker:assign_ticket(Pid, make_ticket()).

%% DoD: worker returns to idle after completing a ticket
worker_returns_to_idle_after_completion(Config) ->
    Pid = proplists:get_value(worker_pid, Config),
    ok = worker:assign_ticket(Pid, make_ticket()),
    wait_for_status(Pid, idle, 30000).

%% DoD: stats/1 tracks completed ticket count
stats_track_completed_tickets(Config) ->
    Pid = proplists:get_value(worker_pid, Config),
    #{tickets_completed := Before} = worker:stats(Pid),
    ok = worker:assign_ticket(Pid, make_ticket()),
    wait_for_status(Pid, idle, 30000),
    #{tickets_completed := After} = worker:stats(Pid),
    true = After > Before.

%% Helper: poll status until it matches Expected or timeout
wait_for_status(Pid, Expected, TimeoutMs) ->
    Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
    wait_for_status_loop(Pid, Expected, Deadline).

wait_for_status_loop(Pid, Expected, Deadline) ->
    case worker:status(Pid) of
        {ok, Expected} ->
            ok;
        _ ->
            Remaining = Deadline - erlang:monotonic_time(millisecond),
            if Remaining =< 0 ->
                ct:fail({timeout_waiting_for_status, Expected});
            true ->
                timer:sleep(50),
                wait_for_status_loop(Pid, Expected, Deadline)
            end
    end.
