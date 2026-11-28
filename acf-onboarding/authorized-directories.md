# Authorized Directories — ACF onboarding protocol

Read before building or revising, with the user, the Authorized Directories section of their global AGENTS.md.

## What the section is

Under ACF's default configuration, the host asks the user before a call it checks reaches a folder outside the session's project, unless an applicable rule or approval says otherwise, and the call waits for the answer. It checks the paths given to the file tools (read, edit, write, patch, glob, grep) and to some other tools, such as the image tool's local files. In the shell it checks the working directory and the paths it can read in directory changes and in a fixed list of file commands, such as `cd`, `cat` and `cp` in Bash or `Set-Location`, `Get-Content` and `Copy-Item` in PowerShell. It does not check redirect targets, paths it cannot resolve, or a path given to any other program, such as `git`, `bun`, `python` or a script: no folder question is asked for them, though the command itself may still need approval to run. A permission rule that allows a folder removes the question for that folder; one that denies it refuses the checked call without asking. Authorized Directories records that effective policy, so that every agent knows before it acts which paths proceed, which are refused and which stop for the user.

The section reports the configuration. It grants nothing. It is true only while the two agree: every folder it lists as allowed or denied has a rule in effect that does so, every approval it records has the scope it states, and what it says of every other folder matches the rules and the limits of the check above. A folder listed as allowed without a rule still asks where the check applies, and agents that planned on it stall.

The rules are approvals, not a sandbox: an allowed shell command runs with the user's own rights, and the folder rules do not confine the programs it starts. If the user takes the list for containment, say so.

## The rules

Folder rules are entries in the top-level `permissions` list of the host's configuration:

```jsonc
{ "action": "external_directory", "resource": "<path>/**", "effect": "allow" }
```

ACF's configuration starts with the catch-all `{ "action": "external_directory", "resource": "*", "effect": "ask" }`, followed by an allow for OpenCode's own temp folder. The last matching entry decides, so an allow goes after the catch-all. The config file normally sits in `<config directory>` (often `opencode.jsonc`); the host's `debug paths` command shows the folders.

A successful access is not evidence of a rule: the host lets some access through itself (for projects in a local folder, reads, greps and globs whose resolved path is under the operating system's temp folder skip only the outside-folder ask; an explicit deny, a plugin permission hook that denies, and each tool's own permission still apply, and a link or junction there whose target is outside the temp folder does not get this exemption: the outside-folder rule then matches the requested path, not the place the link leads), and an approval the user saved while working covers one project. List a folder as allowed or denied only where a rule you have read does so. Record an approval the user saved only as the user reports it, with the project it covers.

## Establishing it

First look for an equivalent section under another name in the file. If you find one, ask the user whether to add the standard heading to it or rename its heading to the standard one: without a standard heading, the ACF plugin offers this section again in later sessions. Never write a duplicate section, including to record a decline.

Before asking anything, tell the user what the section does, that building it can change permission rules, each only with their approval, and what is sent and saved: what they tell you here goes to the model provider serving this conversation and stays in its history, and the approved section goes into every agent's prompt, and so to each model provider the installation uses.

Read the current rules first, explicit denials included, and draft from them. Then ask which further trees agents should reach without asking. The usual candidates are the places Platform Notes names (the projects root, the agent work folder, the worktrees root) and the host's temp root; the user may name others. Prefer the narrowest tree that serves: an allow on a parent covers everything beneath it, credentials and unrelated files included. Ask too whether the user wants agents to ask before a command reads or writes a path the host does not check, outside the project and the folders the section allows; if so, the section states that as an instruction to agents. Either way, it says that a refused or unanswered request is not permission to reach the same path another way.

## Changing the rules

**A permission change widens what agents can reach without asking. Never add, widen or remove a rule without the user's explicit approval of the exact entries.** Show the entries as they will be written. Approval of the section's text is not approval of a rule change.

After a change, confirm that access to a newly allowed folder proceeds without a request before the section says it does. If the user wants no rule change, the section reports the rules as they stand.

## Changing the configuration file

The host reads its configuration file when its service starts, and the file is changed only while ACF is stopped. Stopping the service ends your turn, since your session runs on it, so approved entries reach the file this way, in one stop with any `work_dir` line Platform Notes brings:

1. Show the user each exact entry and where it goes: a rule in the top-level `permissions` list after the catch-all and before the credential-file denies, which stay last; `work_dir` at the top level.
2. The user closes this installation's windows and stops ACF, on a launcher installation with `acf-update stop`, in a terminal of their own.
3. With ACF stopped, the user, or an agent of theirs that does not run on this service, saves the entries.
4. The user starts ACF again, reopens this session and asks you to continue.
5. Read the entries back from the file, then confirm their effect before any section says so.

## Writing it

Show the user the whole draft, revise it with them, and write only the text they approve. It goes in `<config directory>/AGENTS.md` (create the file if absent) under `## Authorized Directories`. The plugin also accepts `###` and ignores case.

Change nothing else in the file. If the file could not be read as UTF-8 (the onboarding notice says so), show the user what is accessible before writing.

**If the user declines**, record `user declined Authorized Directories construction` under `## Authorized Directories`. ACF then stops asking; tell the user that removing the line allows a later session to offer onboarding again. **If the user defers**, write nothing. ACF can offer again in a later session once the onboarding hold is free.
