# Domain docs

This repository uses a single-context layout:

- `CONTEXT.md` at the repository root: domain vocabulary and context.
- `docs/adr/`: architectural decision records.

## Before exploring

Read `CONTEXT.md` and ADRs relevant to the area being explored.

If these files or directories do not exist, proceed silently.
Do not flag their absence or suggest creating them upfront.
The domain-modeling skill creates them lazily as terms and decisions
are resolved.

## Use the glossary's vocabulary

Use terms defined in `CONTEXT.md` when naming domain concepts in
issues, proposals, hypotheses, and tests. Avoid synonyms the glossary
explicitly rejects.

If a needed concept is missing, reconsider the terminology or note
the gap for domain-modeling.

## Flag ADR conflicts

If a proposal contradicts an existing ADR, identify the ADR explicitly
and explain why the decision should be reconsidered.
