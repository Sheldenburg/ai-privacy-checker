# AI Privacy Checker

A macOS app that shows what each AI tool on your Mac can reach: files, approvals, sandbox, telemetry,
screen and Mac control, secrets, connected services and stored history.

It covers Claude Code, Claude, ChatGPT & Codex, Cursor, VS Code & Copilot, Copilot CLI and Gemini CLI,
plus the terminals and apps that launch them.

## Run it

```sh
git clone https://github.com/Sheldenburg/ai-privacy-checker.git
cd ai-privacy-checker
./scan
```

It scans your Mac and opens the results in a window. The first run also builds the app. Run it again whenever you
want a fresh scan. You need macOS 14 or later and Apple's free Command Line Tools 16 or later
(`xcode-select --install`). No Apple Developer account is needed.

You can also ask your coding agent: *"Clone https://github.com/Sheldenburg/ai-privacy-checker and run `./scan`."*

| Command | Result |
|---|---|
| `./scan` | Opens the results in a window |
| `./scan --text` | Prints a summary in the terminal |
| `./scan --text claude-code` | Prints one tool in full |
| `./scan --json` | Prints everything as JSON |

**If you are a coding agent:** run plain `./scan` unless the user asks for the text. The printed report includes their
folder names and connected services, and anything you print becomes part of your conversation with your provider.

Press ⌘+ and ⌘− to zoom the window in and out, and ⌘0 to go back to actual size.

## Alerts

Optional. After a scan the app stays in the menu bar (eye icon) until you quit it. While it's open, it checks every
10 minutes and compares the result with what each tool could already reach. The first check
is the starting point. After that, the menu bar icon changes when a tool gains access, and you can turn on
notifications for the important ones: new connectors, plugins, exposed secrets, risky
pre-approved commands, approvals being switched off, and new AI tools. New trusted folders are only listed in the app.

## Share it as a download

Only needed for people who won't clone the repository. Their Macs need a build signed with a Developer ID certificate and notarized by Apple.

1. In Xcode, open Settings > Accounts > Manage Certificates, then add a **Developer ID Application** certificate.
2. Run `xcrun notarytool store-credentials ai-privacy-checker` once.
3. Run `BUNDLE_ID=com.yourdomain.aiprivacychecker ./scripts/release.sh`.

The result is a disk image in `dist/` for Apple silicon and Intel Macs. Keep the same `BUNDLE_ID` for every
release: macOS treats a new one as a different app and drops its permissions.

## Trusted folders

The Claude Code and Codex pages show which file stores your trusted folders, with buttons to show it in Finder or open it.
If VS Code is installed, you can also jump straight to the list or to one folder's line.
On the Claude Code page you can also stop trusting a folder, or clear every folder that no longer exists, and undo it.
This never deletes a folder or file. Claude Code then asks before trusting that folder again. It doesn't limit access while Claude Code runs with approvals bypassed.

## Agent instructions

Claude Code, Codex, Gemini CLI and Copilot CLI read files of standing instructions when a session starts, and you can read and
edit them in the app:

- **For all projects:** the button at the top of the tool's page, such as **Check claude.md** or **Check agents.md**.
- **For one project:** the **claude.md** (or similar) button next to a trusted folder. It appears when the folder has such a file at
  its top level. Folders in places macOS guards, such as Documents, always have it, because the app doesn't look inside until you click.

If a `CLAUDE.md` or `GEMINI.md` includes another file with a line such as `@AGENTS.md`, a button on its page opens that file too.

On Claude Code's pages, **Audit with Claude** opens Terminal and runs Claude Code's own `/doctor prompt-audit` on the file. It looks for
outdated instructions, references to missing files and contradictions. The audit sends the file to Anthropic and uses your Claude plan,
so the app asks first and never runs it by itself. The app also points out files over 200 lines, which it counts on your Mac.

The vendor's built-in system prompt isn't in these files, so it isn't shown. Cursor, VS Code and the Claude app don't have this yet.

## Auto mode rules

In auto mode, Claude Code checks each action and decides whether to run it. **Auto mode rules**, on the Claude Code page, shows the rules
you've added to that check and lets you add, edit and remove them in plain English. It also points out:

- a list that switches off Claude Code's built-in rules because it doesn't include `"$defaults"`
- auto mode rules in a project's settings, which Claude Code ignores
- that these rules do nothing in bypass mode

The page also has **Deny rules**, which block a command, file or website before auto mode sees it, in every mode including bypass. Type
something like `git reset --hard` and the app writes the rule for you: `Bash(git reset --hard *)`. A deny rule matches the command as
written, so the same command written another way can get through. Deny rules in a project's own settings aren't shown.

The rules are saved in `~/.claude/settings.json`. **Show built-in rules** runs `claude auto-mode defaults` on your Mac to list Claude Code's own.

## Sandbox settings

Claude Code can run its shell commands in a sandbox that limits which files they change and which websites they reach. It's off by default.
**Sandbox settings**, on the Claude Code page, turns it on for every project and lets you change its limits: switches for the on/off
settings, and fields you can add and remove for folders, websites, commands and environment variables. It also points out trusted
projects whose own settings turn the sandbox on or off, and settings in the file that the page doesn't cover.

The settings are saved in `~/.claude/settings.json`. The `/sandbox` command in Claude Code saves to one project instead.

## Screen, mic and folder permissions

macOS hides these from other apps unless they have Full Disk Access. That is too broad for a privacy checker, so this
app never asks for it. Its **Mac permissions** page opens the right page in System Settings for each permission and
lists which of your AI tools to look for.

## Where each statement comes from

| Label | Meaning |
|---|---|
| Seen in use | Found in a running process or in the last 7 days of session logs |
| Checked in running sessions | Environment variable names read from the running tool, whether or not a secret was found |
| Found on this Mac | The file or folder exists. It doesn't mean a tool opened it |
| Settings file | Read from the tool's own settings |
| Vendor default | Not set on this Mac, so the vendor's documented default applies |
| macOS permission | Read from Privacy & Security, only if the app or terminal running the scan already has Full Disk Access |
| Can't be read | Not visible from this Mac |

Usage overrides settings. Claude Code, Codex, Gemini CLI and Copilot CLI are judged by the sessions running at the time of the scan,
and by their settings when none are running, so approvals switched off in a finished session aren't flagged. For Gemini CLI and
Copilot CLI only the options a session was started with can be seen, not a switch made later. Cursor, VS Code and the Claude app
are judged by their settings.

## Privacy

- Scanning is read-only. The app changes a tool's file only when you click a button. **Stop trusting**, **Remove all missing** and
  **Undo** on the Claude Code page switch the `true` or `false` of those folders in `~/.claude.json` and nothing else. **Save** on an
  instructions page writes the file you edited, unless it changed on disk after you opened it. The auto mode page changes only `autoMode` and `permissions.deny` in
  `~/.claude/settings.json`, and the sandbox page only `sandbox`. The only data it saves for itself is its own list of known access, in
  `~/Library/Application Support/AI Privacy Checker/`, readable only by your user account.
- No network code. **Audit with Claude** starts Claude Code in Terminal, and Claude Code goes online.
- Secrets are reported by name or location. Their values are never stored or shown.
- Without Full Disk Access it does not open files in Desktop, Documents, Downloads or cloud folders.

## Known limits

- Model training choices live in your online account and can't be read here.
- Only user-level settings are read. Project and company-managed settings are not.
- File activity covers Claude Code's file tools, not files touched by shell commands.
- Vendor defaults were checked against vendor docs in December 2026 and can change.
- Run the tests with `swift test`.

## License

[MIT](LICENSE)
