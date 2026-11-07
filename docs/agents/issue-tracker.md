# Issue tracker: GitHub

Issues and specs live in GitHub Issues for `AlasdairAnderson/tomigarchy`.
Use the `gh` CLI from inside this clone; it infers the repository
from the Git remote.

## Conventions

- Create: `gh issue create --title "..." --body-file <path>`
- Read: `gh issue view <number> --comments`
- Inspect labels: `gh issue view <number> --json labels`
- List: `gh issue list --state open --json number,title,body,labels`
- Comment: `gh issue comment <number> --body-file <path>`
- Label: `gh issue edit <number> --add-label "..."`
- Remove label: `gh issue edit <number> --remove-label "..."`
- Close: `gh issue close <number> --comment "..."`

Use a body file for multiline issue descriptions and comments.

When a skill says "publish to the issue tracker", create a GitHub issue.
When it says "fetch the relevant ticket", read the issue and its comments.

## Pull requests as a triage surface

**PRs as a request surface: no.**

GitHub shares issue and PR numbers. Resolve ambiguous references
with `gh pr view <number>`, falling back to `gh issue view <number>`.

## Wayfinding operations

- Map: one issue labelled `wayfinder:map`, containing Notes,
  Decisions-so-far, and Fog.
- Child: link tickets as GitHub sub-issues. If unavailable, use a task
  list in the map and put `Part of #<map>` in each child.
- Types: `wayfinder:research`, `wayfinder:prototype`,
  `wayfinder:grilling`, and `wayfinder:task`.
- Blocking: use native GitHub issue dependencies. If unavailable,
  put `Blocked by: #<number>` at the top of the child body.
- Frontier: choose the first open child in map order with no open
  blockers and no assignee.
- Claim: `gh issue edit <number> --add-assignee @me`.
- Resolve: comment with the outcome, close the ticket, and append
  a summary and link to the map's Decisions-so-far.
