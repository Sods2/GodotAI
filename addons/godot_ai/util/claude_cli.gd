@tool
class_name ClaudeCli
extends RefCounted

## Helpers for locating and signing in to the official Claude Code CLI.
## GodotAI never reads or reuses the CLI's credentials: it only runs `claude`.

const INSTALL_URL := "https://code.claude.com/docs/en/setup"

## Absolute path of the claude executable, or "" when it cannot be found.
## `override_path` (from Settings) wins when it points at a real file.
static func find(override_path: String = "") -> String:
	if not override_path.strip_edges().is_empty():
		var p := override_path.strip_edges()
		return p if FileAccess.file_exists(p) else ""
	var is_windows := OS.get_name() == "Windows"
	var names: PackedStringArray = ["claude.exe", "claude.cmd"] if is_windows else ["claude"]
	var sep := ";" if is_windows else ":"
	var dirs := OS.get_environment("PATH").split(sep, false)
	var home := OS.get_environment("USERPROFILE") if is_windows else OS.get_environment("HOME")
	if not home.is_empty():
		# Native installer location on every OS.
		dirs.append(home.path_join(".local/bin"))
		dirs.append(home.path_join(".claude/local"))
	if is_windows:
		var appdata := OS.get_environment("APPDATA")
		if not appdata.is_empty():
			dirs.append(appdata.path_join("npm"))
	else:
		dirs.append("/usr/local/bin")
		dirs.append("/opt/homebrew/bin")
		dirs.append("/usr/bin")
		if not home.is_empty():
			dirs.append(home.path_join(".npm-global/bin"))
	for dir in dirs:
		if dir.is_empty():
			continue
		for n in names:
			var candidate := dir.path_join(n)
			if FileAccess.file_exists(candidate):
				return candidate
	return ""

## How to start the CLI: {path, args, via_shell}. npm installs `claude.cmd` on
## Windows, and CreateProcess cannot run batch files. Going through cmd.exe
## mangles quoted arguments, so run the npm package's cli.js with node instead,
## and only fall back to cmd.exe (via_shell = true) when that is not found.
static func launch(exe: String, args: PackedStringArray) -> Dictionary:
	if OS.get_name() == "Windows" and exe.get_extension().to_lower() in ["cmd", "bat"]:
		var dir := exe.get_base_dir()
		var cli := dir.path_join("node_modules/@anthropic-ai/claude-code/cli.js")
		if FileAccess.file_exists(cli):
			var node := dir.path_join("node.exe")
			if not FileAccess.file_exists(node):
				node = _which("node.exe")
			if not node.is_empty():
				return {"path": node, "args": PackedStringArray([cli]) + args, "via_shell": false}
		return {"path": "cmd.exe", "args": PackedStringArray(["/d", "/c", exe]) + args, "via_shell": true}
	return {"path": exe, "args": args, "via_shell": false}

static func _which(name: String) -> String:
	var sep := ";" if OS.get_name() == "Windows" else ":"
	for dir in OS.get_environment("PATH").split(sep, false):
		var candidate := dir.path_join(name)
		if FileAccess.file_exists(candidate):
			return candidate
	return ""

## Run `claude auth status` and return {ok: bool, logged_in: bool, text: String}.
## Blocks briefly (the command only reads local state).
static func auth_status(exe: String) -> Dictionary:
	if exe.is_empty():
		return {"ok": false, "logged_in": false, "text": "Claude CLI not found."}
	var output := []
	var l := launch(exe, PackedStringArray(["auth", "status", "--json"]))
	var code := OS.execute(l.path, l.args, output, true)
	var text := "\n".join(output).strip_edges()
	var data = JSON.parse_string(text)
	if data is Dictionary:
		var logged_in := bool(data.get("loggedIn", data.get("logged_in", false)))
		var who := str(data.get("email", data.get("account", "")))
		var method := str(data.get("authMethod", data.get("subscriptionType", "")))
		var summary := "Signed in" if logged_in else "Not signed in"
		if logged_in and not who.is_empty():
			summary += " as " + who
		if logged_in and not method.is_empty():
			summary += " (%s)" % method
		return {"ok": true, "logged_in": logged_in, "text": summary}
	return {"ok": code == 0, "logged_in": code == 0, "text": text if not text.is_empty() else "claude auth status exited with code %d" % code}

## Open a terminal window running `claude auth login`, so the user signs in
## with the CLI's own flow. Returns "" on success or an error.
static func open_login_terminal(exe: String) -> String:
	if exe.is_empty():
		return "Claude CLI not found. Install it from " + INSTALL_URL
	var pid := -1
	match OS.get_name():
		"Windows":
			# open_console gives the sign-in its own console window.
			var l := launch(exe, PackedStringArray(["auth", "login"]))
			pid = OS.create_process(l.path, l.args, true)
		"macOS":
			var script := "tell application \"Terminal\" to do script \"'%s' auth login\"" % exe.replace("'", "'\\''")
			pid = OS.create_process("osascript", ["-e", script, "-e", "tell application \"Terminal\" to activate"])
		_:
			for term in ["x-terminal-emulator", "gnome-terminal", "konsole", "xfce4-terminal", "xterm"]:
				var args: PackedStringArray
				if term == "gnome-terminal":
					args = ["--", exe, "auth", "login"]
				else:
					args = ["-e", exe, "auth", "login"]
				pid = OS.create_process(term, args)
				if pid > 0:
					break
	if pid <= 0:
		return "Could not open a terminal. Run `claude auth login` yourself, then try again."
	return ""
