# G01 — authoritative verification plan

## Finding and basis

The verification report found no requirements-owner-maintained profile/governance or repository CI adapter. The invoked verification skill's completion protocol requires those inputs and a clean, committed candidate for final acceptance. This is a completion prerequisite, not evidence of a product defect. Current implementation changes remain uncommitted; this resolution request does not authorize committing or publication.

## Technical explanation

The installed collector hashes a requirements profile, governance revisions, environment and exact candidate into a plan. Its final gate binds review/resolution evidence to that plan. The previous verification invoked a requirements boundary that reported the missing inputs, so the returned INCOMPLETE cannot be repaired merely by making tests green.

A proposed [profile](profile.draft.json), [governance](governance.draft.json) and [environment](environment.draft.json) now make the choices reviewable. They map the sixteen recorded checks to the existing full suite, typecheck, live smoke, rendered interaction/privacy probes and vendor integrity. All checks remain required; there are no exceptions or failure invalidations. These files are drafts and are not an owner-approved policy.

## Practical impact and uncertainty

Local checks can demonstrate behavior while these inputs are pending. Final completion cannot be approved. A later clean-candidate collector run must also resolve the installed collector's immutable-execution dependency/input requirements for this repo; the draft does not claim that a committed execution recipe or CI adapter has been validated. Repository-specific CI policy is not invented here.

## Options and tradeoffs

1. Adopt this draft as the requirements baseline for the next verification pass. It follows the existing issue and README without waivers; final execution still needs clean-candidate preparation and review.
2. Supply an existing authoritative profile/governance location. This preserves any requirements not discoverable in this checkout and avoids competing policies.
3. Keep this pass limited to local product/test resolution. Final completion remains explicitly blocked; no acceptance requirement is waived.

## Recommendation

Use an existing authoritative profile if one exists; otherwise adopt the proposed requirements baseline. Keep committing and external completion actions separate from this decision.

## Decision needed

For G01, choose whether to adopt the draft, provide the authoritative files, or leave final completion blocked. No implementation fix depends on this choice. No answer is presumed, and draft adoption alone does not authorize committing, pushing, closing the issue or publishing.

## Decision recorded

The user explicitly selected **“Adopt the draft profile”** in the current conversation. The proposed profile, governance and environment are adopted unchanged as the requirements baseline for the next verification pass. Active files: [profile.json](profile.json), [governance.json](governance.json), [environment.json](environment.json). Exact hashes and authorization scope are preserved in [adoption.json](adoption.json); original draft bytes remain intact.

This resolves the policy-source choice. It does not approve an execution recipe, waive any failed evidence, authorize a commit or publication, or establish completed verification.
