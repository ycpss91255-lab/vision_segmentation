#!/usr/bin/env bats

setup() {
  load test_helper
  FIX="${VS_SRC}/test/fixtures/no_comments"
}

nc_scan() {
  python3 -I - "$@" <<'PY'
import io
import os
import re
import subprocess
import sys
import tokenize

SUFFIX_KINDS = {
    ".rs": "rust",
    ".sh": "shell",
    ".bash": "shell",
    ".bats": "shell",
    ".py": "python",
    ".yaml": "yaml",
    ".yml": "yaml",
    ".toml": "toml",
    ".xml": "xml",
    ".awk": "awk",
}
OUT_OF_SCOPE = (".base/", "test/fixtures/no_comments/", "test/fixtures/param_lint/")
SPDX_LINE = re.compile(r"(#|//|/\*|<!--)\s*SPDX-[A-Za-z-]+:")
TOOL_DIRECTIVE = re.compile(r"#\s*(shellcheck|hadolint)(\s+[a-z-]+=[^\s#]+)+\s*")
DOCKER_PARSER_DIRECTIVE = re.compile(r"#\s*(syntax|escape|check)\s*=")
HEREDOC_START = re.compile(r"<<(-?)[ \t]*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2")
RUST_RAW_STRING = re.compile(r"(?<![A-Za-z0-9_])[bc]?r(#*)\"")
YAML_BLOCK_SCALAR = re.compile(r"(^|\s)[|>][-+0-9]*$")
YAML_RUN_KEY = re.compile(r"^\s*(-\s+)?run:\s")
XML_COMMENT_OR_CDATA = re.compile(r"<!\[CDATA\[.*?\]\]>|<!--.*?-->", re.S)
SHELL_WORD_BREAKS = set(" \t\n;&|()<>")
YAML_QUOTE_OPENERS = set(" \t[{,:-")
AWK_REGEX_FOLLOWS = set("(,~!{};&|?:=<>+-*%^")


def kind_of(path):
    name = os.path.basename(path)
    if name == "justfile":
        return "just"
    if name.startswith("Dockerfile"):
        return "docker"
    if name in (".gitignore", ".dockerignore"):
        return "ignore"
    return SUFFIX_KINDS.get(os.path.splitext(name)[1])


def is_kept(comment):
    return bool(SPDX_LINE.match(comment) or TOOL_DIRECTIVE.fullmatch(comment))


def line_end(text, i):
    end = text.find("\n", i)
    return len(text) if end < 0 else end


def skip_past(text, i, line, terminator):
    j = text.find(terminator, i)
    if j < 0:
        return len(text), line + text.count("\n", i)
    return j + len(terminator), line + text.count("\n", i, j)


def skip_escaped(text, i, line, terminator):
    while i < len(text):
        if text[i] == "\\":
            line += text.startswith("\n", i + 1)
            i += 2
        elif text.startswith(terminator, i):
            return i + len(terminator), line
        else:
            line += text[i] == "\n"
            i += 1
    return len(text), line


def skip_shell_quoted(text, i, line, quote):
    while i < len(text):
        c = text[i]
        if c == "\\":
            line += text.startswith("\n", i + 1)
            i += 2
        elif c == quote:
            return i + 1, line
        elif text.startswith("$(", i):
            i, line = skip_shell_nested(text, i + 2, line, "(", ")")
        else:
            line += c == "\n"
            i += 1
    return len(text), line


def skip_shell_nested(text, i, line, opener, closer):
    depth = 1
    while i < len(text):
        c = text[i]
        if c == "\\":
            line += text.startswith("\n", i + 1)
            i += 2
        elif c == "'":
            i, line = skip_past(text, i + 1, line, "'")
        elif c in "\"`":
            i, line = skip_shell_quoted(text, i + 1, line, c)
        elif c == opener:
            depth += 1
            i += 1
        elif c == closer:
            depth -= 1
            i += 1
            if depth == 0:
                return i, line
        else:
            line += c == "\n"
            i += 1
    return len(text), line


def skip_heredoc_body(text, i, line, word):
    while i < len(text):
        end = line_end(text, i)
        body_line = text[i:end]
        i = end + 1
        line += 1
        if body_line.strip() == word:
            break
    return min(i, len(text)), line


def shell_comment_lines(text, first_line=1):
    found = set()
    i, line = 0, first_line
    heredocs = []
    at_word_start = True
    while i < len(text):
        c = text[i]
        if c == "\n":
            i += 1
            line += 1
            for word in heredocs:
                i, line = skip_heredoc_body(text, i, line, word)
            heredocs = []
            at_word_start = True
            continue
        if c == "#" and at_word_start:
            end = line_end(text, i)
            comment = text[i:end]
            shebang = i == 0 and line == 1 and comment.startswith("#!")
            if not shebang and not is_kept(comment):
                found.add(line)
            i = end
            continue
        if text.startswith("\\\n", i):
            i += 2
            line += 1
            at_word_start = True
            continue
        at_word_start = False
        if c == "\\":
            i += 2
        elif c == "'":
            i, line = skip_past(text, i + 1, line, "'")
        elif c in "\"`":
            i, line = skip_shell_quoted(text, i + 1, line, c)
        elif text.startswith("${", i):
            i, line = skip_shell_nested(text, i + 2, line, "{", "}")
        elif text.startswith("$#", i):
            i += 2
        elif text.startswith("<<", i) and not text.startswith("<<<", i) and HEREDOC_START.match(text, i):
            heredoc = HEREDOC_START.match(text, i)
            heredocs.append(heredoc.group(3))
            i = heredoc.end()
        else:
            at_word_start = c in SHELL_WORD_BREAKS
            i += 1
    return found


def recipe_shebang_lines(text):
    rows = text.split("\n")
    shebangs = set()
    for r in range(1, len(rows)):
        row, previous = rows[r], rows[r - 1]
        if row[:1] in " \t" and row.lstrip().startswith("#!") and previous.strip() and previous[:1] not in " \t":
            shebangs.add(r + 1)
    return shebangs


def just_comment_lines(text):
    return shell_comment_lines(text) - recipe_shebang_lines(text)


def docker_comment_lines(text):
    directives = set()
    for r, row in enumerate(text.split("\n")):
        if not DOCKER_PARSER_DIRECTIVE.match(row):
            break
        directives.add(r + 1)
    return shell_comment_lines(text) - directives


def rust_quote_end(text, i):
    if text.startswith("\\", i + 1):
        return text.find("'", i + 3) + 1 or len(text)
    if text.startswith("'", i + 2):
        return i + 3
    return i + 1


def rust_comment_lines(text):
    found = set()
    i, line = 0, 1
    while i < len(text):
        c = text[i]
        raw_string = RUST_RAW_STRING.match(text, i)
        if c == "\n":
            line += 1
            i += 1
        elif text.startswith("//", i):
            end = line_end(text, i)
            if not is_kept(text[i:end]):
                found.add(line)
            i = end
        elif text.startswith("/*", i):
            start_line, kept = line, is_kept(text[i:line_end(text, i)])
            depth, i = 1, i + 2
            while i < len(text) and depth:
                if text.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif text.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    line += text[i] == "\n"
                    i += 1
            if not kept:
                found.update(range(start_line, line + 1))
        elif raw_string:
            i, line = skip_past(text, raw_string.end(), line, '"' + raw_string.group(1))
        elif c == '"':
            i, line = skip_escaped(text, i + 1, line, '"')
        elif c == "'":
            i = rust_quote_end(text, i)
        else:
            i += 1
    return found


def python_comment_lines(text):
    found = set()
    for token in tokenize.generate_tokens(io.StringIO(text).readline):
        if token.type != tokenize.COMMENT:
            continue
        row, col = token.start
        if row == 1 and col == 0 and token.string.startswith("#!"):
            continue
        if not is_kept(token.string):
            found.add(row)
    return found


def yaml_row_comment_column(row, quote):
    j = 0
    while j < len(row):
        c = row[j]
        if quote == "'":
            if row.startswith("''", j):
                j += 1
            elif c == "'":
                quote = None
        elif quote == '"':
            if c == "\\":
                j += 1
            elif c == '"':
                quote = None
        elif c in "'\"" and (j == 0 or row[j - 1] in YAML_QUOTE_OPENERS):
            quote = c
        elif c == "#" and (j == 0 or row[j - 1] in " \t"):
            return j, quote
        j += 1
    return None, quote


def indent_of(row):
    return len(row) - len(row.lstrip())


def yaml_comment_lines(text):
    found = set()
    rows = text.split("\n")
    quote = None
    r = 0
    while r < len(rows):
        row = rows[r]
        column, quote = yaml_row_comment_column(row, quote)
        code = row if column is None else row[:column]
        if column is not None and not is_kept(row[column:]):
            found.add(r + 1)
        r += 1
        if quote is not None or not YAML_BLOCK_SCALAR.search(code.rstrip()):
            continue
        parent_indent, body_start = indent_of(row), r
        while r < len(rows) and (not rows[r].strip() or indent_of(rows[r]) > parent_indent):
            r += 1
        if YAML_RUN_KEY.match(code):
            body = rows[body_start:r]
            margin = min((indent_of(b) for b in body if b.strip()), default=0)
            script = "\n".join(b[margin:] for b in body)
            found.update(shell_comment_lines(script, first_line=body_start + 1))
    return found


def toml_comment_lines(text):
    found = set()
    i, line = 0, 1
    while i < len(text):
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif text.startswith('"""', i):
            i, line = skip_escaped(text, i + 3, line, '"""')
        elif text.startswith("'''", i):
            i, line = skip_past(text, i + 3, line, "'''")
        elif c == '"':
            i, line = skip_escaped(text, i + 1, line, '"')
        elif c == "'":
            i, line = skip_past(text, i + 1, line, "'")
        elif c == "#":
            end = line_end(text, i)
            if not is_kept(text[i:end]):
                found.add(line)
            i = end
        else:
            i += 1
    return found


def xml_comment_lines(text):
    found = set()
    for match in XML_COMMENT_OR_CDATA.finditer(text):
        if not match.group().startswith("<!--") or is_kept(match.group()):
            continue
        first = text.count("\n", 0, match.start()) + 1
        found.update(range(first, first + match.group().count("\n") + 1))
    return found


def ignore_file_comment_lines(text):
    return {
        r + 1
        for r, row in enumerate(text.split("\n"))
        if row.lstrip().startswith("#") and not is_kept(row.lstrip())
    }


def awk_regex_end(text, i):
    in_bracket = False
    while i < len(text) and text[i] != "\n":
        c = text[i]
        if c == "\\":
            i += 2
            continue
        if in_bracket:
            in_bracket = c != "]"
        elif c == "[":
            in_bracket = True
        elif c == "/":
            return i + 1
        i += 1
    return i


def awk_comment_lines(text):
    found = set()
    i, line = 0, 1
    previous = ""
    while i < len(text):
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
            previous = ""
        elif c in " \t":
            i += 1
        elif c == "#":
            end = line_end(text, i)
            comment = text[i:end]
            shebang = i == 0 and comment.startswith("#!")
            if not shebang and not is_kept(comment):
                found.add(line)
            i = end
        elif c == '"':
            i, line = skip_escaped(text, i + 1, line, '"')
            previous = c
        elif c == "/" and (not previous or previous in AWK_REGEX_FOLLOWS):
            i = awk_regex_end(text, i + 1)
            previous = c
        else:
            previous = c
            i += 1
    return found


SCANNERS = {
    "awk": awk_comment_lines,
    "rust": rust_comment_lines,
    "shell": shell_comment_lines,
    "python": python_comment_lines,
    "yaml": yaml_comment_lines,
    "toml": toml_comment_lines,
    "xml": xml_comment_lines,
    "just": just_comment_lines,
    "docker": docker_comment_lines,
    "ignore": ignore_file_comment_lines,
}


def tracked_code_files(root):
    listed = subprocess.run(["git", "-C", root, "ls-files", "-z"], check=True, capture_output=True)
    return [
        path
        for path in listed.stdout.decode().split("\0")
        if path and not path.startswith(OUT_OF_SCOPE) and kind_of(path)
    ]


def report_comments(shown_as, path):
    with open(path, encoding="utf-8") as source:
        text = source.read()
    rows = text.split("\n")
    lines = sorted(SCANNERS[kind_of(path)](text))
    for line in lines:
        print(f"{shown_as}:{line}: {rows[line - 1].strip()}")
    return len(lines)


def main(mode, args):
    if mode == "files":
        print("\n".join(tracked_code_files(args[0])))
        return 0
    if mode == "repo":
        targets = [(p, os.path.join(args[0], p)) for p in tracked_code_files(args[0])]
    else:
        targets = [(p, p) for p in args]
    unknown = [p for _, p in targets if not kind_of(p)]
    if unknown:
        print("unknown file kind: " + " ".join(unknown))
        return 2
    counts = [report_comments(shown, p) for shown, p in targets if os.path.isfile(p)]
    if not any(counts):
        return 0
    print(f"comments: {sum(counts)} lines in {sum(1 for n in counts if n)} files")
    return 1


sys.exit(main(sys.argv[1], sys.argv[2:]))
PY
}

nc_check_fixture() {
  local src="$1" dir name
  dir="${BATS_TEST_TMPDIR}/$(basename "$(dirname "${src}")")"
  name="$(basename "${src}" .fixture)"
  mkdir -p "${dir}"
  cp "${src}" "${dir}/${name}"
  NC_FILE="${dir}/${name}"
  run nc_scan check "${NC_FILE}"
}

@test "scanned files are tracked code outside .base/ and the comment fixtures" {
  local f
  run nc_scan files "${VS_SRC}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  for f in justfile .gitignore setup.toml test/docker/Dockerfile.spec \
    modules/confidence_gate/Dockerfile modules/confidence_gate/justfile \
    modules/confidence_gate/core/src/lib.rs modules/confidence_gate/ros/package.xml \
    modules/confidence_gate/launch/confidence_gate.launch.xml \
    modules/confidence_gate/config/confidence_gate.param.yaml .github/workflows/main.yaml \
    script/lint/param_schema.py script/lint/param_no_default.sh \
    test/bats/repo/test_helper.bash test/bats/repo/ci.bats; do
    grep -qxF "${f}" <<<"${output}" || vs_fail "not scanned: ${f}"
  done
  if grep -E '^(\.base/|test/fixtures/(no_comments|param_lint)/)|\.md$' <<<"${output}"; then
    vs_fail "out of scope files scanned"
  fi
}

@test "clean fixtures report nothing: shebang, SPDX, tool and parser directives, # in strings and heredocs" {
  local f n=0
  for f in "${FIX}"/clean/*.fixture "${FIX}"/clean/.*.fixture; do
    [ -f "${f}" ] || continue
    nc_check_fixture "${f}"
    if [ "${status}" -ne 0 ] || [ -n "${output}" ]; then
      vs_fail "$(basename "${f}"): exit ${status}"$'\n'"${output}"
    fi
    n=$((n + 1))
  done
  [ "${n}" -eq 17 ] || vs_fail "expected 17 clean fixtures, found ${n}"
}

@test "violation fixtures report exactly their comment lines" {
  local spec name want got n=0
  for spec in lib.rs:1,2,4,5,6,8,10,11 script.sh:2,3,4,8,9 test.bats:2,4 tool.py:2,3 \
    workflow.yaml:1,2,8,10,11 Cargo.toml:1,3 launch.xml:2,4,5 justfile:1,3,4 \
    Dockerfile:3,4,6,7 .gitignore:1 .dockerignore:2 directive.sh:2,4 scan.awk:2,3,4,5,6; do
    name="${spec%%:*}" want="${spec#*:}"
    nc_check_fixture "${FIX}/violation/${name}.fixture"
    [ "${status}" -eq 1 ] || vs_fail "${name}: exit ${status}"$'\n'"${output}"
    got=$(sed -nE 's/^[^:]+:([0-9]+): .*/\1/p' <<<"${output}" | paste -sd, -)
    [ "${got}" = "${want}" ] || vs_fail "${name}: want ${want}, got ${got}"$'\n'"${output}"
    n=$((n + 1))
  done
  [ "${n}" -eq "$(find "${FIX}/violation" -name '*.fixture' | wc -l)" ] || vs_fail "a violation fixture has no expected lines"
}

@test "a report line is file:line: content, followed by a total" {
  nc_check_fixture "${FIX}/violation/script.sh.fixture"
  echo "${output}"
  grep -qxF "${NC_FILE}:3: echo \"a\" # trailing" <<<"${output}"
  [ "$(tail -n 1 <<<"${output}")" = "comments: 5 lines in 1 files" ]
}

@test "no comments in tracked code outside .base/" {
  run nc_scan repo "${VS_SRC}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}
