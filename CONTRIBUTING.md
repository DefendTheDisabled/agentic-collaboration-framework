# Contributing to ACF

This policy covers every ACF repository: the hub, [agentic-collaboration-framework](https://github.com/DefendTheDisabled/agentic-collaboration-framework); [acf-opencode](https://github.com/DefendTheDisabled/acf-opencode); [intelligent-context-management](https://github.com/DefendTheDisabled/intelligent-context-management) (ICM); [intersession-coordination](https://github.com/DefendTheDisabled/intersession-coordination) (ISC); and [stateful-agentic-modeling-system](https://github.com/DefendTheDisabled/stateful-agentic-modeling-system) (SAMS). Each repository's own CONTRIBUTING file (for the hub, §10 below) adds what is particular to it: how to print its version and find its logs, its checks and platforms, its design-first areas and non-goals, what counts as a vulnerability there, and how an accepted change lands. Read both.

The most useful thing you can send us is a report we can reproduce. We welcome contributions written by agents, and agents read them first on our side, so this policy is written for both. **If you are an agent, read the [`contributing-to-acf` skill](https://github.com/DefendTheDisabled/agentic-collaboration-framework/blob/main/skills/contributing-to-acf/SKILL.md)** (load it, if your harness loads skills); it turns this policy into steps.

Each element below says what it lets us decide or check. Include an element when it applies, and leave out what serves no decision.

## 1. What ACF supports

ACF runs on **acf-opencode** releases, and that is the only host we support. We don't test ACF on stock OpenCode or on other agent harnesses, and we close reports of problems running it there. The hub, acf-opencode, ICM, ISC and SAMS are MIT-licensed, so you are free to adapt them to another host in your own fork.

- **Errors in the text itself**, such as a wrong fact, a broken link or a contradiction in a prompt or skill, are in scope whichever host you read it on.
- **Upstream bugs.** A problem in code ACF has not changed, which also occurs on the matching upstream OpenCode release, belongs at [anomalyco/opencode](https://github.com/anomalyco/opencode). If you can, check on that upstream release in a separate folder with its own settings, never on a database ACF has opened, and say what happened. If you can't, say so; we check before routing it.
- **Other hosts.** A pull request (PR) that adds support for another host is out of scope: we could not test or maintain it.
- **Versions.** Report against a release: the acf-opencode release, or that no host was involved, and the version of each component involved. Each repository's CONTRIBUTING file says how to print its version. If you can only reproduce on a main branch, give the commit.

## 2. Where it goes

| Your contribution concerns | Repository |
|---|---|
| ACF's system protocols (`acf-system.md`), role prompts, skills, onboarding, the configuration template | agentic-collaboration-framework |
| The host: sessions, tools, permissions, the terminal UI and server, per-role model profiles, the native `interlink` tools for messaging between sessions, the context API plugins use | acf-opencode |
| Context management: ICM's management tools and phases, notices, `icm-cmd`, overflow protection and token counting | intelligent-context-management |
| Coordination between sessions: shared jobs, messages, the machine-wide queue | intersession-coordination |
| The state system | stateful-agentic-modeling-system |

A problem with a plugin goes to the plugin's repository unless acf-opencode causes it. If several repositories are involved, open one issue where the problem starts and link the others; the change then takes one PR per repository, each linking that issue and saying which must land first. If you are unsure, open the issue in the hub and say so.

**Security first.** If a problem could let someone without that access (another user, a remote party, or whoever supplies crafted input) gain access, bypass a permission, read secrets, reach another user's data, or change data they shouldn't be able to, do not disclose it in a public issue, PR, branch, commit or comment. Report it privately through GitHub's private vulnerability reporting (the repository's **Security** tab, **Report a vulnerability**), or by email to defendthedisabled@gmail.com: say what is affected, the versions, how to reproduce it and what it allows, and include a fix if you have one. We acknowledge the report and coordinate disclosure with you. Each repository's CONTRIBUTING or SECURITY file says what counts as a vulnerability there: follow it, and when in doubt, report privately. A bug that loses or damages data without anyone able to trigger it on purpose is an ordinary bug report.

**Contact.** GitHub Issues for everything about the project. Email defendthedisabled@gmail.com only for security reports, conduct problems, private data posted by mistake, and matters that are not about the project.

## 3. How a contribution proceeds

**Straight to a PR:** a typo or documentation fix; or a localized bug fix that comes with a test failing without it, corrects a defect (a crash, a hang, an error where none should occur, or a result the documentation or tests contradict), and changes no interface, default, permission, dependency, stored data, way existing stored data is read, or model-visible text (§6). A repository's CONTRIBUTING file may name further changes that always start as an issue there.

**Issue first, for everything else.** Open an issue with the problem and its evidence, the direction you propose in a paragraph, and what you know of how far it reaches. We answer with a decision:
- **declined**, with the reason;
- **`wanted`**: we would take it. We say whether you write the design or we do, and whether a design write-up (§4) is needed before code;
- **`design agreed`**, after a design write-up we asked for.

Open the PR once the issue carries `wanted`, or `design agreed` where we asked for a design. Only the maintainer's decision, shown by the label, is agreement; a triage agent's comment is not. A PR opened earlier waits, possibly as a draft, until the issue is decided. If the agreed design changes materially, ask again.

**Reach and reversibility set the evidence.** A change needs more evidence the further its effects reach and the harder it is to undo, whatever its line count. A one-line change to a skill acts in every session that loads it; a one-line migration changes users' stored data for good. Design comes first for changes to what these are meant to do: model-visible text (§6); stored data, schemas, migrations and how existing stored data is read; permissions and safety guards; interfaces other components depend on; what is sent to model providers; behaviour that departs from upstream OpenCode; the set of dependencies; defaults; and anything that runs in every session, request or turn, including work added to it. Correcting a defect is not a change to what the code is meant to do, so a bug fix inside a design-first area can still go straight to a PR, unless the repository names it among the kinds that always start as an issue. Each repository's CONTRIBUTING file names its own design-first areas and the interfaces other components use, with examples. If you can't tell how far a change reaches, say so: judging that is our job.

**Necessity.** We take a feature when the component needs it to do its job well. We decline machinery that costs every user without such a need, however well built. Where a repository records a non-goal or a rejected idea, a proposal that revisits it must answer the recorded reason.

**Who checks what.** You supply evidence from what you can see: the public repositories and your own runs. You name the existing behaviour your change could affect, and what you ran. We check again independently, including what only we can see: private sources, other components, release builds. We don't require reviews of your own; if you ran one, tell us what it found.

## 4. Issues

The first lines say what is wrong or proposed, and why it matters. Search open and closed issues first; one problem per issue.

**A bug report** gives:
- **Versions and setup**: the acf-opencode release, component versions, operating system and Bun version; the model and provider; any settings that differ from the release defaults. *An agent harness behaves differently by model and configuration; without these we can't run what you ran.*
- **What happened, and what you expected.**
- **Reproduction**: the fewest steps that show it, run in a separate setup (a scratch folder, root or settings home), never on live data that you or other sessions are using. If you can't reproduce it, say how often it happened and under what conditions.
- **Evidence**: the error, the relevant log lines or a short excerpt, screened (§7).
- **What you checked**: anything you tried that narrows the cause, such as the upstream check (§1).

**A behaviour report** is for an agent that acted wrongly because of ACF's text: a prompt, a skill, a notice, a tool description. It gives:
- what the agent was given: its role, the skills or prompts loaded, the model and provider, and any state or retrieved content that shaped its action, described rather than pasted when it is private;
- what it did, and what the text says or implies it should have done;
- how often: the runs and models you tried, and the outcomes;
- a screened excerpt of one failure.

*Such failures are rates, not fixed steps; the runs show whether the text is at fault.* A behaviour report may end with a short proposal.

**A proposal**, the first issue for a change, gives the problem and its evidence, the direction you propose, and what you know of its reach. Keep it to a paragraph each until we answer (§3), plus the exact current and proposed text when it concerns model-visible text (§6); the design write-up comes when we ask for it.

**A design write-up**, when we ask for one, gives:
- **Problem and evidence.**
- **What changes**: what it is, who or what uses it, how it behaves normally and when something fails, and what it deliberately does not do.
- **Surfaces you found** in the public repositories, and how you searched: the names and terms you looked for. We complete the list against what only we can see.
- **What must still hold**: each existing behaviour or property at risk, with the check that will show it holds, or "unknown". For a removal, what the old part did and where that function goes.
- **Alternatives**, including leaving things as they are, where they matter.
- **Cost**: any new burden and who carries it. For anything that runs in every session, request or turn, its cost when nothing fails (tokens, latency, memory), measured or estimated.
- **Validation**: how the change will be shown to work, and who can run that.
- **Decisions** you ask us to make.

ACF's [`sub-cp-authoring`](https://github.com/DefendTheDisabled/agentic-collaboration-framework/blob/main/skills/sub-cp-authoring/SKILL.md) skill gives more depth on writing a design. Its numbering, filing and project-code conventions are our internal ones, not requirements for you.

**A question** says what you are trying to do and where you are stuck.

## 5. Pull requests

If the repository has a PR template, fill it in: its headings are these elements plus the repository's own. The description gives, as they apply:

| Element | What it lets us decide or check | When |
|---|---|---|
| **What and why**, linking the issue | Whether it matches what was agreed | Always; link the issue where there is one |
| **Changes**, by file or area, including documentation, skills, prompts and configuration that describe the changed code | Whether the change is complete | Always |
| **Verification**: what you ran, on which operating system and toolchain (for a plugin, also the acf-opencode release or commit), and the result; failures, and anything you couldn't run | Which checks to rerun, and what is still unverified | Always; for a docs change, say what you checked |
| **The fix's test**: how you saw it fail without the fix | That the test detects the bug | Bug fixes |
| **What must still hold**: the behaviour your change could affect, with the check for each, or "unknown" | Where to look for regressions | When behaviour changes |
| **Cost when nothing fails** | Whether the cost is earned | When it runs in every session, request or turn |
| **Provenance** (§8) | Whether we may ship it | Always |
| **How it was made**: material help from agents and what it did, with the model family or ID where known; any review and what it changed; or "by hand" | How to choose an independent reviewer, and how to repeat a result | Always |
| **Confirmation** by the accountable person (§8) | Who answers for it | Always |

For a typo or documentation fix, *What and why*, *Changes* and *Confirmation* are enough.

Keep each PR to one concern, and run the checks the repository lists. Your commits may be used as they are, merged or cherry-picked, so write each message in the form the repository's CONTRIBUTING file names; where it names none, `area: concrete action`, with a body that says what changed, why and where, citing the issue. The *When Writing for Upstream* section of ACF's [`sub-git-commits`](https://github.com/DefendTheDisabled/agentic-collaboration-framework/blob/main/skills/sub-git-commits/SKILL.md) skill gives the form. Refer to issues as `#N`, or `owner/repository#N` across repositories. Use `Closes #N` only where the repository merges PRs into its default branch.

**How an accepted change lands.** Some repositories merge accepted PRs. Others are published from a private source; there we apply the change at the source, and it reaches the public repository with a later release. Where your commit is used as it is, you remain its author. Where we have to remake it, we credit you with `Co-authored-by`, using the name and public address you choose; GitHub's no-reply address is fine. When we merge, the merge commit names the PR and its confirmation (§8). When we apply a change at the source, we say so on the PR, close it, and link the public commit or release once one exists. Merged is not released: behaviour changes may wait for testing before a release, and we don't promise release dates. Each repository's CONTRIBUTING file says which route it uses.

## 6. Model-visible text

ACF's system protocols, role prompts, skills, tool and schema descriptions and plugin notices are read by models as instructions, in every session that loads them. So is text that code places in an agent's context: guidance in tool results, injected state and its framing, and command output, help and error messages written for agents. A change of wording can change behaviour everywhere, and text that reads well is not evidence that it works. So a change to model-visible text is design-first unless it only corrects spelling, a broken link, or a fact with no plausible effect on what agents do.

- **In the proposal:** the exact current and proposed text and where it lives; and either the wrong action you observed, as a screened excerpt, or the case the current text leaves unserved and what you expect agents to do there.
- **Before acceptance**, for a claim that the text changes behaviour: runs with the current text and with the proposed text in the same setup (the build, the surfaces actually loaded, the model and configuration, the input), on the case it targets and on a nearby case where a different action is right. Record them so they can be rerun: the exact input, the host and model, the number of runs and every outcome, failures included. An agent that can recite the text may still not act on it, so record what agents do. If you can't run this on acf-opencode, say so, and we will agree who runs it. We repeat material results ourselves, on other model families.
- **For a rewrite**, list what the current text does that the new text must keep.

ACF's [`prompt-craft`](https://github.com/DefendTheDisabled/agentic-collaboration-framework/blob/main/skills/prompt-craft/SKILL.md) skill is how ACF writes and checks this text. Repositories may add their own checks, such as text pinned by tests.

## 7. Writing for review

Contributions written by agents are welcome. We judge a contribution by whether we can evaluate it quickly and trust what it says.

- **A person is accountable.** Someone has read what is posted in their name, stands behind its claims, and can respond to review.
- **Bottom line first**, each element under a recognizable heading, and nothing that doesn't help someone decide or check. Length follows content.
- **Calibrated claims.** A claim backed by evidence in the contribution needs no label; say which claims are inferred, assumed or untested. A claim that something improves quality, speed or cost cites evidence that can be rerun: the method; the data, separate from any data the change was tuned on; criteria fixed before the run; and a control that must come out the other way, showing the method can tell the arms apart. Say what else differs between the arms. Never invent results, paths, versions, issue numbers or quotations.
- **It stands on its own.** Cite only what your reader can open. Restate evidence in plain terms rather than pointing to your private notes, state entries, session IDs or internal documents.
- **Screened.** Quote the lines needed; never attach whole sessions, logs, databases, context snapshots, state exports or job logs. Before anything leaves your machine, a pushed branch included, remove credentials and tokens, usernames and home paths, private repository and project names, personal data, other people's content, and anything from your own work the problem doesn't need. Test fixtures are synthetic or public. We may hide content that exposes such material.
- **Scoped.** One concern per issue or PR, without unrequested refactoring or reformatting.

Code comments, tests and commit messages may cite design documents, change-proposal numbers or other records we have not published; don't imitate them. The public contract is the README, the documentation, command help, schemas, tests, and the specification where a repository publishes one; ask in an issue when a citation matters.

## 8. Licence, provenance and rights

- **MIT.** The hub, acf-opencode, ICM, ISC and SAMS are MIT-licensed. Under GitHub's Terms of Service (section D.6), content you add to a repository that carries a licence notice is licensed under that licence. There is no contributor licence agreement and no commit sign-off requirement.
- **Provenance.** For anything in the PR you know or suspect was copied or closely adapted from elsewhere, name the part, its source and revision, its licence, and where its notices are kept. We accept MIT, BSD, ISC, Apache-2.0 (with its notices) and CC0 material; ask first about anything else, text included. We can't ship GPL- or AGPL-only material, or material without permission to redistribute it. Write "no known third-party material" only after checking what you and any agents produced for the PR, and if you're unsure where something came from, say so. Material whose rights are unresolved is not accepted.
- **Confirmation.** In the PR, the accountable person confirms that they have the right to contribute it under the repository's licence and that they stand behind it. An agent writes that confirmation only when its person has told it to, for that contribution.

## 9. How review works

Response times vary, and we don't promise them.

- **Triage.** Agents read new issues and PRs first. They check support scope, routing and the elements that apply, ask for what is missing, and close what is out of scope, giving the reason. If we ask for something and hear nothing for a month, we close the issue; reply to reopen it. If you think a closure is wrong, reply on the issue: the maintainer reads replies to closed issues.
- **Review.** We check claims on the revision under review, rerunning significant tests, or we say what we could not check. A fix is reviewed and its tests are run. A change that reaches further also gets an independent review by someone who did not write it, from another model family where that adds independence, and a check that what must still hold does. If required evidence is missing, we supply it, narrow the change, or decline it. Some checks use data we cannot publish, such as evaluation sets drawn from private project state; when a change fails one, we say which criterion it failed and give the aggregate result. Answer review findings on substance; if you think one is wrong, say why, with evidence.
- **Decision.** The maintainer, [@NamedIdentity](https://github.com/NamedIdentity), decides. We may implement an accepted proposal ourselves, crediting its author.

## 10. This repository (the hub)

- **Version:** the hub release tag, or the commit if you work from a main branch.
- **What is here is mostly model-visible text** (§6): `acf-system.md`, the role prompts, the skills and the onboarding protocols. Changes to it are design-first unless they only correct spelling, a broken link or a fact with no plausible effect on what agents do. The configuration template is design-first too: it sets agents' permissions and which roles may delegate.
- **Checks:** links and skill references resolve; the configuration template still parses; for a change to the ACF plugin, `bun test ./acf-plugin/test/onboarding.test.ts` from the hub root passes; for text changes, the runs in §6.
- **Commits:** `area: concrete action`, where the area is the skill's name or `acf-system`, `prompts`, `onboarding`, `config` or `docs`.
- **Vulnerabilities here** include a configuration template that grants agents more than its documentation says, and setup or onboarding steps that would expose credentials or write outside what the user approved.
- **How an accepted change lands:** the hub is generated from a private source. We apply an accepted change there; it appears in the next hub release, credited to you, and we close the PR with a note and later a link to that release.
