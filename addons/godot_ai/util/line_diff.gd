@tool
class_name LineDiff
extends RefCounted

## Line diffs for the agent's file edits.
## A diff is an Array of rows: {"kind": " "|"-"|"+"|"gap", "no": int, "text": String}.
## "no" is the line number shown in the gutter (old number for removed lines,
## new number otherwise); "gap" rows stand for skipped unchanged lines.

const CONTEXT := 3
const MAX_LCS_CELLS := 250000  # past this the middle is shown as remove-all/add-all

## Diff two texts. first_line is the line number of the first line of `old_text`
## in its file (for snippet diffs, such as an Edit's old_string).
static func compute(old_text: String, new_text: String, first_line: int = 1, context: int = CONTEXT) -> Array:
	var a := _split(old_text)
	var b := _split(new_text)
	var ops := _ops(a, b)
	var rows: Array = []
	var o := first_line
	var n := first_line
	for op in ops:
		match op[0]:
			" ":
				rows.append({"kind": " ", "no": n, "text": op[1]})
				o += 1
				n += 1
			"-":
				rows.append({"kind": "-", "no": o, "text": op[1]})
				o += 1
			"+":
				rows.append({"kind": "+", "no": n, "text": op[1]})
				n += 1
	return _trim_context(rows, context)

## Rows from the CLI's structuredPatch (Edit/Write tool results): hunks with
## oldStart/newStart and lines prefixed by " ", "-" or "+".
static func from_structured_patch(hunks) -> Array:
	var rows: Array = []
	if not hunks is Array:
		return rows
	var first := true
	for h in hunks:
		if not h is Dictionary:
			continue
		if not first:
			rows.append({"kind": "gap", "no": 0, "text": ""})
		first = false
		var o := int(h.get("oldStart", 1))
		var n := int(h.get("newStart", 1))
		var lines = h.get("lines", [])
		if not lines is Array:
			continue
		for raw in lines:
			var line := str(raw)
			var kind := line.substr(0, 1) if not line.is_empty() else " "
			var text := line.substr(1)
			match kind:
				"-":
					rows.append({"kind": "-", "no": o, "text": text})
					o += 1
				"+":
					rows.append({"kind": "+", "no": n, "text": text})
					n += 1
				"\\":
					pass  # "\ No newline at end of file"
				_:
					rows.append({"kind": " ", "no": n, "text": text})
					o += 1
					n += 1
	return rows

## Preview of an Edit tool call before it runs: applies the edit to the file's
## current text and diffs the two, so the rows carry real line numbers and a
## few lines of context. Falls back to a snippet diff when old_string is not found.
static func preview_edit(file_path: String, old_string: String, new_string: String, replace_all: bool = false) -> Array:
	if FileAccess.file_exists(file_path) and not old_string.is_empty():
		var content := FileAccess.get_file_as_string(file_path)
		var idx := content.find(old_string)
		if idx >= 0:
			var updated: String
			if replace_all:
				updated = content.replace(old_string, new_string)
			else:
				updated = content.substr(0, idx) + new_string + content.substr(idx + old_string.length())
			return compute(content, updated, 1)
	return compute(old_string, new_string, 1)

## Preview of a Write tool call: whole-file diff against what is on disk now.
static func preview_write(file_path: String, new_content: String) -> Array:
	var old := ""
	if FileAccess.file_exists(file_path):
		old = FileAccess.get_file_as_string(file_path)
	return compute(old, new_content, 1)

static func count(rows: Array) -> Vector2i:
	var added := 0
	var removed := 0
	for r in rows:
		if r.kind == "+":
			added += 1
		elif r.kind == "-":
			removed += 1
	return Vector2i(added, removed)

# ── Internals ────────────────────────────────────────────────────────────────

static func _split(text: String) -> PackedStringArray:
	if text.is_empty():
		return PackedStringArray()
	var t := text.replace("\r\n", "\n")
	if t.ends_with("\n"):
		t = t.substr(0, t.length() - 1)
	return t.split("\n")

## Edit script as [[kind, text], ...]. Common prefix/suffix are matched first,
## then an LCS table runs on the changed middle (if it is small enough).
static func _ops(a: PackedStringArray, b: PackedStringArray) -> Array:
	var pre := 0
	while pre < a.size() and pre < b.size() and a[pre] == b[pre]:
		pre += 1
	var suf := 0
	while suf < a.size() - pre and suf < b.size() - pre and a[a.size() - 1 - suf] == b[b.size() - 1 - suf]:
		suf += 1
	var ops: Array = []
	for i in pre:
		ops.append([" ", a[i]])
	var am := a.slice(pre, a.size() - suf)
	var bm := b.slice(pre, b.size() - suf)
	ops.append_array(_lcs_ops(am, bm))
	for i in range(a.size() - suf, a.size()):
		ops.append([" ", a[i]])
	return ops

static func _lcs_ops(a: PackedStringArray, b: PackedStringArray) -> Array:
	var n := a.size()
	var m := b.size()
	var ops: Array = []
	if n == 0 or m == 0 or n * m > MAX_LCS_CELLS:
		for x in a:
			ops.append(["-", x])
		for y in b:
			ops.append(["+", y])
		return ops
	# dp[i][j] = LCS length of a[i:] and b[j:], flattened.
	var w := m + 1
	var dp := PackedInt32Array()
	dp.resize((n + 1) * w)
	for i in range(n - 1, -1, -1):
		for j in range(m - 1, -1, -1):
			if a[i] == b[j]:
				dp[i * w + j] = dp[(i + 1) * w + j + 1] + 1
			else:
				dp[i * w + j] = maxi(dp[(i + 1) * w + j], dp[i * w + j + 1])
	var i := 0
	var j := 0
	while i < n and j < m:
		if a[i] == b[j]:
			ops.append([" ", a[i]])
			i += 1
			j += 1
		elif dp[(i + 1) * w + j] >= dp[i * w + j + 1]:
			ops.append(["-", a[i]])
			i += 1
		else:
			ops.append(["+", b[j]])
			j += 1
	while i < n:
		ops.append(["-", a[i]])
		i += 1
	while j < m:
		ops.append(["+", b[j]])
		j += 1
	return ops

## Keep `context` unchanged lines around each change; fold the rest into gaps.
static func _trim_context(rows: Array, context: int) -> Array:
	var keep := PackedByteArray()
	keep.resize(rows.size())
	var any_change := false
	for idx in rows.size():
		if rows[idx].kind != " ":
			any_change = true
			for k in range(maxi(0, idx - context), mini(rows.size(), idx + context + 1)):
				keep[k] = 1
	if not any_change:
		return []
	var out: Array = []
	var skipped := false
	for idx in rows.size():
		if keep[idx] == 1:
			if skipped and not out.is_empty():
				out.append({"kind": "gap", "no": 0, "text": ""})
			skipped = false
			out.append(rows[idx])
		else:
			skipped = true
	return out
