# GodotAI

An AI coding assistant built directly into the Godot editor. Chat with Claude, ChatGPT, any OpenRouter model, or local models via Ollama — without leaving Godot. Already have a **Claude Pro or Max subscription**? GodotAI runs the official Claude Code CLI so Claude can read and edit your project as an agent, with no API billing. Prefer fully offline? Connect to Ollama, LM Studio, or any local model — no API key or internet required.

## Features

**Current version: 1.1.4** — see [CHANGELOG.md](./CHANGELOG.md).

- **Chat panel** as an **AI Chat** tab in the top-right editor dock
- **Multi-provider:** Claude Code (your Claude subscription), Anthropic API, OpenAI (ChatGPT), OpenRouter (500+ models), Local (Ollama, LM Studio, llama.cpp)
- **Claude Code agent** — uses your Claude Pro or Max subscription through the official `claude` CLI; Claude reads and edits project files, shows each step (tool rows, task list, inline diffs) and asks before it changes anything
- **Local model support** — run fully offline with Ollama, LM Studio, llama.cpp, or any OpenAI-compatible server; no API key or internet required
- **Streaming responses** — text appears as it is generated, not all at once
- **Markdown rendering** with syntax-highlighted code blocks
- **Insert at Cursor** — click any code block to insert it into the active script
- **Context-aware** — automatically includes your active script and scene tree in the prompt
- **Chat history** — conversations are saved per project and restored on next open
- **Configurable shortcuts** — focus chat, send selected code, send message
- **Full settings dialog** — API key, model, temperature, max tokens, system prompt per provider

## Example

<p align="center">
  <img src="screenshots/editor-view_05x.png" />
</p>

## Requirements

- Godot 4.5 or later
- An API key from at least one of:
  - [Anthropic](https://console.anthropic.com/) (Claude models)
  - [OpenAI](https://platform.openai.com/) (GPT models)
  - [OpenRouter](https://openrouter.ai/) (500+ models from many providers)
  - **None** — if using Claude Code with a Claude subscription, or a local server (Ollama, LM Studio, llama.cpp, etc.)

## Installation

### From the Godot Asset Library (recommended)

1. Open your Godot project.
2. Go to **AssetLib** tab at the top of the editor.
3. Search for **GodotAI**.
4. Click **Download**, then **Install**.
5. Enable the plugin: **Project → Project Settings → Plugins → GodotAI → Enable**.

### Manual installation

1. Download or clone this repository.
2. Copy the `addons/godot_ai/` folder into your project's `addons/` directory.
3. Enable the plugin: **Project → Project Settings → Plugins → GodotAI → Enable**.

## Setup

1. After enabling the plugin, an **AI Chat** tab appears in the top-right dock of the editor.
2. Click the **Settings** button (gear icon) in the panel.
3. Select your provider (Claude Code, Anthropic API, OpenAI, OpenRouter, or Local).
4. Enter your **API key** for that provider. (Not required for Claude Code or local servers.)
5. Choose a model (or type a custom model ID).
6. Click **Save**.
7. Start chatting.

## Providers

| Provider   | Models                              | Notes                              |
|------------|-------------------------------------|------------------------------------|
| Claude Code | Your plan's default, Opus, Sonnet, Haiku | Claude subscription via the `claude` CLI; agent with file edits. See [CLAUDE_CODE_SETUP.md](./CLAUDE_CODE_SETUP.md) |
| Anthropic  | Claude Sonnet 4, Claude Haiku 4, etc. | API key; chat only |
| OpenAI     | GPT-4o, GPT-4 Turbo, GPT-3.5, etc. | —                                  |
| OpenRouter | 500+ models                         | Model list fetched live from API   |
| Local      | Ollama, LM Studio, llama.cpp | Any OpenAI-compatible server; see [OLLAMA_SETUP.md](./OLLAMA_SETUP.md) |

## No API Key Needed: Claude Code & Local Models

### Claude Code — Use Your Claude Subscription

If you have a **Claude Pro or Max subscription**, GodotAI can run the official Claude Code CLI for you. Claude then works as an agent in your project: it reads scripts and scenes, edits files and runs commands, and the panel shows each step with a diff. By default it asks before every edit.

**Quick start:**
1. Install [Claude Code](https://code.claude.com/docs/en/setup) and run `claude auth login` once.
2. In the GodotAI panel, pick **Claude Code** in the model menu (it is the default).
3. Ask for a change, then Accept or Reject each edit as it comes in.

For modes (ask before edits, edit automatically, plan) and troubleshooting, see [CLAUDE_CODE_SETUP.md](./CLAUDE_CODE_SETUP.md).

### Local Models — Fully Offline & Free

Run open-source models on your own hardware with [Ollama](https://ollama.com), [LM Studio](https://lmstudio.ai), [llama.cpp](https://github.com/ggml-org/llama.cpp), or any OpenAI-compatible server. No API key, no internet, no cost.

**Quick start with Ollama:**
1. Install Ollama and pull a model: `ollama pull llama3.2`
2. Open **Settings → Local tab** in the GodotAI panel.
3. Select **Ollama** from the Server Preset dropdown.
4. Click **Refresh** — available models load automatically.
5. Pick a model and start chatting.

For model recommendations and full setup, see [OLLAMA_SETUP.md](./OLLAMA_SETUP.md).

## Keyboard Shortcuts

Default shortcuts (configurable in Settings → General):

| Action               | Default           |
|----------------------|-------------------|
| Focus chat input     | `Ctrl+/`          |
| Send selected code   | `Ctrl+Shift+/`    |
| Send message         | `Ctrl+Enter`      |

## Usage Tips

- **Claude Code:** With a Claude Pro or Max subscription, pick the Claude Code provider and let Claude edit files directly. Use the chip next to the input to switch between *Ask before edits* and *Edit automatically*. See [CLAUDE_CODE_SETUP.md](./CLAUDE_CODE_SETUP.md).
- **Local Models:** Install Ollama and pull a model (`ollama pull llama3.2`), then select the **Ollama** preset in the Local tab — GodotAI auto-detects available models. See [OLLAMA_SETUP.md](./OLLAMA_SETUP.md) for other local server options.
- **Send selected code:** Select code in a script editor, then press `Ctrl+Shift+/` to paste it into the chat input automatically.
- **Insert at Cursor:** In any AI response, hover over a code block and click the **Insert** button to paste the code into the script currently open in the editor.
- **Context:** GodotAI automatically includes your active script content and scene tree structure in the system prompt so the AI understands your project.

## License

Custom proprietary license free to use in personal and commercial Godot projects. Redistribution or resale of the plugin itself is not permitted. See [LICENSE](./LICENSE) for full terms.
