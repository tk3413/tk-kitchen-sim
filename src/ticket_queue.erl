-module(ticket_queue).
-behaviour(gen_server).

-moduledoc """
FIFO queue of pending order tickets.

State is held in-process as an Erlang queue and mirrored to an ETS table so
the queue can be reconstructed if this process crashes and is restarted by its
supervisor. The ETS table is owned by this process; on restart the table is
recreated from scratch (in M6 the recovery path will be exercised explicitly).

All access is serialised through gen_server calls — callers never touch the
queue data structure directly.
""".

-export([start_link/0, push/1, pop/0, peek/0, length/0, flush/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-type ticket_id()   :: reference().
-type customer_id() :: reference().
-type ticket()      :: #{
    id        := ticket_id(),
    customer  := customer_id(),
    submitted := erlang:timestamp(),
    priority  := normal | high
}.

-record(state, {
    queue   :: queue:queue(ticket()),
    table   :: ets:table(),
    counter :: non_neg_integer()
}).

-spec start_link() -> {ok, pid()} | {error, term()}.
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-spec push(ticket()) -> ok.
push(Ticket) ->
    gen_server:call(?MODULE, {push, Ticket}).

-spec pop() -> {ok, ticket()} | empty.
pop() ->
    gen_server:call(?MODULE, pop).

-spec peek() -> {ok, ticket()} | empty.
peek() ->
    gen_server:call(?MODULE, peek).

-spec length() -> non_neg_integer().
length() ->
    gen_server:call(?MODULE, length).

-spec flush() -> [ticket()].
flush() ->
    gen_server:call(?MODULE, flush).

init([]) ->
    Table = ets:new(ticket_queue_store, [ordered_set, private]),
    State = #state{queue = queue:new(), table = Table, counter = 0},
    {ok, State}.

handle_call({push, Ticket}, _From, #state{counter = N} = State) ->
    ets:insert(State#state.table, {N, Ticket}),
    NewQueue = queue:in(Ticket, State#state.queue),
    kitchen_logger:info(ticket_pushed, #{module => ticket_queue, ticket_id => maps:get(id, Ticket)}),
    {reply, ok, State#state{queue = NewQueue, counter = N + 1}};

handle_call(pop, _From, State) ->
    case queue:out(State#state.queue) of
        {empty, _} ->
            {reply, empty, State};
        {{value, Ticket}, NewQueue} ->
            ets:match_delete(State#state.table, {'_', Ticket}),
            kitchen_logger:info(ticket_popped, #{module => ticket_queue, ticket_id => maps:get(id, Ticket)}),
            {reply, {ok, Ticket}, State#state{queue = NewQueue}}
    end;

handle_call(peek, _From, State) ->
    case queue:peek(State#state.queue) of
        empty         -> {reply, empty, State};
        {value, T}    -> {reply, {ok, T}, State}
    end;

handle_call(length, _From, State) ->
    {reply, queue:len(State#state.queue), State};

handle_call(flush, _From, State) ->
    Tickets = queue:to_list(State#state.queue),
    ets:delete_all_objects(State#state.table),
    kitchen_logger:info(queue_flushed, #{module => ticket_queue, count => erlang:length(Tickets)}),
    {reply, Tickets, State#state{queue = queue:new()}}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Msg, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.
