# Chapter 1: Why Erlang

*Before a line of code is written, it is worth asking: why this language? The answer is not "because it's cool" or "because concurrency." The answer is a specific historical problem with a specific set of requirements that no mainstream language of its era — and few today — could satisfy. Understanding that problem is the fastest path to understanding why Erlang thinks the way it does.*

---

## The Problem That Made It

In the mid-1980s, Ericsson was building telephone switches. Not consumer products — the machines that route calls between millions of subscribers. A switch failure means calls drop. For a national phone network, that is not a quality problem. It is a legal and contractual obligation. Ericsson's requirement was nine nines of availability: 99.9999999% uptime. Translated, that means less than 32 milliseconds of total downtime per year.

That number is not a stretch goal. It is a hard constraint derived from the contracts Ericsson signed with national telecom operators.

Now consider what achieving 32 milliseconds of annual downtime actually means for a software system. It means:

- You cannot restart the system to deploy new code.
- You cannot allow a bug in one part of the system to crash the whole system.
- You cannot let a slow operation in one place block a fast operation in another.
- You cannot afford to wait for a garbage collector to stop the world.

Every mainstream approach to concurrent programming at the time — and most approaches today — fails at least one of these. Threads with shared memory fail at isolation: a bug in one thread corrupts shared state and brings down the process. A global garbage collector fails at latency: when the GC runs, everything stops. A single-threaded event loop fails at true parallelism.

Joe Armstrong, Robert Virding, and Mike Williams set out to build a language that satisfied all four constraints simultaneously. What they built was Erlang, and the runtime it runs on — the BEAM — is the engineering artifact that solved the problem.

---

## The BEAM Virtual Machine

BEAM stands for Bogdan/Björn's Erlang Abstract Machine, named after Bogumił Hausman (later the name became associated with Björn Gustavsson, who rewrote the machine). The naming is incidental. What matters is what the machine actually does differently.

### Not the JVM

The first reflex is to compare BEAM to the JVM, since both are virtual machines for managed-memory languages. The comparison is instructive precisely because the two machines made opposite bets at almost every design decision.

The JVM was designed for Java, a language built for single-machine, object-oriented programs. Its memory model assumes a single shared heap. All Java objects live in the same address space, protected by locks and synchronized keywords. Its garbage collector is sophisticated — generational, concurrent, incremental — but it operates on that single shared heap. When the GC decides to compact memory, all threads pause. "Stop the world" is not a metaphor; it is literally what happens.

BEAM made a different bet: **no shared heap**. Every Erlang process has its own private heap. Processes cannot directly access each other's memory. When two processes communicate, data is copied between heaps. This copying is not free, but it buys something invaluable: process heaps can be independently garbage collected, incrementally, with no need to pause other processes. When an Erlang process's heap fills up, that process pauses for its own GC cycle while every other process keeps running.

The consequence is that BEAM's garbage collector is never "stop the world." It is "stop this one process, briefly, while the rest of the system continues." For a telephone switch — or a kitchen simulation — this difference is the difference between meeting and violating the availability requirement.

### Scheduler Architecture

BEAM uses a preemptive scheduler based on **reduction counting**, not time slices.

A reduction is roughly one function call — the unit of work in BEAM's execution model. Each process is given a budget of reductions (by default, 4000) before the scheduler can preempt it. When a process exhausts its budget, the scheduler suspends it and runs the next process in the queue.

This is different from time-slice preemption (which most OS schedulers use). Time slices are measured in real time — a process runs for N milliseconds then yields. Reductions count work. A process that is doing simple, fast computations burns through its reductions quickly and yields frequently. A process doing one very expensive computation might not yield until the work is done (though the compiler emits yield points at loops and function calls to prevent full starvation).

In practice, the reduction-based scheduler produces fairer, more predictable scheduling behavior for actor-style systems where most processes are doing small units of work in response to messages, rather than running long CPU-intensive loops.

BEAM spawns one scheduler thread per CPU core by default. Each scheduler thread runs an independent run queue of Erlang processes. Processes migrate between schedulers automatically to balance load. This means a BEAM system scales with hardware almost without code changes — add cores, get proportional throughput — for I/O-bound and message-passing workloads.

---

## The Actor Model

The actor model is a mathematical model of concurrent computation introduced by Carl Hewitt in 1973. BEAM is one of the most complete commercial implementations of it.

### What an Actor Is

An actor is:

1. **A process** — an isolated unit of execution with its own private state.
2. **A mailbox** — a queue of incoming messages.
3. **A behavior** — a function that determines how the actor responds to each message: update its state, send messages to other actors, create new actors, or terminate.

That is the complete definition. There is no shared memory. There are no locks. There are no callbacks registered on shared objects. The only way actors interact is by sending messages.

### How Message Passing Works on BEAM

When an Erlang process sends a message — `Pid ! Message` — the following happens at the VM level:

1. The message term is **deep-copied** from the sender's heap into the recipient's heap. This is the critical step. After the copy, the sender's reference to the message and the recipient's reference point to independent memory locations.
2. The copied message is **appended to the recipient's mailbox** (a linked list attached to the process descriptor).
3. If the recipient is sleeping (waiting in a `receive` expression), it is **marked as runnable** and added to the scheduler's run queue.

The sender continues executing immediately after step 1. The send is asynchronous: no waiting for the recipient to process the message, no acknowledgement. This is not a design choice for performance — it is a logical requirement of the actor model. If sends were synchronous, two actors sending to each other simultaneously would deadlock.

### Selective Receive

Erlang's `receive` expression can pattern-match on messages:

```erlang
receive
    {order_request, CustomerId, TicketId} ->
        dispatch(CustomerId, TicketId);
    {worker_idle, WorkerId} ->
        mark_idle(WorkerId)
end
```

The process inspects its mailbox in order, but only processes messages that match a pattern. Messages that do not match are left in the mailbox and re-examined on the next `receive`. This is called **selective receive**.

Selective receive is both a power and a footgun. The power: a process can ignore certain message types until it is ready to handle them without losing the messages. The footgun: if a process repeatedly receives messages that never match any pattern, its mailbox grows without bound. In a kitchen simulation, this is the mechanism we instrument to detect backpressure — a growing mailbox is an early warning sign that a worker cannot keep up with its ticket rate.

---

## Why Threads Are Wrong for the Kitchen

Consider what a thread-based implementation of the kitchen simulation would look like.

You have customers, workers, and stoves. Each is logically an independent entity. In a thread model, each would probably be a thread (or thread pool). They share state — the ticket queue, the stove pool — via synchronized data structures. The ticket queue is a `BlockingQueue`. The stove pool is a `Semaphore` or a pool protected by a `ReentrantLock`.

Now consider what happens when a worker thread crashes. In Java, an uncaught exception in a thread terminates that thread. The thread's lock acquisitions are released (usually). But what about the state that thread was building? The half-plated dish? The reference to the customer waiting for food? That state is on the thread's stack — it is gone. The customer is now waiting for food that will never come, and there is no built-in mechanism to detect and recover from this.

You can add try-catch blocks. You can add a global exception handler. You can build a thread supervisor. But you are now writing infrastructure, not business logic, and the infrastructure is fragile because it was not the language's first-class design concern.

Now consider the locking surface. The ticket queue needs a lock. The stove pool needs a lock. The worker state (idle/cooking/plating) might need a lock if multiple threads can transition it. Every lock is a potential deadlock. Every lock acquisition is a potential bottleneck. Under load, when all workers are competing for the stove pool lock, throughput degrades in ways that are hard to predict and harder to reason about.

In Erlang, none of these locks exist. The ticket queue is a process. The stove pool is a process. They serialize concurrent access through their message queues, not through locks. A worker that crashes is isolated — its crash does not corrupt any shared state, because there is no shared state. The supervisor notices the crash and restarts the worker. The ticket that was in-flight gets requeued. The stove gets checked back in. Recovery is a first-class operation, not an afterthought.

This is not to say Erlang is magic. The same invariants must be maintained — one ticket per worker, one stove per worker. But the mechanisms for maintaining those invariants are process isolation and message passing, which the language and VM enforce structurally, rather than locks and synchronization, which you must remember to apply correctly in every case.

---

## OTP: The Framework on Top of BEAM

Writing actors from scratch is possible but painful. By the mid-1990s, Ericsson's engineers had noticed that every production Erlang system reimplemented the same patterns: a process that accepts calls and casts, a process that transitions between named states in response to events, a process that starts and restarts other processes. These patterns were standardized into the **Open Telecom Platform** — OTP.

OTP is not an external library. It ships with the Erlang runtime. It defines three foundational behaviors:

**`gen_server`** — A generic server. You provide a module with `init/1`, `handle_call/3`, `handle_cast/2`, and `handle_info/2` callbacks. The framework handles message receiving, state threading, and synchronous call/reply mechanics. In the kitchen simulation, the ticket queue, stove pool, kitchen manager, and every other singleton process is a `gen_server`.

**`gen_statem`** — A generic state machine. Like `gen_server`, but the callback structure makes it natural to model a process that moves through named states. Customers move through `waiting → ordering → eating → done`. Workers move through `idle → cooking → plating → idle`. These are `gen_statem` processes.

**`supervisor`** — A process whose only job is to start, stop, and restart other processes. The supervisor defines a strategy (restart all children on one failure? restart only the failed child? give up after N failures in T seconds?) and a list of child specifications. When a child crashes, the supervisor decides what to do based on the strategy.

The supervisor is the key to the "let it crash" philosophy. The philosophy is often misunderstood. "Let it crash" does not mean write sloppy code. It means: write code that handles the expected happy path, and let the supervisor handle recovery when something unexpected happens. A process that receives a malformed message should crash — that is a bug, and crashing surfaces it immediately rather than silently corrupting state. The supervisor restarts the process, which starts clean, and the system continues.

The supervision tree — a tree of supervisors supervising workers and other supervisors — is the system's fault map. Looking at the tree tells you which process crashing will take which other processes down, and which processes are fully isolated from each other. In the kitchen simulation, a worker crashing does not take down the ticket queue, the stove pool, or any other worker. The root supervisor's `one_for_one` strategy ensures that only the crashed worker is restarted. The ticket gets requeued. The stove gets reclaimed. The kitchen continues serving food.

---

## Why 2026, Not 1996

Erlang is not new. It was released publicly in 1998. The fact that we are building with it in 2026 invites the question: is it still the right choice, or is this nostalgia?

The honest answer is: for this specific problem — a simulation of a concurrent, fault-tolerant, observable system with hot code deployment requirements — Erlang remains uniquely suited. The actor model is not a dated idea that better languages have superseded. It is a design principle that most mainstream languages still approximate imperfectly with threads, goroutines, or async/await.

OTP 28, the version this project runs on, brings improvements to the type system (set-theoretic types, which are beginning to close the gap with dialyzer's ad-hoc inference), improved documentation attributes (`-moduledoc` and `-doc`), and continued scheduler performance work. The runtime is more capable than it has ever been.

That said, Erlang's limitations in 2026 are real. Large binary message passing is not zero-copy between processes — binaries above a threshold go on a shared binary heap (the "off-heap" binaries), but smaller terms are still copied, which matters for high-throughput scenarios. The standard library's HTTP and TCP tooling, while functional, is less ergonomic than what Go or Node offer out of the box. The tooling ecosystem — package management, IDE support, build tooling — has improved with rebar3 and ELP (Erlang Language Platform) but lags behind Go, Rust, and the JVM languages.

For this project, none of those limitations are blocking. We are not sending large binaries between processes. We are not building an HTTP API. And the deliberate constraint of using no external libraries means rebar3's simplicity is a feature, not a limitation.

The goal is to push the standard Erlang library to its limits — to understand exactly what it can do without help, and exactly where the walls are. The walls will reveal themselves. When they do, they will be instructive. A laboratory is most useful when experiments fail in interesting ways.

---

## The Kitchen as a BEAM System

The kitchen simulation exists at the intersection of all the ideas in this chapter. Each entity — customer, worker, stove, ticket queue — is an actor: a process with a mailbox and private state. Their interactions are message sends. Their failure modes are handled by a supervision tree. Their observable behavior is instrumented through ETS tables and telemetry events.

A customer arrives and sends an `{order_request, CustomerId, TicketId}` message to the kitchen manager. The kitchen manager pushes the ticket onto the queue and, if a worker is idle, dispatches it immediately. The worker receives the ticket, checks out a stove from the pool, cooks for a simulated duration, checks the stove back in, and sends `{ticket_complete, WorkerId, TicketId}` back to the manager. The manager notifies the customer. The customer transitions to `done` and its process terminates normally.

No thread pool. No shared queue protected by a lock. No callback registered on a shared object. Each step in the chain is a message send to a specific process. Each process maintains its own state. If any process crashes at any step, the supervisor tree ensures recovery happens at the right granularity.

This is what Erlang was designed for. The kitchen is a small system. The patterns it uses are the same patterns that run telephone switches that must not go down. Understanding the kitchen — in code, in architecture, in the bare metal of how BEAM schedules and isolates processes — is a compact path to understanding one of the most durable ideas in concurrent systems engineering.

The rest of this book is about the journey to build it.

---

*Next: Chapter 2 — OTP Fundamentals: gen_server, gen_statem, supervisors, and why process isolation beats shared memory.*
