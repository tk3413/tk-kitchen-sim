-module(worker).
-behaviour(gen_server).

-moduledoc """
A cook process. Accepts one ticket at a time.

State machine: idle -> cooking -> plating -> idle.

When a ticket is assigned, the worker spawns a separate cooking process that
blocks on stove checkout and stove:cook/2. This keeps the worker gen_server
responsive to status queries and busy checks while cooking is in progress.
When the cooking process finishes, it sends {cooking_done, TicketId} back to
the worker, which then transitions through plating and back to idle.

In M2 the worker sends {ticket_complete, ...} and {worker_idle, ...} to
kitchen_manager if it is registered. In M3, kitchen_manager will always be
present and these messages drive dispatch.
""".

-export([start_link/0, assign_ticket/2, status/1, stats/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-type worker_id() :: pid().
-type ticket_id() :: reference().
-type ticket()    :: #{
    id        := ticket_id(),
    customer  := reference(),
    submitted := erlang:timestamp(),
    priority  := normal | high
}.

-define(COOK_MIN_MS,   100).
-define(COOK_MAX_MS,   300).
-define(PLATE_MS,       50).

-record(state, {
    status             :: idle | cooking | plating,
    current_ticket     :: ticket() | none,
    tickets_completed  :: non_neg_integer(),
    tickets_failed     :: non_neg_integer(),
    total_cook_ms      :: non_neg_integer()
}).

-spec start_link() -> {ok, worker_id()} | {error, term()}.
start_link() ->
    gen_server:start_link(?MODULE, [], []).

-spec assign_ticket(worker_id(), ticket()) -> ok | {error, busy}.
assign_ticket(WorkerPid, Ticket) ->
    gen_server:call(WorkerPid, {assign_ticket, Ticket}).

-spec status(worker_id()) -> {ok, idle | cooking | plating}.
status(WorkerPid) ->
    gen_server:call(WorkerPid, status).

-spec stats(worker_id()) -> #{
    tickets_completed := non_neg_integer(),
    tickets_failed    := non_neg_integer(),
    avg_cook_ms       := non_neg_integer(),
    current_ticket    := ticket_id() | none
}.
stats(WorkerPid) ->
    gen_server:call(WorkerPid, stats).

init([]) ->
    kitchen_logger:info(worker_started, #{module => worker, worker_id => self()}),
    {ok, #state{
        status            = idle,
        current_ticket    = none,
        tickets_completed = 0,
        tickets_failed    = 0,
        total_cook_ms     = 0
    }}.

handle_call({assign_ticket, _Ticket}, _From, #state{status = S} = State)
        when S =/= idle ->
    {reply, {error, busy}, State};

handle_call({assign_ticket, Ticket}, _From, #state{status = idle} = State) ->
    WorkerPid = self(),
    spawn(fun() -> do_cook(WorkerPid, Ticket) end),
    kitchen_logger:info(ticket_assigned, #{
        module    => worker,
        worker_id => self(),
        ticket_id => maps:get(id, Ticket)
    }),
    {reply, ok, State#state{status = cooking, current_ticket = Ticket}};

handle_call(status, _From, State) ->
    {reply, {ok, State#state.status}, State};

handle_call(stats, _From, State) ->
    AvgMs = case State#state.tickets_completed of
        0 -> 0;
        N -> State#state.total_cook_ms div N
    end,
    CurrentId = case State#state.current_ticket of
        none   -> none;
        Ticket -> maps:get(id, Ticket)
    end,
    Reply = #{
        tickets_completed => State#state.tickets_completed,
        tickets_failed    => State#state.tickets_failed,
        avg_cook_ms       => AvgMs,
        current_ticket    => CurrentId
    },
    {reply, Reply, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info({cooking_done, TicketId, CookMs}, State) ->
    kitchen_logger:info(cooking_done, #{
        module    => worker,
        worker_id => self(),
        ticket_id => TicketId,
        cook_ms   => CookMs
    }),
    erlang:send_after(?PLATE_MS, self(), {plating_done, TicketId, CookMs}),
    {noreply, State#state{status = plating}};

handle_info({plating_done, TicketId, CookMs}, State) ->
    kitchen_logger:info(ticket_complete, #{
        module    => worker,
        worker_id => self(),
        ticket_id => TicketId
    }),
    notify_manager({ticket_complete, self(), TicketId}),
    notify_manager({worker_idle, self()}),
    {noreply, State#state{
        status            = idle,
        current_ticket    = none,
        tickets_completed = State#state.tickets_completed + 1,
        total_cook_ms     = State#state.total_cook_ms + CookMs
    }};

handle_info(_Msg, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

do_cook(WorkerPid, Ticket) ->
    TicketId = maps:get(id, Ticket),
    StartMs  = erlang:monotonic_time(millisecond),
    {ok, StovePid} = stove_pool:checkout(),
    Duration = ?COOK_MIN_MS + rand:uniform(?COOK_MAX_MS - ?COOK_MIN_MS + 1) - 1,
    ok = stove:cook(StovePid, Duration),
    stove_pool:checkin(StovePid),
    CookMs = erlang:monotonic_time(millisecond) - StartMs,
    WorkerPid ! {cooking_done, TicketId, CookMs}.

notify_manager(Msg) ->
    case whereis(kitchen_manager) of
        undefined -> ok;
        Pid       -> Pid ! Msg, ok
    end.
