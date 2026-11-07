# Agent companion

A desktop companion that helps a user follow and act on work across their coding agents and watched local applications.

## Language

**Companion**:
The user's desktop character and attention surface across watched work.
_Avoid_: ChatGPT clone

**Avatar**:
A replaceable character pack whose animations express the companion's highest-priority state.
_Avoid_: Theme, skin

**Watched subject**:
An agent thread or local application whose activity, outcomes, and attention requests the companion tracks.

**Agent provider**:
The agent product carrying out work, initially Codex, with additional providers following behind the same harness seam. A model name or subscription plan is not an agent provider.

**Thread**:
A continuing conversation with one agent provider, containing successive turns and any explicitly linked child threads.
_Avoid_: Task (when referring to the conversation)

**Turn**:
One attempt by an agent to respond or carry out work within a thread. A finished turn does not establish that the user's whole task is complete.

**Attention request**:
An unresolved request for user input, permission, or intervention associated with a watched subject. It can coexist with ongoing work.

**Managed thread**:
A thread whose execution is owned by the companion's agent engine.

**Observed thread**:
A thread owned elsewhere whose activity is reported to the companion without taking over execution.

**Historical thread**:
A known conversation for which no current execution observation has been established.

**Companion-started thread**:
A thread initiated through the companion. Where a thread was started does not by itself determine which tools can subsequently observe or control it.

**Independently started thread**:
A thread initiated outside the companion, such as in another agent interface. Discovery of its history alone does not establish live observation or control.

**Freshness**:
The confidence that the last observation still describes current activity: current, stale, or unknown.

**Unread outcome**:
A reported turn or subject result the user has not yet acknowledged in the companion. Acknowledging it does not resolve an attention request.
