-module(kitchen_sim_SUITE).
-behaviour(ct_suite).

-export([all/0, suite/0, init_per_suite/1, end_per_suite/1]).
-export([app_loads/1, app_sup_starts/1, supervisor_has_no_children/1]).

suite() ->
    [{timetrap, {seconds, 30}}].

all() ->
    [app_loads, app_sup_starts, supervisor_has_no_children].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(kitchen_sim),
    Config.

end_per_suite(_Config) ->
    ok = application:stop(kitchen_sim),
    ok.

%% M1 DoD: kitchen_sim appears in application:which_applications()
app_loads(_Config) ->
    Apps = application:which_applications(),
    true = lists:keymember(kitchen_sim, 1, Apps).

%% M1 DoD: kitchen_sim_sup is started and alive
app_sup_starts(_Config) ->
    Pid = whereis(kitchen_sim_sup),
    true = is_pid(Pid),
    true = is_process_alive(Pid).

%% M2 DoD: supervisor starts with the four M2 children
supervisor_has_no_children(_Config) ->
    Children = supervisor:which_children(kitchen_sim_sup),
    Ids = [Id || {Id, _Pid, _Type, _Mods} <- Children],
    true = lists:member(ticket_queue, Ids),
    true = lists:member(stove_pool, Ids),
    true = lists:member(worker_sup, Ids),
    true = lists:member(customer_sup, Ids).
