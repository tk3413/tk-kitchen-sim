# Chapter 2: OTP Fundamentals

*Chapter 1 established the ground: why Erlang, what BEAM actually does differently, and why the actor model is the right frame for a kitchen simulation. This chapter goes one level deeper. You now understand that processes communicate by message passing and that supervisors restart crashed children. What you have not yet seen is how that machinery actually works — the mechanics underneath gen_server, gen_statem, and the supervisor loop. That is what this chapter is about.*

*The code is real. The workers, customers, stove pool, and supervisors described here are the actual modules in the repository, not illustrations invented for the page. When you read a code excerpt, it came from a running file.*

---

## What OTP Actually Is

The name is a historical artifact. "Open Telecom Platform" suggests a product, a suite, something you install. It is none of those things. OTP is a set of formalized patterns baked directly into the Erlang standard library — patterns that Ericsson's engineers extracted from years of writing production Erlang systems and noticed they were writing the same things over and over.

Consider what it takes to write a process that handles synchronous calls from other processes. You need a loop that receives messages. You need to distinguish between a call (which expects a reply) and a cast (which does not). You need a way to identify which reply belongs to which call — a tagged reference that the caller sends and the server echoes back. You need to handle the case where the server crashes while holding a call — the caller should get an error, not wait forever. You need system messages: the ability to suspend the process, inspect its state, or get a status report without crashing it. You need to handle unknown messages gracefully.

That is a lot of infrastructure before you write a single line of domain logic. And every Erlang programmer in the 1990s was writing it, slightly differently, with slightly different bugs.

OTP extracted the invariant skeleton of this pattern into a module called `gen_server`. The "gen" prefix means generic: the OTP team separated the parts that are always the same (the message loop, the call/reply mechanics, the system message handling) from the parts that change (what you do when you receive a particular message). The framework handles the skeleton. You provide the domain callbacks.

This is not framework in the Spring or Rails sense, where "framework" means a large collection of abstractions you learn to use. OTP behaviours are thin. `gen_server` is one module. Its source fits on a screen. Its genius is in identifying the minimal set of callbacks that covers almost every useful server pattern without forcing anything on your domain logic.

When you declare `-behaviour(gen_server)` at the top of a module, you are telling the compiler: "this module implements the gen_server contract." The compiler checks that you have provided the required callbacks. The OTP behaviour module provides the rest.

---

## gen_server: The Workhorse

Every singleton process in the kitchen simulation — the ticket queue, the stove pool, the kitchen manager — is a `gen_server`. Understanding what gen_server actually does beneath the surface is essential to understanding why the code looks the way it does.

### The Call/Reply Mechanism

When a client calls `gen_server:call(ServerPid, Request)`, here is what happens at the process level:

1. The client generates a unique reference: `Ref = make_ref()`.
2. The client sends a tagged message to the server: `ServerPid ! {'$gen_call', {self(), Ref}, Request}`.
3. The client blocks in a `receive` expression waiting for `{Ref, Reply}`.
4. The gen_server loop receives the `'$gen_call'` message, calls your `handle_call(Request, {ClientPid, Ref}, State)` callback, and sends `{Ref, Reply}` back to the client.
5. The client's `receive` matches the tagged reply and returns.

The reference is the key. It is a VM-level unique identifier — no two calls can produce the same reference. When the client blocks waiting for `{Ref, Reply}`, it is waiting for a reply tagged with *that specific reference*. If other messages arrive in the client's mailbox in the meantime, they are left there (selective receive) and processed later. The call does not interfere with other work the client might be doing through `handle_info`.

This also explains what happens when a server crashes during a call. The client is blocked waiting for `{Ref, Reply}`. If the server exits, the client receives `{'DOWN', Ref, process, ServerPid, Reason}` — because `gen_server:call` monitors the server for the duration of the call. The call raises an exception in the caller rather than blocking indefinitely. This is the kind of infrastructure detail you would have to build yourself outside of OTP, and most people would get it wrong.

### State as a Function Argument

The gen_server callback signature for `handle_call` is:

```erlang
handle_call(Request, From, State) -> 
    {reply, Reply, NewState}
```

Notice that `State` arrives as an argument and `NewState` is returned. There is no mutation. The server's state is a value threaded through the callback chain by the gen_server loop. The loop receives a message, calls your callback with the current state, receives back a new state, and uses that new state for the next iteration.

This is the functional design the project values. The worker's state record looks like this:

```erlang
-record(state, {
    status            :: idle | cooking | plating,
    current_ticket    :: ticket() | none,
    tickets_completed :: non_neg_integer(),
    tickets_failed    :: non_neg_integer(),
    total_cook_ms     :: non_neg_integer()
}).
```

When the worker receives an `assign_ticket` call, the callback returns a new state record with `status = cooking` and `current_ticket = Ticket`. The old state record is not modified — it is replaced. The gen_server loop discards the old state and keeps the new one. If the callback had a bug and returned unexpected data, the bug is isolated to that one callback invocation; previous state is unaffected.

This threading of state through function arguments is not a concession to Erlang's immutability. It is a design virtue. Callbacks that take state and return state are naturally testable: you can call them directly with a known input state and verify the output state, without setting up a running server. The gen_server behaviour makes this easy.

### Cast: Fire and Forget

`gen_server:cast(ServerPid, Message)` is simpler. The client sends the message and returns `ok` immediately — no waiting, no reply. The gen_server loop receives a `'$gen_cast'` tagged message and calls `handle_cast(Message, State)`. The callback returns `{noreply, NewState}`. The caller never knows whether the message was received, let alone processed.

`cast` is appropriate when you genuinely do not care about the outcome. The kitchen simulation uses `!` (raw message send) for some of these — for example, the customer process sends `{order_request, CustomerId, TicketId}` directly to the kitchen manager's pid. Raw sends are semantically identical to casts, minus the `'$gen_cast'` envelope. The difference is that raw sends bypass the `handle_cast` callback and arrive as `handle_info` messages instead. The kitchen manager handles this in `handle_info`, which is appropriate for messages that do not conform to the call/cast protocol.

---

## gen_statem: When State Matters Explicitly

The worker's internal state — idle, cooking, plating — is stored as a field in the gen_server's state record. The worker checks this field at the top of `handle_call` to decide whether to accept a ticket:

```erlang
handle_call({assign_ticket, _Ticket}, _From, #state{status = S} = State)
        when S =/= idle ->
    {reply, {error, busy}, State};

handle_call({assign_ticket, Ticket}, _From, #state{status = idle} = State) ->
    ...
```

This works. But the state machine is implicit — it lives in pattern match guards scattered through the callback. To understand what transitions are legal, you have to read all the callbacks, find the guards, and reconstruct the machine in your head. The code does not make the machine visible.

`gen_statem` makes the machine explicit by using the state name as the dispatch key. The state IS the function. When the gen_statem framework receives a message, it dispatches directly to the function named after the current state. You cannot accidentally handle a message in the wrong state — the dispatch is structural, not conditional.

The customer process illustrates this clearly. Its callback mode is declared as:

```erlang
callback_mode() ->
    [state_functions, state_enter].
```

`state_functions` means: use the current state name as the function name for dispatch. When the customer is in the `waiting` state and receives an event, the framework calls `waiting(EventType, EventContent, Data)`. When it transitions to `ordering`, the framework calls `ordering(EventType, EventContent, Data)`. The code's structure mirrors the state machine's structure.

### The State Functions

The `waiting` state handles the `arrive` call:

```erlang
waiting({call, From}, arrive, Data) ->
    TicketId   = make_ref(),
    CustomerId = Data#data.id,
    submit_order(CustomerId, TicketId),
    {next_state, ordering, Data#data{ticket_id = TicketId}, [{reply, From, ok}]};
```

This is the legal transition from `waiting` to `ordering`. There is no guard. The function's existence in the `waiting` clause IS the guard — you cannot accidentally call this transition from the `eating` state because the framework would dispatch a message in `eating` to the `eating/3` function, not `waiting/3`.

Compare that to the `ordering` state:

```erlang
ordering({call, From}, {receive_food, _TicketId}, Data) ->
    EatMs = ?EAT_MIN_MS + rand:uniform(?EAT_MAX_MS - ?EAT_MIN_MS + 1) - 1,
    {next_state, eating, Data, [{reply, From, ok}, {state_timeout, EatMs, done}]};
```

The transition from `ordering` to `eating` happens when `receive_food` arrives. The eating timer is set in the same return value using `{state_timeout, EatMs, done}` — an OTP mechanism that fires the atom `done` into the state machine after `EatMs` milliseconds.

When the timer fires in the `eating` state:

```erlang
eating(state_timeout, done, Data) ->
    kitchen_logger:info(customer_done, #{module => customer, customer_id => Data#data.id}),
    {stop, normal};
```

The process terminates normally. No supervisor restarts it — its restart type is `temporary` in the customer supervisor, because a customer who finishes eating has successfully completed its lifecycle. Restarting it would be wrong.

### Enter Events: Logging Transitions Where They Happen

The second element of `callback_mode()` is `state_enter`. When this is enabled, the framework sends a synthetic `enter` event every time the process transitions into a new state. The customer uses this for logging:

```erlang
waiting(enter, _OldState, Data) ->
    kitchen_logger:info(state_enter, #{module => customer, customer_id => Data#data.id, state => waiting}),
    keep_state_and_data;
```

This is a subtle but important design choice. Without `state_enter`, you would log the transition at the point where you decide to transition — inside the event handler. That puts the logging code in the handler for the *triggering* event, not in the state you are entering. If two different events can both cause a transition to the same state, you need to remember to log in both places. Enter events centralize this: no matter which event caused the transition, the entry logging happens in one place, and you cannot forget to add it.

The `state_enter` clause always returns `keep_state_and_data` — it does not change the state or the data, it only produces a side effect (the log line). The OTP framework will call the actual event handler immediately after.

---

## Supervisors: The Fault Map

A supervisor is a process. That sounds like a tautology, but it is worth stating explicitly because it is easy to think of supervisors as meta-processes — special system-level things that exist outside the normal actor model. They do not. A supervisor is an ordinary Erlang process whose main job is to monitor and manage other processes.

### The Mechanics: Links and Trap Exit

When a supervisor starts a child, it uses `proc_lib:start_link` or `supervisor:start_child`, both of which establish a **link** between the supervisor and the child. A link is a bidirectional bond: if either end exits, the other end receives an EXIT signal.

Normally, if a process receives an EXIT signal with a non-normal reason, it dies too. This is how links propagate crashes. But the supervisor sets `process_flag(trap_exit, true)` on itself during initialization. This flag changes the process's behavior: instead of dying when an EXIT signal arrives, the process receives the signal as a message — specifically, `{'EXIT', ChildPid, Reason}`.

So the supervisor's message loop handles `{'EXIT', Pid, Reason}` the same way it handles any other message. When a child crashes, the supervisor receives an EXIT message, identifies which child crashed, looks up the child's specification (including its restart type and the supervisor's strategy), and decides what to do. That decision is implemented as another call to `proc_lib:start_link` to restart the child with its original arguments.

This is the complete mechanism. There is no magic. The supervisor is a process that traps exits, receives crash notifications as messages, and applies a policy. The policy is what makes supervisors powerful.

### Two Strategies in the Kitchen

The root supervisor (`kitchen_sim_sup`) uses `one_for_one`:

```erlang
SupFlags = #{
    strategy  => one_for_one,
    intensity => 5,
    period    => 10
}
```

One-for-one means: when a child crashes, restart only that child. The siblings are unaffected. This is the right strategy for the root supervisor because the ticket queue, the stove pool, the worker supervisor, and the customer supervisor are genuinely independent. A crash in the stove pool should not restart the ticket queue — the ticket queue is fine.

The intensity and period fields define the supervisor's restart budget: no more than 5 restarts in 10 seconds. If a child crashes and is restarted more than 5 times in 10 seconds, the supervisor itself terminates with the reason `shutdown`. This prevents an infinite crash loop from consuming resources indefinitely.

The worker supervisor (`worker_sup`) uses `simple_one_for_one`:

```erlang
SupFlags = #{
    strategy  => simple_one_for_one,
    intensity => 10,
    period    => 60
}
```

`simple_one_for_one` is designed for dynamic, homogeneous children — a pool of identical processes started at runtime. The supervisor holds one child specification (the template), and `supervisor:start_child/2` starts new instances from that template. Each started child is identical in structure, differing only in the arguments passed at startup (in this case, none — all workers start with `[]`).

The distinction matters for the restart behavior. In `one_for_one`, the supervisor has a fixed list of child specs defined at initialization. In `simple_one_for_one`, the spec is a template and the instances are created dynamically. When a dynamic child crashes, the supervisor restarts that specific instance using the template. The other dynamic children are unaffected.

`worker_sup` and `customer_sup` are both `simple_one_for_one`. Workers are started via `worker_sup:start_worker()`, which calls `supervisor:start_child(?MODULE, [])`. Customers are started the same way. The supervisors manage the pools; the kitchen manager and sim controller decide how many to start.

### Restart Types: permanent, transient, temporary

Every child specification includes a `restart` field:

```erlang
ChildSpec = #{
    id      => worker,
    start   => {worker, start_link, []},
    restart => transient,
    ...
}
```

The `restart` field tells the supervisor what to do when the child exits with different reasons:

- **permanent**: Always restart, regardless of exit reason. The ticket queue and stove pool are `permanent` — they should never exit voluntarily, and if they do (or crash), they must be restarted.
- **transient**: Restart only if the exit is abnormal (a crash). If the process exits with `normal` or `shutdown`, do not restart it. Workers are `transient` because a worker that completes its work and exits normally should not be restarted — there is no work remaining for it to do. Only a worker that crashes mid-task warrants a restart.
- **temporary**: Never restart. Customers might be `temporary` in a scenario where a customer who fails mid-lifecycle is not worth re-serving — the ticket will be requeued and another customer will be created at the next arrival event.

The restart type, combined with the supervisor's strategy, forms the fault policy. Reading these two fields in the code gives you the system's recovery contract for each process type.

---

## Process Isolation: The Real Benefit

The description of supervisors might make it sound like Erlang's fault tolerance is about restarting processes. That is a secondary benefit. The primary benefit is that crashes are **contained**.

Consider the scenario: two workers are running. Worker A has checked out a stove and is mid-cook. Worker B crashes during its stove checkout attempt — perhaps `stove_pool` returns an unexpected error that the worker does not handle, and the unhandled exception kills the process.

In a thread-based system, this crash might corrupt shared state. If Worker B held a lock, that lock is released (Java does this automatically), but any partially-updated state that was protected by the lock is now in an inconsistent state. If Worker B had updated a counter before crashing, the counter might be wrong. If Worker B held a reference to a customer, that customer is now stranded.

In Erlang:

**Worker B's heap is collected by the GC.** There is no shared heap. Worker B's memory belongs to Worker B's process. When the process dies, the GC collects it. No other process has a pointer into Worker B's heap, because Erlang does not allow that. Message data is copied on send; no receiver holds a direct reference to the sender's memory.

**Worker A is unaffected.** Worker A and Worker B are linked to the worker supervisor, not to each other. Worker B's crash generates an EXIT signal that travels only to the supervisor (via the link). Worker A receives nothing. It continues cooking. Its stove remains checked out. When it finishes, it checks the stove back in normally.

**The stove pool is unaffected.** Worker B crashed during checkout — it never successfully received a stove. The `stove_pool` server is still running. Its internal state still accurately reflects how many stoves are checked out. The crash of Worker B's process does not corrupt the pool's state because the pool's state lives in the pool's process, not in shared memory.

**The ticket queue is unaffected.** The ticket queue is a separate process. Worker B never wrote to it directly — the kitchen manager pushed the ticket to the queue, the manager dispatched to Worker B, and Worker B had the ticket reference in its own state. When Worker B crashes, its state is collected. The ticket reference disappears. In M2, this means the ticket is lost. In M6, we address this with monitoring: the kitchen manager monitors each worker and, on receiving a `{'DOWN', Ref, process, WorkerPid, Reason}` message, requeues the ticket that was assigned to that worker. The mechanism for recovery is explicit and deliberate, not a magical safety net.

**The supervisor notices the crash.** The worker supervisor receives `{'EXIT', WorkerBPid, Reason}`. It checks the child spec: `restart => transient`. The reason is abnormal (a crash, not `normal`). So the supervisor starts a new worker process via `worker:start_link()`. The new process begins in the `idle` state. It knows nothing about Worker B or its ticket. It is ready for work.

The blast radius of Worker B's crash is exactly one process. Everything else in the system — the other worker, the stove pool, the ticket queue, the running customer processes — continues operating without interruption.

This is not an Erlang language feature. It is an architectural consequence of the actor model: no shared state, no shared heap, message-passing-only communication. The language and VM enforce the isolation that makes bounded blast radii possible. You cannot accidentally violate it.

---

## The Delayed Reply Pattern

The most non-obvious thing in M2 is the `stove_pool`'s blocking checkout mechanism. It requires explaining because it looks like magic the first time you read it, and because it is a fundamental pattern for building resource pools in OTP.

### The Normal Case

When a stove is available, checkout is straightforward:

```erlang
handle_call(checkout, _From, #state{available = [Stove | Rest]} = State) ->
    NewInUse = maps:put(Stove, true, State#state.in_use),
    {reply, {ok, Stove}, State#state{available = Rest, in_use = NewInUse}};
```

The server pattern-matches on a non-empty available list, removes the first stove, updates the `in_use` map, and returns `{reply, {ok, Stove}, NewState}`. The gen_server framework sends `{ok, Stove}` back to the caller. The caller's `gen_server:call` returns. Total time in the pool server: one function call.

### When the Pool is Exhausted

When no stoves are available, the handler looks like this:

```erlang
handle_call(checkout, From, #state{available = []} = State) ->
    Ref  = make_ref(),
    TRef = erlang:send_after(?CHECKOUT_TIMEOUT_MS, self(), {checkout_timeout, Ref}),
    NewWaiters = queue:in({From, Ref, TRef}, State#state.waiters),
    {noreply, State#state{waiters = NewWaiters}};
```

It returns `{noreply, NewState}`. This is the key. `{noreply, NewState}` tells the gen_server framework: "update the state, but do not reply to the caller yet." The caller's `gen_server:call` is still blocked in its `receive`, waiting for the tagged reply. The pool server has moved on — its loop is ready to receive the next message.

From the pool server's perspective, this caller is now a waiter. The pool appended `{From, Ref, TRef}` to its waiters queue. `From` is the tagged reference the framework passed in — it contains both the caller's pid and the unique message reference needed to send the reply. `Ref` is a new reference the pool created to identify this specific checkout request. `TRef` is a timer reference: after `?CHECKOUT_TIMEOUT_MS` milliseconds, the pool will receive `{checkout_timeout, Ref}` and reply with `{error, timeout}` to the waiting caller.

### The Handoff on Checkin

When another worker calls `checkin/1`:

```erlang
handle_call({checkin, StovePid}, _From, State) ->
    NewInUse = maps:remove(StovePid, State#state.in_use),
    case queue:out(State#state.waiters) of
        {empty, _} ->
            {reply, ok, State#state{available = [StovePid | State#state.available],
                                    in_use    = NewInUse}};
        {{value, {WaiterFrom, _Ref, TRef}}, RestWaiters} ->
            _ = erlang:cancel_timer(TRef),
            gen_server:reply(WaiterFrom, {ok, StovePid}),
            {reply, ok, State#state{
                in_use  = maps:put(StovePid, true, NewInUse),
                waiters = RestWaiters
            }}
    end;
```

If there are waiters, the pool dequeues the first one, cancels its timeout timer, and calls `gen_server:reply(WaiterFrom, {ok, StovePid})`. This is the delayed reply. `gen_server:reply/2` sends the tagged reply message that the waiting caller is expecting. The caller — which has been blocked since it called `checkout()` — now receives its reply and proceeds with the stove.

Notice what this achieves: the pool server never blocked. While the first worker was waiting, the pool was fully responsive. It could answer `available/0`, `pool_status/0`, and `total/0` calls from other processes. It could handle new checkin calls. The checkin handler is the one that triggers the delayed reply — the pool delivers the stove directly from the returning worker to the waiting worker, without the stove ever going back into the available list.

This direct handoff is a deliberate optimization. If checkin always put the stove in the available list and dispatch was a separate step, there would be a window where the stove is available but not yet dispatched. Under high concurrency, multiple waiters might race to checkout that stove. By handing off directly, the pool guarantees the stove goes to exactly the first waiter, without any intermediate state and without any additional lock.

### The Caller's Perspective

From the calling worker's perspective — looking at `do_cook/2` — the call is simply:

```erlang
{ok, StovePid} = stove_pool:checkout()
```

The worker has no idea whether it waited. The blocking is transparent. If the pool was exhausted, the worker blocked inside `gen_server:call` for however long it took for a stove to be returned. If the pool had a stove ready, the call returned immediately. The `do_cook` function continues identically in either case. This is good API design: the pool's internal queueing mechanism is an implementation detail, not a burden on the caller.

The timeout is 5 seconds. If no stove becomes available within that window, the pool sends `{error, timeout}` to the waiter, and `stove_pool:checkout()` returns `{error, timeout}` to the worker. The worker would need to handle this case — in M2 it pattern-matches on `{ok, StovePid}` only, which means a timeout crashes the cooking process with a badmatch. In M6, when we introduce proper fault handling, the cooking process will handle `{error, timeout}` explicitly and report the failure back to the worker gen_server.

---

## The Architecture in View

The six ideas in this chapter — the gen_server skeleton, state threading, gen_statem dispatch, the supervisor loop, process isolation, and delayed replies — are not independent concepts. They form a coherent system.

Process isolation is what makes the actor model work at all. State threading is what makes isolation possible: if you thread state through callbacks rather than mutating shared memory, there is no shared memory to isolate. gen_server provides the skeleton that handles the threading so you only write the domain logic. gen_statem refines the pattern for processes whose behavior depends explicitly on named states. Supervisors leverage isolation to make restarts safe and bounded. Delayed replies leverage the gen_server loop's continued responsiveness to build non-blocking resource pools.

Every kitchen process — customer, worker, stove pool, ticket queue — is one of these patterns applied to a domain. The patterns are not imposed on the domain; they match it. A customer naturally has named states. A stove pool naturally has a blocking-with-waiter pattern. A ticket queue naturally has simple FIFO call/reply semantics. Choosing the right OTP behaviour for each entity is one of the earliest and most consequential design decisions in an Erlang system.

Reading the supervision tree in this project tells you the fault map. The root supervisor's `one_for_one` strategy tells you that each top-level subsystem is independent. The transient restart type on workers tells you that normal exit is expected. The `simple_one_for_one` strategy on the dynamic supervisors tells you that the system expects to create and destroy processes at runtime, not just at startup.

None of this is incidental. It is the design made legible in the code's structure. OTP makes that structure hard to hide.

---

*Next: Chapter 3 — Designing the Kitchen: how message passing replaces function calls, and why async-first thinking changes the architecture.*
