@tool
class_name ClaudeCliProcess
extends Node

## Runs the official `claude` CLI as a child process and talks to it in its
## stream-json format: one JSON object per line on stdin and stdout.
##
## Reading never blocks the editor: each frame we ask the pipe how many bytes
## are waiting (FIONREAD / PeekNamedPipe under the hood) and read only those.

signal message_received(msg: Dictionary)
signal exited(exit_code: int, stderr_tail: String)

const MAX_READ_PER_FRAME := 4 * 1024 * 1024
const STDERR_TAIL_CHARS := 4000

var _pid: int = -1
var _stdio: FileAccess = null
var _stderr: FileAccess = null
var _line_buf := PackedByteArray()
var _stderr_tail := ""
var _running := false

func _ready() -> void:
	set_process(_running)

## Start the CLI. Returns "" on success or a readable error.
## path/args come from ClaudeCli.launch().
func start(path: String, args: PackedStringArray, executable: String = "") -> String:
	stop()
	if executable.is_empty():
		executable = path
	var info: Dictionary = OS.execute_with_pipe(path, args, true)
	if info.is_empty() or int(info.get("pid", -1)) <= 0:
		return "Could not start the Claude CLI at %s." % executable
	_stdio = info.get("stdio")
	_stderr = info.get("stderr")
	_pid = int(info["pid"])
	_line_buf.clear()
	_stderr_tail = ""
	_running = true
	set_process(true)
	return ""

func is_running() -> bool:
	return _running

## Write one JSON message to the CLI's stdin.
func send(msg: Dictionary) -> bool:
	if not _running or _stdio == null:
		return false
	var line := JSON.stringify(msg) + "\n"
	return _stdio.store_buffer(line.to_utf8_buffer())

## Kill the CLI if it is running. Emits nothing.
func stop() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		OS.kill(_pid)
	_close_pipes()
	_pid = -1
	_running = false
	set_process(false)

func _exit_tree() -> void:
	stop()

func _process(_delta: float) -> void:
	if not _running:
		return
	_drain_stdout()
	_drain_stderr()
	if _running and not OS.is_process_running(_pid):
		# Collect whatever the process wrote just before it exited.
		_drain_stdout()
		_drain_stderr()
		_flush_partial_line()
		var code := OS.get_process_exit_code(_pid)
		var tail := _stderr_tail
		_close_pipes()
		_pid = -1
		_running = false
		set_process(false)
		exited.emit(code, tail)

func _drain_stdout() -> void:
	if _stdio == null:
		return
	var budget := MAX_READ_PER_FRAME
	while budget > 0 and _running:
		var available := int(_stdio.get_length())
		if available <= 0:
			break
		var chunk := _stdio.get_buffer(mini(available, budget))
		if chunk.is_empty():
			break
		budget -= chunk.size()
		_line_buf.append_array(chunk)
		_emit_complete_lines()

func _emit_complete_lines() -> void:
	var start := 0
	while _running:
		var nl := _line_buf.find(10, start)
		if nl < 0:
			break
		var line := _line_buf.slice(start, nl).get_string_from_utf8().strip_edges()
		start = nl + 1
		_handle_line(line)
	if start > 0:
		_line_buf = _line_buf.slice(start)

func _flush_partial_line() -> void:
	if _line_buf.is_empty():
		return
	var line := _line_buf.get_string_from_utf8().strip_edges()
	_line_buf.clear()
	_handle_line(line)

func _handle_line(line: String) -> void:
	if line.is_empty():
		return
	var parsed = JSON.parse_string(line)
	if parsed is Dictionary:
		message_received.emit(parsed)
	else:
		# Not JSON: the CLI printed a plain message (old version, crash banner).
		_append_stderr(line + "\n")

func _drain_stderr() -> void:
	if _stderr == null:
		return
	var available := int(_stderr.get_length())
	if available <= 0:
		return
	var chunk := _stderr.get_buffer(mini(available, 256 * 1024))
	_append_stderr(chunk.get_string_from_utf8())

func _append_stderr(text: String) -> void:
	_stderr_tail += text
	if _stderr_tail.length() > STDERR_TAIL_CHARS:
		_stderr_tail = _stderr_tail.right(STDERR_TAIL_CHARS)

func _close_pipes() -> void:
	if _stdio:
		_stdio.close()
	if _stderr:
		_stderr.close()
	_stdio = null
	_stderr = null
