# Changelog

## [Unreleased]

- Reskinned the chat panel to feel like Claude in VS Code:
  - One slim header row with the conversation title, a New chat button and a Settings icon (replaces the stacked Settings/Clear/Provider/Model rows)
  - User messages sit in a rounded card; assistant replies are plain text beside an accent dot, with no "You"/"Assistant" labels
  - Code blocks are rounded, use the editor's code font and have icon buttons for Copy and Insert
  - One rounded input box holds the open-script chip, a combined provider/model picker and a Send button that turns into Stop
  - Enter sends and Shift+Enter adds a new line (the custom send shortcut still works)
  - "Thinking" indicator shows elapsed time; inline `code` is tinted
  - Colors follow the editor theme instead of being hardcoded
- Bold and italic text in replies now match the chosen font size
- Errors show as a clean card (title, readable message, what to do, Copy details) instead of a raw JSON dump; the unsent message goes back into the input box
- Claude Proxy: CLI failures return just the readable message, and an expired `claude` login says to run `claude auth login`
- Claude Proxy runs Claude as chat only (`--tools ""`), so it answers with code you can insert instead of stalling on a file-write permission it can't ask for

## [1.1.4] - 2026-10-15

- Cancel during connect/request no longer shows a fake “Local server unreachable” error bubble
- Cancel always drops the pending user turn and any ephemeral error assistant bubble

## [1.1.3] - 2026-10-15

- Cancel mid-stream removes the partial assistant bubble and the unanswered user message
- Clear aborts an in-flight stream so late tokens cannot recreate chat bubbles
- Chat prose is selectable (drag-select, right-click Copy); each message has a Copy button
- Slightly higher scroll deadzone so short mouse drags prefer text selection over scrolling

## [1.1.2] - 2026-10-15

- Soft default AI Chat dock width (~22% of editor width, floor 200px)
- User chat bubbles wrap instead of clipping mid-word
- Markdown fences tolerate stray backticks before code fences
- Narrow-dock layout and toolbar stacking fixes

## [1.1.1]

- Itch-parity chat build (see prior releases)

## [1.1.0]

- Published itch baseline
