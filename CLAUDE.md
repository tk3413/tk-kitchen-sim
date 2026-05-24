_THIS FILE HAS NOT BEEN CREATED NOR MANIPULATED IN ANY WAY BY AI. ANY AND ALL WORDS CONTAINED HEREIN ARE MY OWN_

# Project Overview

Dear Claude,

I'm designing this project to create a playground for concurrent and distributed event-driven systems. I'm selecting Erlang as my weapon of choice. 

The intention is to create a simulation of a kitchen where there are knobs to control the number of workers, tickets, stoves, and customers can demonstrate bottlenecks in a world where communication is asynchronous and message queue based. 

I'd like to really push the standard Erlang library to its limits - to showcase its strengths and highlight its weaknesses in 2026. There are certainly limitations to how data must be represented and presented - these are welcome roadblocks which we'll work around however is necessary. I want to avoid library imports at all costs! 

A significant area of focus and attention needs to be on the observability of the platform (and its ability to handle erroneous scenarios) and exploration of code deployment in a production environment without interruption. Wherever possible, publish information in the `book` directory regarding how we'll see, debug, and explore running code. See more about the `book` directory below under the `Special Notes` section. 


## Project Design

I strongly strongly strongly believe in functional programming. I prefer to:

- minimize state manipulation
- write small, immutable, and deterministic functions
- focus on clear interfaces and adherence to fundamental software engineering principles
- drive my development with top down, minimally viable, vertically sliced deliverable units
- publish documentation first, tests next, then verify that my definition of dones match the tests before working, and stubbing heavily once interfaces are set, to create minimally viable products before significant investment is done
- make observability, support, reporting, and pressure testing first class citizens that hold hands every step along the way

rather than:

- highly specialized spaghetti that "works"
- importing a dozen libraries with indescernable names to achieve outcomes that could be done close enoughish via the standard library
- completing a module (horizontal) for the sake of completeness on its own
- throwing together observability, support, and testing at the end

## Special Notes

Some people learn best by doing. Some like to read, others watch videos. There are some that learn via osmosis. I'm one that loves to read. I love books. Along the way, I've created a directory called `book`. This is for you and any agents you spawn. I'd like for you to write me book reports on your work as you go. Pretend I'm going to write a book about this experience. I need to learn more about everything - why certain decisions regarding code are made and how they work down to the bare metal operating system. As you go, refactor the book to have a table of contents, chapters, references, etc. Spawn an agent if there isn't one already called The Worm - their sole responsibility should be to curate information provided by all agents into digestable reading material. 

I've written an A.I. disclaimer at the top of this file: "_THIS FILE HAS NOT BEEN CREATED NOR MANIPULATED IN ANY WAY BY AI. ANY AND ALL WORDS CONTAINED HEREIN ARE MY OWN_". I will do my best to ensure that you do not violate this rule. Assert to any and all agents that they are not to violate it by manipulating any files which contain this disclaimer under any circumstances. 