-module(worker_sup).
-behaviour(supervisor).

-moduledoc """
Dynamic supervisor for worker (cook) processes.

Uses simple_one_for_one strategy so workers can be started and stopped
individually at runtime. The child template defines a transient restart type:
workers that exit normally (done state) are not restarted; workers that crash
are restarted by the supervisor.
""".

-export([start_link/0, start_worker/0, stop_worker/1, list_workers/0]).
-export([init/1]).

-type worker_id() :: pid().

-spec start_link() -> {ok, pid()} | {error, term()}.
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-spec start_worker() -> {ok, worker_id()} | {error, term()}.
start_worker() ->
    supervisor:start_child(?MODULE, []).

-spec stop_worker(worker_id()) -> ok | {error, not_found}.
stop_worker(WorkerPid) ->
    case supervisor:terminate_child(?MODULE, WorkerPid) of
        ok              -> ok;
        {error, Reason} -> {error, Reason}
    end.

-spec list_workers() -> [worker_id()].
list_workers() ->
    [Pid || {_, Pid, worker, _} <- supervisor:which_children(?MODULE),
            is_pid(Pid)].

init([]) ->
    SupFlags = #{
        strategy  => simple_one_for_one,
        intensity => 10,
        period    => 60
    },
    ChildSpec = #{
        id      => worker,
        start   => {worker, start_link, []},
        restart => transient,
        shutdown => 5000,
        type    => worker,
        modules => [worker]
    },
    {ok, {SupFlags, [ChildSpec]}}.
