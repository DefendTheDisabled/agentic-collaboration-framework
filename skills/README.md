# ACF skills

Each folder is one skill: a `SKILL.md` whose description tells agents when to load it, plus any reference files it reads. Copy the ones you install to `<config directory>/skills/<name>/`.

## Core

Install all of them. ACF's system protocols and role prompts call these by name.

| Skill | What it is for |
|---|---|
| `sub-acf-standards` | The full reference behind the Work Standards: each standard's claim, rationale, example, failure mode and self-check |
| `sub-acf-workflows` | Building and running multi-agent work: choosing agents, sequencing, verification gates, continuity |
| `meta-acf-workflows` | The conceptual side of constructing multi-agent workflows |
| `prompt-craft` | Writing and reviewing durable, model-visible prompt text |
| `prompt-engineer` | Composing one-task delegation prompts |
| `design-grounding` | Foundational reasoning and review for complex system design |
| `pre-implementation-review` | Reviewing a design or specification before it is built |
| `post-implementation-audit` | Validating and auditing an implementation |
| `deep-reasoning` | Parallel multi-agent analysis with cross-verification |
| `deep-research` | Parallel multi-agent research, synthesis and gap analysis |
| `init-acf` | Setting up a project for ACF and keeping its `AGENTS.md` current |
| `sub-cp-authoring` | Writing, reviewing and implementing change proposals |
| `sub-relay-files` | File-based handoffs, reports and reviews between agents |
| `sub-datetime-protocol` | Sourcing and formatting timestamps for headers and provenance |
| `sub-git-commits` | Commit messages written for agents navigating history |
| `sub-git-hygiene` | Nested repositories, gitlinks and linked worktrees |
| `sub-workspace-hygiene` | Where working files, worktrees and run output go, and when they are removed |
| `spec-dev` | Writing and versioning formal specifications |
| `sub-correspondences` | Direct file-based discussion between agents |

## Optional

| Skill | What it is for |
|---|---|
| `spec-assessment` | Multi-round assessment of a specification |
| `skill-dev` | Developing an existing skill from evidence |
| `meta-skill-creator` | Creating conceptual skills; complements Anthropic's [skill-creator](https://github.com/anthropics/skills) (not included), which covers procedural skills |
| `opencode-recovery-and-field-testing` | Recovering a file version from acf-opencode's snapshot store when Git and other copies lack it, protecting it from cleanup, and field-testing a change to acf-opencode or an every-session plugin before merging it |
| `parse-docs` | Converting PDF, HTML, DOCX, PPTX, XLSX and images to Markdown with Docling or MinerU, each in its own Python venv (the skill's Setup) |
| `sub-feedback-loop-dev` | An observe → diagnose → fix → restart loop in an isolated test environment, for changes that pass their tests but fail in real use; pairs with acf-opencode's `/sub-instance-interlink` |

## For contributors

| Skill | What it is for |
|---|---|
| `contributing-to-acf` | Preparing an issue, design write-up or pull request for one of ACF's repositories, as [CONTRIBUTING.md](../CONTRIBUTING.md) sets out. It is not part of an installation; load it where you work on a contribution. |

## Not here

The state system's skills (`/sams-state-update` and others) ship with SAMS, and ISC's skill ships with ISC. Where a skill mentions one of them and that component is not installed, the skill is simply absent.
