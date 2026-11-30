# Repository layout

This page describes the files in this repository, ACF's roles and its skills. [INSTALL.md](../INSTALL.md), step 3, says which files to copy and where.

## Files

The list names three roles: the Principal (the lead agent the user works with), Associate-Fresh (a reviewer that works only from what its task supplies) and ACF-Explorer (a file finder). [ACF's roles](#acfs-roles), after the list, describes them all.

```
acf-system.md               ACF's system protocols, which every agent receives in its system prompt
                            (INSTALL step 4, item 1 loads it)
acf-onboarding/             four protocols the Principal follows with the user to write the four installation
                            sections (User Profile Parameters, Platform Notes, Authorized Directories, Host)
                            of the global AGENTS.md (INSTALL steps 3 and 5)
acf-plugin/                 the ACF plugin: tells the Principal when an installation section is missing, warns if
                            acf-system.md's title is absent from the system text of a main-loop model request,
                            and warns when a role's prompt loads blank (INSTALL step 5)
prompts/roles/              one prompt per role: text every model receives, plus sections only the listed models
                            receive (INSTALL step 4, item 5)
prompts/base/               the OpenCode-derived base prompt (OpenCode's general instructions for an agent working
                            in it), which the configuration puts before Associate-Fresh's and ACF-Explorer's
                            role prompts
skills/                     one folder per skill; skills/README.md marks core and optional
config/acf-opencode.jsonc   ACF's full configuration: every role with its permissions and model profiles, the
                            lines that load acf-system.md and the plugin, and the acf-opencode settings ACF
                            relies on (INSTALL step 4)
config/config.gitignore     a .gitignore for a configuration folder kept in Git (INSTALL step 3 says how to use it)
CONTRIBUTING.md             the contribution policy for all the ACF repositories
skills/contributing-to-acf/ the contributors' skill (not part of an installation; INSTALL step 3)
LICENSE                     MIT
THIRD_PARTY_NOTICES.md      notices for OpenCode's prompt templates and Google's Gemini system-instruction template
```

## ACF's roles

The configuration defines six agents, called roles; the roles table in `acf-system.md` gives each one's responsibility, and [How ACF works](how-acf-works.md#the-agents) describes how they work together. This list gives what an installation needs to know about each.

- **Principal**: the primary agent, the one the user talks to. It leads the work, holds the *working-model* (its synthesized understanding of the problem: evidence, constraints, decisions and open questions), directs what is kept for later sessions ([INSTALL step 6](../INSTALL.md#6-state)), and delegates to the roles below.
- **Partner**: a subagent that takes over a whole stream of work from the Principal, or plans and runs a multi-agent orchestration for it. It can itself delegate to Associates (Associate-Fresh included), Assistants and ACF-Explorer, and to SAMS's state-manager (below) where SAMS is installed.
- **Associate**: a subagent for analysis, critique and independent review. It takes its subject and method from each task. It cannot start subagents ([INSTALL step 7](../INSTALL.md#7-check-the-installation), item 5, checks this).
- **Associate-Fresh**: an Associate for a review with fresh eyes. Its role prompt directs it to work from the sources and context its task supplies, not to retrieve the project's accumulated state or seek the Principal's working-model, and SAMS, where installed, gives it no briefing by default ([INSTALL step 6](../INSTALL.md#6-state)). Its permissions do not stop its tools from reading project files: the separation comes from its instructions and from what the task gives it.
- **Assistant**: a subagent that carries out a well-defined, bounded task, often on a smaller model.
- **ACF-Explorer**: a subagent for fast file discovery in a codebase. Its shipped role denies OpenCode's built-in editing, web fetch and web search, and keeps the shell ([INSTALL step 7](../INSTALL.md#7-check-the-installation), item 6, checks those denials).

**SAMS** (Stateful Agentic Modeling System) is ACF's optional *state system*: a component that keeps each project's understanding (its decisions, findings, constraints and open questions, as distinct from chat history, files on disk or the service's own records) for later sessions ([INSTALL step 6](../INSTALL.md#6-state)). It adds a seventh role, the **state-manager**, the only agent that writes SAMS's records; SAMS registers that agent with OpenCode itself.

[INSTALL step 4](../INSTALL.md#4-configure), item 4, defines a *model profile*, a named model choice for a role, and fills them in.

## Skills

[INSTALL step 3](../INSTALL.md#3-install-acfs-files) lists the core skills, which every installation copies, and the optional skills; [skills/README.md](../skills/README.md) gives each skill's purpose.

`skill-dev` and `meta-skill-creator` work without Anthropic's [skill-creator](https://github.com/anthropics/skills), which is not included here: both point to it for procedural, test-driven creation of a new skill, which a user who wants it installs from Anthropic's repository.

Both `parse-docs` converters, each installed in a Python venv of its own as its [Setup section](../skills/parse-docs/SKILL.md#setup) describes, were tested on Windows and on Ubuntu 24.04 under WSL2.

### From acf-opencode

`sub-instance-interlink`, the skill and command-line tool for reaching OpenCode sessions on a separate service or in a test home (a separate home used for testing), ships inside acf-opencode at `acf/skills/sub-instance-interlink/`, for Windows and Linux. Setting up a test home needs a scratch parent, a private folder that by default is `interlink/scratch` under the agent work folder ([Platform Notes](installation-details.md#the-four-sections)) or is the folder named by `OPENCODE_INTERLINK_V2_SCRATCH_ROOT`. Neither it nor the test project may have OpenCode settings or skills in it or in any folder above it, checked both as given and with links resolved, except a real, non-redirected `.claude/skills` or `.agents/skills` folder in the test home itself ([What it needs](https://github.com/DefendTheDisabled/acf-opencode/blob/v2.2.5-acf.2/docs/acf/interlink-client.md#what-it-needs)). Its client was tested on Windows 10 and on Ubuntu 24.04 under WSL 2, with test homes and a credential-free local test model; a sign-in with a real provider account has not been tried. It is not in this repository. Two core skills refer to it by name: `sub-acf-workflows`, for the mechanics of tasking and monitoring a session through it, and `sub-workspace-hygiene`, for launching an isolated test environment; so does the optional `sub-feedback-loop-dev`, which uses it to create and stop test homes. A launcher home needs no step to register it: the launcher adds the current build's `acf/skills` each time it starts ACF ([INSTALL step 4](../INSTALL.md#4-configure), *Skills*). On the manual route (running from the clone without the launcher, [INSTALL step 2](../INSTALL.md#2-install-acf-opencode), *Without the launcher*), the first-run guide's registration step lists `acf/skills` in a new home's `skills` setting, and an existing manual home adds it by hand ([INSTALL step 4](../INSTALL.md#4-configure), *Skills*).

### SAMS's skills

SAMS ships skills of its own (`/sams-state-update` and others), and some ACF skills mention them. Without SAMS those skills are absent, the mentions have nothing to load, and nothing else needs installing.
