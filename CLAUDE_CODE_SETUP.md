# Claude Code Setup (use your Claude subscription)

GodotAI's **Claude Code** provider runs the official [Claude Code](https://code.claude.com/docs/en/setup) command-line tool (`claude`) from inside the editor. It uses your Claude Pro or Max subscription, so there is no API key and no per-token billing.

Claude works as an agent here: it reads your project's files, edits them, and can run commands. Every step shows up in the chat panel, and it asks before it changes anything.

GodotAI only starts the `claude` program and talks to it over its standard input and output. It never reads, copies or reuses your Claude credentials.

## 1. Install Claude Code

Follow the [Claude Code install guide](https://code.claude.com/docs/en/setup). On Windows the native installer puts `claude.exe` in `%USERPROFILE%\.local\bin`; GodotAI looks there, in your `PATH`, and in the usual npm and Homebrew folders.

Check it works in a terminal:

```bash
claude --version
```

## 2. Sign in once

```bash
claude auth login
```

Or, in Godot: open the AI Chat panel, click **Settings → Claude Code** and press **Sign in…**. That opens a terminal running the same command. Press **Check** afterwards to confirm you're signed in.

If your sign-in expires, the chat shows a "Claude sign-in expired" card. Sign in again the same way and resend your message.

## 3. Pick Claude Code in GodotAI

In the panel's model menu (bottom right of the input box), choose **Claude Code** under Provider. It is the default for new installs. In **Settings → Claude Code** you can also:

- **CLI path**: leave empty to find `claude` automatically, or point it at a specific `claude`/`claude.exe`.
- **Model**: `default` uses the model your plan picks; `opus`, `sonnet`, `haiku` and `fable` pick one. You can also switch from the model menu mid-conversation.
- **Edits**: how Claude handles file changes (see below).

## What you'll see

- **Tool rows** such as *Read player.gd* or *Edit player.gd +4 −1*. The dot is grey while it runs, green when done, red when it failed or you rejected it. Click a row to fold its diff or output open or closed.
- **Tasks**: Claude's to-do list for bigger requests, updated as it works.
- **Permission prompts** for anything that needs your OK. Edits show the exact diff with **Accept**, **Accept all edits** and **Reject**; commands show the command with **Yes**, **Yes, don't ask again** and **No**.

Edited scripts reload in the script editor right away.

## Ask before edits, or edit automatically

The chip at the bottom left of the input box sets the mode:

| Mode | What happens |
|------|--------------|
| **Ask before edits** (default) | Claude asks before every file edit and every command that needs permission. |
| **Edit automatically** | File edits go through without asking (you still see each diff). Commands still ask. |
| **Plan mode** | Claude only reads and plans; it changes nothing until you approve its plan. |

"Accept all edits" on an edit prompt switches to **Edit automatically** for the rest of the conversation.

Claude Code's own permission rules still apply (for example rules saved by "don't ask again", or in your `~/.claude/settings.json`).

## Conversations

Each chat is one Claude Code session. Closing and reopening the editor resumes it. **New chat** (the + button) starts a fresh session.

## Troubleshooting

**"Claude Code CLI not found"**: install Claude Code, or set the full path in **Settings → Claude Code → CLI path**. On Windows, Godot started from the Start menu may not see a `PATH` you changed afterwards; restart Godot or set the path.

**"Claude sign-in expired"**: run `claude auth login` (or use **Sign in…**), then send again.

**Claude edits a script you have unsaved changes in**: Godot asks whether to reload the file from disk or keep your version. Save your work before asking Claude to edit the same file.

**Nothing happens after sending**: check **Settings → Claude Code → Check**. If that says you're signed in, try `claude -p "hello"` in a terminal in your project folder to see the CLI's own error.
