# Host — ACF onboarding protocol

Read before building or revising, with the user, the Host section of their global AGENTS.md.

## What the section is

Host identifies the acf-opencode installation agents are running in and says where it lives. Agents use it when they investigate the host's behavior, configuration, state or logs, so that they look at this installation and this release, not at a default location, a remembered one, or another installation on the same machine.

A good one states:

- that the host is acf-opencode, the release running, and the date that was read. The release changes when the user updates; the section does not.
- how it is installed: a release build, or a source checkout and its path.
- the config directory and the configuration file in effect.
- where the host keeps its data, state, cache and logs.
- if another OpenCode installation shares the machine, which folders belong to which.

Folder permissions belong in Authorized Directories, and the machine and its tools in Platform Notes.

## Establishing it

First look for an equivalent section under another name in the file. If you find one, ask the user whether to add the standard heading to it or rename its heading to the standard one: without a standard heading, the ACF plugin offers this section again in later sessions. Never write a duplicate section, including to record a decline.

Before asking anything, tell the user what the section is for and what is sent and saved: what they tell you here goes to the model provider serving this conversation and stays in its history, and the approved section goes into every agent's prompt, and so to each model provider the installation uses. The host shows nearly all of it: it reports its own version (for a source checkout, the release is the checkout's tag or commit), `acf debug paths` shows its folders and database, and on a launcher installation `acf-update status` shows the configuration folder and which configuration file is there. Do not run `debug config` yourself: it prints every loaded configuration entry with its source, and its redaction hides only values under secret-like names (such as `password` or `token`), values under `headers`, and URLs carrying credentials, not, for example, a token passed in an MCP server's command arguments. If you need to know which files the configuration was read from, ask the user to run `acf debug config` in a terminal of their own and tell you only those paths. This section usually needs no question. Ask where the system leaves something open, such as which of two installations the user means agents to work in. If the user states a rule about the host, such as who may restart or update it, record it as they state it.

## Writing it

Show the user the whole draft, revise it with them, and write only the text they approve. It goes in `<config directory>/AGENTS.md` (create the file if absent) under `## Host`. The plugin also accepts `###` and ignores case.

Change nothing else in the file. If the file could not be read as UTF-8 (the onboarding notice says so), show the user what is accessible before writing.

**If the user declines**, record `user declined Host construction` under `## Host`. ACF then stops asking; tell the user that removing the line allows a later session to offer onboarding again. **If the user defers**, write nothing. ACF can offer again in a later session once the onboarding hold is free.
