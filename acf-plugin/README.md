# ACF onboarding and delivery checks

This plugin helps a new ACF installation finish setup without replacing the user's global `AGENTS.md`. It offers onboarding for sections it cannot find, and warns when the shared ACF instructions' title is missing or a role prompt loads blank. It does not install instructions, edit the user's files, or start an agent run.

## Install with the hub

Use **acf-opencode**, not stock OpenCode. Copy this directory to `<config directory>/acf-plugin/` as described in [the hub's installation guide](../INSTALL.md). Add `./acf-plugin` to the `plugins` array in a configuration file in that directory. If the configuration file lives elsewhere, use the plugin directory's absolute path. Relative plugin paths resolve from the configuration file, not from the session or the global config directory.

Keep `acf-system.md` in the config directory and list its **absolute** path in `instructions`. The host, not the plugin, loads it. Keep the `# ACF system protocols` title line intact: that is what the plugin checks in the assembled system text.

```jsonc
{
  "plugins": ["./acf-plugin"],
  "instructions": ["/absolute/path/to/opencode/acf-system.md"]
}
```

Merge these entries with your other settings. Use `acf-plugin/`, not `plugin/` or `plugins/`, which the host scans automatically. `index.ts` is the sole runtime entry; no `package.json`, install command, or third-party dependencies are needed.

## What it checks

- **Onboarding:** On each eligible top-level prompt, the plugin checks the global `AGENTS.md` for four level-two or level-three headings (ATX `##` or `###`, or a Setext heading underlined with `-`), without regard to case: `User Profile Parameters` (or `User-<Name> Profile Parameters`), `Platform Notes`, `Authorized Directories`, and `Host`. A heading must have content; a recorded decline counts. The check does not judge that content's accuracy or recognize equivalents under other names. If a section is missing or empty, or the file cannot be read as UTF-8, the notice points the agent to the matching protocols in `acf-onboarding/`. The agent looks for existing equivalents first and, if it finds one, asks the user whether to add the standard heading to it or rename it, since an equivalent under another name is offered again in later sessions; it avoids duplicates and writes only with the user's approval.
- **Parallel sessions:** Windows on the same OpenCode service share a temporary `acf/onboarding.json` in the host's state directory. The named session's eligible prompts refresh the marker; a different session can take over after two hours without refresh. The next eligible top-level prompt that finds all four sections removes it. The host stores one onboarding offer per session, even if the missing sections change, so a session that has received the offer cannot receive it again. Before a session takes the marker, the plugin reads that session's stored notices from the host: a session whose history already holds the offer never takes the marker, though its own prompts still refresh a live marker it holds, and a failed lookup takes no marker. A prompt cancelled before admission stores nothing, so its session can still receive the offer later. A later session can offer again once it can acquire the marker. Use separate state directories for independently started services.
- **Delivery:** The plugin checks assembled system text on each step of the main agent loop, including tool continuations. It can check twice in one step if the request is rendered again. Title, generation and compaction calls use their own system prompts and are not checked. If the title is missing, the plugin reports it once per session per service process: it logs a warning (see *Where the plugin's warnings go*, below), and a top-level session also gets a stored notice. The notice does not start a turn. The host delivers it at the next eligible request, which can be the next prompt after a one-step reply. Subagents only log failures and never receive onboarding.
- **Role prompts:** At the first main-loop step of each session in a service process, the plugin checks the loaded agent catalog for that location in the background. It names agents with empty or whitespace-only `system` text in its warning log and uses the same stored-notice route for top-level sessions. A missing prompt file can leave `system` empty, in which case the agent falls back to OpenCode's stock prompt. An omitted `system` is normal and not reported. Disabled agents are not in the catalog.

The role-prompt check sees resolved text, not which files or variables supplied it. It can report intentional blanks (including Markdown agent files with no body), but not a missing file in an otherwise nonblank prompt. It checks the current catalog, not every model profile. The host's main log identifies missing or unreadable file references. After a fix, make sure the service has reloaded the config (restart it if needed), then open a fresh session to check again.

If you do not see an expected notice or warning, check that the plugin itself loaded. It cannot report its own absence.

Verify installation and changes to `instructions` in a fresh session. The host can keep the original system text in an existing session and deliver additions or removals separately in the conversation. The title check does not read those updates.

`opencode run`, scripts and other plugins that submit top-level prompts can look like a user: with Interlink off their prompts carry no origin metadata, and with it on, a prompt whose origin metadata is missing or unknown still counts as the user's. These prompts can receive onboarding text and keep refreshing the two-hour hold. The plugin does not reject prompts whose origin is unknown; that would also skip some user-facing clients.

## Where the plugin's warnings go

The plugin writes its warnings, lines beginning `acf.hub:`, to the service's error output. A service that acf-opencode's command line, terminal interface or launcher started appends that output to `service-output.log` in the log folder (`acf debug paths log` prints it), if it can open the file. The host's own warnings, such as a missing `{file:…}` reference or an unknown model selector, go to OpenCode's main log in the same folder: `opencode-local.log` when acf-opencode runs from its clone, as the launcher runs it, or `opencode.log` for a release build. Both can hold private text.

The config directory is `OPENCODE_CONFIG_DIR` if nonempty, otherwise `$XDG_CONFIG_HOME/opencode` or `~/.config/opencode`. The state directory is `$XDG_STATE_HOME/opencode` or `~/.local/state/opencode`. If the checks find no problem, they add no text to the model's context.

## Tests

From the hub root, run `bun test ./acf-plugin/test/onboarding.test.ts`. The suite uses temporary files and no network or model credentials. It checks the hooks, heading and file handling, concurrent marker transitions, and blank versus omitted role prompts. The hub build separately typechecks against the selected fork's Promise plugin API. Loading and stored-notice behavior belong to the acf-opencode integration check; mocked hooks do not prove either.
