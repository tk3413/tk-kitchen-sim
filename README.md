_THIS FILE HAS NOT BEEN CREATED NOR MANIPULATED IN ANY WAY BY AI. ANY AND ALL WORDS CONTAINED HEREIN ARE MY OWN_

# Taimore's Kitchen Simulator

### Purpose

This project's purpose is threefold:

- to dive a mile deep into Erlang's standard library
- to develop a workshop in which I can tinker with concurrent, distributed, event-based, high-throughput systems
- to learn to effectively use Claude's agentic AI so that I can both deliver software and also maximize my learning capacity


### Overview

The project's meant to be a knob turning excercise that investigates the various dimensions of failure that occur under stress. 

In order to achieve this goal, fictious kitchen related scenarios have been created fabricated in the form of message passing to illustrate the introduction of various stressors. Erlang comes out of the box with superpowers in regards to observability, concurrency, hot-swapping deployment, fault tolerance, and debugging. I hope that I'll be able to demonstrate these skills I acquire along the way in this project!


### AI Disclaimer

By default, expect that any and all files in this project have been either created or updated by Artificial Intelligence of some sort unless signified by the following declaration:

_THIS FILE HAS NOT BEEN CREATED NOR MANIPULATED IN ANY WAY BY AI. ANY AND ALL WORDS CONTAINED HEREIN ARE MY OWN_

This is because I feel it necessary to delinate my own work and my own voice. I'm still learning to get my head around this new tool. My goal is to use it as such - as a tool like any other. Not to replace my own sense of wonder, curiosity, or accomplishment, but to supplement it in a way to maximize my ability to deliver software that likely could not have been achieved previously. 


### Demos

#### Milestone 2

Coming soon!

#### Milestone 1

The application is able to build and run from my local terminal. There's not much to it yet. 

```
1> application:which_applications().
[{kitchen_sim,"A concurrent Erlang kitchen simulation",
              "0.1.0"},
 {inets,"INETS  CXC 138 49","9.4"},
 {ssl,"Erlang/OTP SSL application","11.3.1"},
 {public_key,"Public key infrastructure","1.18.1"},
 {asn1,"The Erlang ASN1 compiler version 5.4.1","5.4.1"},
 {crypto,"CRYPTO","5.6"},
 {stdlib,"ERTS  CXC 138 10","7.0.1"},
 {kernel,"ERTS  CXC 138 10","10.3.1"}]
```

Using the `observer` built in, I'm able to visualize the application trees:

![inital_app_tree](./runbooks/m1_screenshots/initial_app_tree.png)

It's Erlang introspecting Erlang using Erlang...so we can see the kernel tree within the BEAM as well:

![kernel_tree](./runbooks/m1_screenshots/kernel_tree.png)

One day I'll dive deeper into all the components whose roles are not immediately discernable. 

The line where `observer`'s capabilities ends is anything below the BEAM - we'll need to use other tools like `msacc` (microstate accounting) and `fprof`. 

At this time, so little is happening that those tools are just showing idle. 