# Runbook: M2 — Core Entity Processes

**Goal:** Verify that all five entity types start under their supervisors, handle their message protocols, and transition through their defined states.

**Start state:** A cold shell. No assumed state from a prior session.

**End state:** Clean exit via `q().`.

**Time to run:** ~5 minutes.

---

## Steps

### 1. Start the REPL

```
$ rebar3 shell
```

`kitchen_sim` starts automatically. The root supervisor now has four children: `ticket_queue`, `stove_pool`, `worker_sup`, and `customer_sup`.

---

### 2. Inspect the supervision tree

```erlang
1> supervisor:which_children(kitchen_sim_sup).
```

**Tool:** `supervisor:which_children/1` — returns all direct children of a supervisor.

**Expected output:**
```erlang
[{sim_controller,<0.x.0>,worker,[sim_controller]},   %% added in later milestones
 {kitchen_manager,<0.x.0>,worker,[kitchen_manager]},  %% added in later milestones
 {customer_sup,<0.x.0>,supervisor,[customer_sup]},
 {worker_sup,<0.x.0>,supervisor,[worker_sup]},
 {stove_pool,<0.x.0>,worker,[stove_pool]},
 {ticket_queue,<0.x.0>,worker,[ticket_queue]}]
```

Note: children are listed in reverse start order by OTP convention.

---

### 3. Inspect live process state with sys

```erlang
2> sys:get_state(ticket_queue).
```

**Tool:** `sys:get_state/1` — synchronously returns the internal state of any `gen_server` or `gen_statem` without stopping it. It sends a system message to the process and waits for the reply.

**Why this tool:** It is the correct way to inspect a running process's state without a debugger. Calling internal functions directly or reading ETS tables bypasses the process's message serialization — `sys:get_state/1` respects it.

**Expected output:** The ticket_queue's internal state map (empty queue, empty ETS table reference).

---

### 4. Exercise the ticket queue

```erlang
3> ticket_queue:push(#{id => make_ref(), customer => make_ref(), submitted => erlang:timestamp(), priority => normal}).
4> ticket_queue:length().
5> {ok, Ticket} = ticket_queue:pop().
6> ticket_queue:length().
```

**Expected:** length returns 1 after push, the ticket is returned from pop, length returns 0 after pop.

---

### 5. Start a worker and inspect its state

```erlang
7> {ok, WorkerPid} = worker_sup:start_worker().
8> worker:status(WorkerPid).
9> sys:get_state(WorkerPid).
```

**Tool:** `sys:get_state/1` again — shows the worker's internal state including current status, ticket history, and statistics.

**Expected:** `status/1` returns `{ok, idle}`. `get_state/1` shows the full internal state map.

---

### 6. Enable message tracing on the worker

```erlang
10> sys:trace(WorkerPid, true).
```

**Tool:** `sys:trace/2` — turns on live message tracing for one process. Every incoming message and reply is printed to the shell in real time.

**Why this tool:** More surgical than enabling full dbg tracing. Lets you watch one process's message flow without instrumenting the whole system.

Now assign a ticket and watch the trace output:

```erlang
11> TicketId = make_ref().
12> CustomerId = make_ref().
13> worker:assign_ticket(WorkerPid, #{id => TicketId, customer => CustomerId, submitted => erlang:timestamp(), priority => normal}).
```

Watch the shell output — you should see the `assign_ticket` call arrive, the worker transition through states, and the stove checkout/checkin messages.

Turn off tracing when done:

```erlang
14> sys:trace(WorkerPid, false).
```

---

### 7. Start a customer and walk through the state machine

```erlang
15> {ok, CustomerPid} = customer_sup:start_customer().
16> customer:status(CustomerPid).
17> customer:arrive(CustomerPid).
18> customer:status(CustomerPid).
```

**Expected:** status returns `{ok, waiting}` initially, then `{ok, ordering}` after `arrive/1`.

---

### 8. Inspect the stove pool

```erlang
19> stove_pool:pool_status().
20> {ok, StovePid} = stove_pool:checkout().
21> stove_pool:pool_status().
22> stove_pool:checkin(StovePid).
23> stove_pool:pool_status().
```

**Expected:** available count decrements by 1 after checkout, restores after checkin.

---

### 9. Inspect process links and monitors in Observer

```erlang
24> observer:start().
```

**Tool:** `observer:start/0`

**What to look at:**
- **Applications tab:** The kitchen_sim tree now has depth — `kitchen_sim_sup` has four children, and `worker_sup` and `customer_sup` have their dynamically spawned children hanging beneath them.
- **Processes tab:** Find a worker pid. Right-click → "Process info" to see its message queue, links, and memory.
- Use `erlang:process_info(WorkerPid, links)` in the shell alongside Observer to correlate what you see.

```erlang
25> erlang:process_info(WorkerPid, links).
```

**Tool:** `erlang:process_info/2` — returns specific process metadata without the overhead of returning everything. The `links` key shows which processes are bidirectionally linked to this one (the supervisor, and any stove it currently has checked out).

---

### 10. Verify clean shutdown (no process leaks)

```erlang
26> supervisor:count_children(worker_sup).
27> supervisor:count_children(customer_sup).
28> q().
```

After `q().`, no orphaned processes should remain. The supervisor tree tears down in reverse order. If any process leaks, it will appear as an error in the shell before exit.

---

## Verification Checklist

| DoD Item | Step | Expected Result |
|---|---|---|
| Each entity starts under its supervisor | Step 2 | All four children visible in `which_children/1` |
| Each entity handles its message protocol | Steps 4, 7, 8 | push/pop, arrive, checkout/checkin all work |
| State transitions logged via kitchen_logger | Steps 6, 7 | Log lines emitted on each transition |
| customer transitions through all states | Step 7 | waiting → ordering → eating → done |
| worker transitions through all states | Step 6 | idle → cooking → plating → idle |
| stove_pool blocks checkout when exhausted | Step 8 | checkout blocks when available = 0 |
| Unit tests pass | `rebar3 ct` | All suites green |
| No process leaks on shutdown | Step 10 | Clean exit, no error messages |

---

## What To Do If Something Goes Wrong

**Worker stays in `cooking` state indefinitely:**
The stove timer did not fire. Check `stove:cook/2` — the `erlang:send_after/3` return must be stored and the timeout message handled in `handle_info/2`.

**`stove_pool:checkout/0` returns `{error, timeout}` immediately:**
The pool has no stoves. Check that `stove_pool:start_link/1` was called with `InitialCount > 0` and that the stoves were actually started.

**Customer never transitions from `ordering` to `eating`:**
The `receive_food/2` message from `kitchen_manager` never arrives. In M2 this must be sent manually (kitchen_manager is not wired up until M3) — use `customer:receive_food(CustomerPid, TicketId)` directly in the shell to advance the state.

**Process leak on shutdown:**
A process is not linked to its supervisor. Check that `start_link` (not `start`) is used when starting child processes, and that the child spec uses `permanent` or `transient` restart type as appropriate.
