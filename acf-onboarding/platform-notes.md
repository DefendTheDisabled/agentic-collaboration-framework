# Platform Notes — ACF onboarding protocol

Read before building or revising, with the user, the Platform Notes section of their global AGENTS.md.

## What the section is

Platform Notes holds the facts about this machine and installation that agents act on and would otherwise guess, or ask the user for, in every session. It is a lookup table: one line per fact, no narrative.

ACF's protocols and skills call four of these facts by name and expect to find them here, so the section uses these exact terms:

- **projects root**: the folder that holds the user's projects (each such folder, if there are several).
- **agent work folder**: the default place for agents' working files, outside every repository and outside the operating system's temp folder.
- **worktrees root**: the folder that holds task-scoped linked worktrees, outside the repositories they belong to, where the user keeps them in one place; otherwise the section says where they go.
- **State system**: the installed state system by name, or that none is installed, and any other way the user keeps project state. The section states this fact; the rule that reads it is in `acf-system.md`.

The section also gives the operating system, the shell agents' commands run in, the user's preferred terminal, and whether the projects are Git repositories. Where the installation runs models of more than one capability tier, it says which configured models are **Frontier** and which **Standard** (the tiers `/sub-acf-workflows` defines), by the configuration's names and without capability figures, which go stale. Anything further belongs only if agents on this machine would otherwise get it wrong. Folder permissions belong in Authorized Directories, and the acf-opencode installation in Host.

## Establishing it

First look for an equivalent section under another name in the file. If you find one, ask the user whether to add the standard heading to it or rename its heading to the standard one: without a standard heading, the ACF plugin offers this section again in later sessions. Never write a duplicate section, including to record a decline.

Before asking anything, tell the user what the section is for, what building it can change besides the file, and what is sent and saved: what they tell you here goes to the model provider serving this conversation and stays in its history, and the approved section goes into every agent's prompt, and so to each model provider the installation uses.

The system shows most of the facts. Your environment text and shell tool give the platform, the shell, and any agent work folder already configured. The configuration's `plugins` list and your own instructions show a state system, and each role's `model_profiles` shows the models. The session's project suggests a projects root. Draft these as proposals.

Ask only for the rest: the terminal the user prefers, where their projects live if that is not evident, where the agent work folder should go and where they keep linked worktrees (offer a default, such as folders beside the projects root), whether they want `sub-workspace-hygiene`'s guarded cleanup for those worktrees (below), and which models they treat as which tier.

## What changes besides the file

Up to three things, each only with the user's approval of that change:

- Creating the agent work folder and the worktrees root.
- Only if the user wants the guarded cleanup: fixing the worktrees root as the pool root of `sub-workspace-hygiene`'s cleanup programs, which act only beneath it and accept no per-call or environment override. Without a pool, agents do not remove a linked worktree those programs would take: they hand it to the user, or follow a procedure the user has separately approved that first checks it and its linked admin directory for links and mounts. The pool-root file belongs to the operating-system user, so the pool applies to every ACF home that user runs, a test home included, and replacing it for one home replaces it for all. Keep the pool root short, under about 100 characters, and outside every Git repository, including the launcher home's build slots. Once the folder exists, run `pwsh -NoProfile -File "<config directory>/skills/sub-workspace-hygiene/scripts/set-pool-root.ps1" -PoolRoot "<worktrees root>"`. It finds Git (the Git for Windows registry entry, then `PATH`; `-Git "<path>"` names one), writes the folder and that Git to the user's pool-root file (Windows: `<user's Local AppData>\ACF\worktree-cleanup\pool-root.json`; Linux: `<passwd home>/.config/acf/worktree-cleanup/pool-root.json`) and prints one JSON line. If it refuses a package manager's Git shim, run it again with `-Git` and the real Git its message names. If it refuses, report its message: the reason code leads it. A root or a file folder inside a Git working tree refuses, as with a home folder kept under Git for dotfiles; on Linux, so does a root that is a mount point, is reached through a bind mount of a subdirectory, or is not on ext4. An existing file refuses too: replace it only when the user approves, by adding `-Replace`, which reports the root it replaced.
- Setting the top-level `"work_dir": "<agent work folder>"` in the host's configuration, so that the host names the folder in every agent's environment text and sets `OPENCODE_WORK_DIR` in agents' shells. The value is an absolute path, and the host ignores one that overlaps the operating system's temp folder. The config file normally sits in `<config directory>` (often `opencode.jsonc`); the host's `debug paths` command shows the folders. The file is changed only while ACF is stopped, so this change goes through the handoff in `authorized-directories.md`, *Changing the configuration file*, together with any rule changes Authorized Directories brings, so that ACF stops once. After the restart, read the value back and check that your environment text names the folder before the section says so. The work folder also decides where acf-opencode's Interlink client can set up test homes: under `<agent work folder>/interlink/scratch`, and without a work folder (or the client's own `OPENCODE_INTERLINK_V2_SCRATCH_ROOT`) it sets up none. OpenCode reads settings and skills from every folder above a test home, so the client checks the scratch parent and each test project, and every folder above them, both as given and with links resolved, and refuses where any of them holds `.opencode`, `opencode.json` or `opencode.jsonc`, or a `skills` folder or link inside `.claude` or `.agents` (the one exception: a real, non-redirected `.claude/skills` or `.agents/skills` folder in the test home itself). With the work folder as its source, the scratch parent sits under the work folder's real path, so the work folder and every folder above it must pass too. If the user wants test homes, propose a work folder with none of these at or above it: for example, not inside a user folder that holds `.claude/skills`.

None of these changes settles whether agents reach these places without a permission request. Authorized Directories does.

## Writing it

Show the user the whole draft, revise it with them, and write only the text they approve. It goes in `<config directory>/AGENTS.md` (create the file if absent) under `## Platform Notes`. The plugin also accepts `###` and ignores case.

Change nothing else in the file. If the file could not be read as UTF-8 (the onboarding notice says so), show the user what is accessible before writing.

**If the user declines**, record `user declined Platform Notes construction` under `## Platform Notes`. ACF then stops asking; tell the user that removing the line allows a later session to offer onboarding again. **If the user defers**, write nothing. ACF can offer again in a later session once the onboarding hold is free.
