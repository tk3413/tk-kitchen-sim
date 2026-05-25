-module(kitchen_sim_sup).
-behaviour(supervisor).

-moduledoc """
Root supervisor for kitchen_sim.

Uses a one_for_one restart strategy so a single child crash does not restart
its siblings. Children are started in dependency order:

  M2: ticket_queue, stove_pool, worker_sup, customer_sup
  M3: kitchen_manager
  M4: sim_controller
  M5: metrics, kitchen_telemetry (prepended — infrastructure first)
""".

-export([start_link/0]).
-export([init/1]).

-spec start_link() -> {ok, pid()} | {error, term()}.
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    SupFlags = #{
        strategy  => one_for_one,
        intensity => 5,
        period    => 10
    },
    ChildSpecs = [
        #{id => ticket_queue, start => {ticket_queue, start_link, []},
          restart => permanent, shutdown => 5000, type => worker, modules => [ticket_queue]},
        #{id => stove_pool, start => {stove_pool, start_link, [5]},
          restart => permanent, shutdown => 5000, type => worker, modules => [stove_pool]},
        #{id => worker_sup, start => {worker_sup, start_link, []},
          restart => permanent, shutdown => infinity, type => supervisor, modules => [worker_sup]},
        #{id => customer_sup, start => {customer_sup, start_link, []},
          restart => permanent, shutdown => infinity, type => supervisor, modules => [customer_sup]}
    ],
    {ok, {SupFlags, ChildSpecs}}.
