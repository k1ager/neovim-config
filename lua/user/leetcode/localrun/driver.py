"""Runs a LeetCode Python 3 solution against testcases given as data, and reports each case.

    python3 -P -B driver.py REQUEST [RESULTS]

REQUEST is the JSON that request.lua builds. In mode "run" one JSON object per line is written to RESULTS as the
run goes: "start", then a "case" per case, then "end"; or one "refused" when nothing can be run. In mode "debug"
(one case, under a debugger) nothing is captured or limited, and the case's result is printed.

Everything in the request but the solution's code is data: a name is checked against a pattern and looked up among
what the solution's own code defines, a type is read by the one grammar below, a value is parsed as JSON. The solution
runs with the user's own rights: the limits keep a runaway solution from taking the machine, and are no sandbox.
"""

import contextlib
import io
import json
import os
import re
import signal
import sys
import threading
import time
import traceback
import types

VERSION = 1
# The module the solution's code is: what that code defines has this as its `__module__`.
SOLUTION = "solution"
IDENTIFIER = re.compile(r"[A-Za-z][A-Za-z0-9_]{0,63}\Z")
SCALARS = frozenset(("integer", "long", "double", "boolean", "string", "character"))
NODES = frozenset(("ListNode", "TreeNode"))
MAX_DEPTH = 3
MAX_PARAMS = 20
MAX_METHODS = 100
# A returned list or tree with more nodes than this has a cycle, or is no answer to show.
MAX_NODES = 10**6
# LeetCode's own limit is not known. A recursion that passes through C code, as one of an `@cache` function does, also
# takes a kilobyte or two of the process's stack per call: request.lua gives it a stack that holds as many.
RECURSION_LIMIT = 10**5
# The stack of a thread, whose default would be as large as the process's.
THREAD_STACK_BYTES = 8 * 1024 * 1024
TOLERANCE = 1e-5
# Of a deep recursion's frames, how many are kept at each end.
KEPT_FRAMES = 3
# An exception's message can hold a whole input.
MESSAGE_BYTES = 8 * 1024


class Refused(Exception):
    """Nothing can be run, and why; `line` is the solution's line it is at, when there is one."""

    def __init__(self, reason, line=None):
        super().__init__(reason)
        self.reason = reason
        self.line = line


class BadInput(Exception):
    """A case's text is not what the problem takes."""


class WrongOutput(Exception):
    """The solution returned what the problem's type cannot show."""


class TimeLimit(BaseException):
    """Raised by the alarm. No Exception: an `except Exception` of the solution's does not catch it."""


# ------------------------------------------------------------------------------------------------ types


def parse_type(text, depth=0):
    """LeetCode's type `text` as a tuple: ("integer",), ("list", ("TreeNode",))."""
    if not isinstance(text, str) or len(text) > 64:
        raise Refused("a type that is no short text")
    for prefix, suffix in (("", "[]"), ("list<", ">")):
        if text.startswith(prefix) and text.endswith(suffix) and len(text) > len(prefix) + len(suffix):
            if depth >= MAX_DEPTH:
                raise Refused(f"the type {text}, which nests deeper than local runs support")
            return (
                "list",
                parse_type(text[len(prefix) : len(text) - len(suffix)], depth + 1),
            )
    if text in SCALARS or text in NODES:
        return (text,)
    raise Refused(f"the type {text}, which local runs do not support")


def type_text(kind):
    return type_text(kind[1]) + "[]" if kind[0] == "list" else kind[0]


class Double(float):
    """A value of LeetCode's type double: the only one that may equal a number of another type, or a near one."""


def identifier(name, what):
    if not isinstance(name, str) or not IDENTIFIER.match(name):
        raise Refused(f"{what} has a name that is no plain identifier")
    return name


def read_params(items, what, least=0):
    if not isinstance(items, list) or not least <= len(items) <= MAX_PARAMS:
        raise Refused(f"{what} takes a number of parameters that local runs do not support")
    params = []
    for item in items:
        if not isinstance(item, dict):
            raise Refused(f"{what} has a parameter that is not described")
        name = identifier(item.get("name"), f"a parameter of {what}")
        try:
            params.append((name, parse_type(item.get("type"))))
        except Refused as refused:
            raise Refused(f"parameter `{name}` has {refused.reason}") from None
    return params


def read_return(text, what):
    if text == "void":
        return None
    try:
        return parse_type(text)
    except Refused as refused:
        raise Refused(f"{what} returns {refused.reason}") from None


class Function:
    def __init__(self, problem):
        self.name = identifier(problem.get("name"), "the function")
        self.params = read_params(problem.get("params"), "the function", least=1)
        self.returns = read_return(problem.get("return"), "the function")
        output = problem.get("output")
        self.output_param, self.output_cut = None, False
        if output is not None:
            index = output.get("param") if isinstance(output, dict) else None
            if type(index) is not int or not 0 <= index < len(self.params):
                raise Refused("the function's output is a parameter that it does not have")
            self.output_param, self.output_cut = index, output.get("size") == "ret"
        elif self.returns is None:
            raise Refused("the function returns nothing and names no output")


class Class:
    def __init__(self, problem):
        self.name = identifier(problem.get("class"), "the class")
        self.constructor = read_params(problem.get("constructor"), "the constructor")
        methods = problem.get("methods")
        if not isinstance(methods, list) or not 1 <= len(methods) <= MAX_METHODS:
            raise Refused("the class has a number of methods that local runs do not support")
        self.methods = {}
        for method in methods:
            if not isinstance(method, dict):
                raise Refused("the class has a method that is not described")
            name = identifier(method.get("name"), "a method")
            what = f"the method `{name}`"
            self.methods[name] = (
                read_params(method.get("params"), what),
                read_return(method.get("return"), what),
            )


# ----------------------------------------------------------------------------------------------- values


def reject_constant(name):
    raise ValueError(f"{name} is no JSON value")


def parse_line(line, what):
    try:
        return json.loads(line, parse_constant=reject_constant)
    except (ValueError, RecursionError):
        raise BadInput(f"{what} is not a JSON value") from None


def to_value(kind, value, namespace, what):
    """The argument a solution gets for the JSON `value` of LeetCode's type `kind`."""
    name = kind[0]
    if name in ("integer", "long"):
        if type(value) is not int:
            raise BadInput(f"{what} is not an integer")
        return value
    if name == "double":
        if type(value) not in (int, float):
            raise BadInput(f"{what} is not a number")
        return float(value)
    if name == "boolean":
        if type(value) is not bool:
            raise BadInput(f"{what} is not true or false")
        return value
    if name == "string":
        if type(value) is not str:
            raise BadInput(f"{what} is not a string")
        return value
    if name == "character":
        if type(value) is not str or len(value) != 1:
            raise BadInput(f"{what} is not one character")
        return value
    if type(value) is not list:
        raise BadInput(f"{what} is not a list")
    if name == "list":
        return [to_value(kind[1], item, namespace, what) for item in value]
    if name == "ListNode":
        if any(type(item) is not int for item in value):
            raise BadInput(f"{what} is not a list of integers (a linked list)")
        head = None
        for item in reversed(value):
            head = namespace["ListNode"](item, head)
        return head
    if any(item is not None and type(item) is not int for item in value):
        raise BadInput(f"{what} is not a list of integers and nulls (a tree, level by level)")
    nodes = [None if item is None else namespace["TreeNode"](item) for item in value]
    children = iter(nodes[1:])
    for node in nodes:
        if node is not None:
            node.left, node.right = next(children, None), next(children, None)
    return nodes[0] if nodes else None


def plain(kind, value):
    """What the solution returned as JSON data: a linked list as a list, a tree level by level."""
    if kind is None:
        return None
    name = kind[0]
    if value is None:
        return [] if name in NODES else None
    if name == "list":
        return [plain(kind[1], item) for item in value]
    if name == "ListNode":
        items = []
        while value is not None:
            items.append(value.val)
            value = value.next
            if len(items) > MAX_NODES:
                raise WrongOutput(f"the linked list returned has a cycle, or over {MAX_NODES} nodes")
        return items
    if name == "TreeNode":
        items, queue, at = [], [value], 0
        while at < len(queue):
            node = queue[at]
            at += 1
            if node is None:
                items.append(None)
                continue
            items.append(node.val)
            queue += [node.left, node.right]
            if len(queue) > MAX_NODES:
                raise WrongOutput(f"the tree returned has a cycle, or over {MAX_NODES} nodes")
        while items and items[-1] is None:
            items.pop()
        return items
    if name == "double" and isinstance(value, (int, float)) and not isinstance(value, bool):
        return Double(value)
    return value


def text_of(kind, value):
    """`value` (from `plain`) as LeetCode writes an output."""
    if value is None:
        return "null"
    name = kind[0]
    if name == "double":
        return f"{value:.5f}"
    if name == "list":
        return "[" + ",".join(text_of(kind[1], item) for item in value) + "]"
    try:
        return json.dumps(value, separators=(",", ":"), ensure_ascii=False)
    except ValueError as error:
        # (an integer of more digits than Python writes)
        raise WrongOutput(f"what the solution returned cannot be written: {error}") from None


def shown(kind, returned):
    """The data and the text of what the solution returned for LeetCode's type `kind`."""
    try:
        data = plain(kind, returned)
        return data, text_of(kind, data)
    except (TypeError, ValueError, AttributeError):
        wanted = "nothing" if kind is None else type_text(kind)
        raise WrongOutput(
            f"the solution returned a {type(returned).__name__}, where the problem's type is {wanted}"
        ) from None


def same(ours, theirs, tolerant):
    if isinstance(ours, Double) and type(theirs) in (int, float):
        return ours == theirs or (tolerant and abs(ours - theirs) <= TOLERANCE)
    if isinstance(ours, list) and isinstance(theirs, list):
        return len(ours) == len(theirs) and all(same(a, b, tolerant) for a, b in zip(ours, theirs))
    return type(ours) is type(theirs) and ours == theirs


def compare(data, expected, any_order):
    """How the output `data` stands to LeetCode's `expected` text: a word, or None without one."""
    if expected is None:
        return None
    try:
        theirs = json.loads(expected, parse_constant=reject_constant)
    except (ValueError, RecursionError):
        return "unknown"
    if same(data, theirs, False):
        return "same"
    if same(data, theirs, True):
        return "same_within"
    if any_order and isinstance(data, list) and isinstance(theirs, list):

        def order(items):
            return sorted(json.dumps(item, sort_keys=True) for item in items)

        if order(data) == order(theirs):
            return "same_any_order"
    return "differs"


# ------------------------------------------------------------------------------------------------- cases


def prepare_function(spec, namespace, lines):
    """Reads a function's case; what it returns runs the case and gives the output's data and its text."""
    if len(lines) != len(spec.params):
        raise BadInput(f"the case has {len(lines)} lines, and the function takes {len(spec.params)}")
    arguments = []
    for number, ((name, kind), line) in enumerate(zip(spec.params, lines), 1):
        what = f"line {number} ({name})"
        arguments.append(to_value(kind, parse_line(line, what), namespace, what))

    def call():
        returned = getattr(namespace["Solution"](), spec.name)(*arguments)
        if spec.output_param is None:
            return shown(spec.returns, returned)
        kind = spec.params[spec.output_param][1]
        value = arguments[spec.output_param]
        if spec.output_cut:
            if type(returned) is not int:
                raise WrongOutput(
                    f"the solution returned a {type(returned).__name__}, where the problem's type is integer"
                )
            value = value[:returned]
        return shown(kind, value)

    return call


def prepare_class(spec, namespace, lines):
    """As prepare_function, for a class's case: the calls and their arguments."""
    if len(lines) != 2:
        raise BadInput(f"the case has {len(lines)} lines, and a class takes 2: the calls, and their arguments")
    names, groups = (
        parse_line(lines[0], "line 1 (the calls)"),
        parse_line(lines[1], "line 2 (the arguments)"),
    )
    if type(names) is not list or type(groups) is not list or len(names) != len(groups) or not names:
        raise BadInput("the two lines are not lists of the same length")
    if names[0] != spec.name:
        raise BadInput(f"the first call is not {spec.name}, the class")
    calls = []
    for number, (name, group) in enumerate(zip(names, groups), 1):
        if number > 1 and (type(name) is not str or name not in spec.methods):
            raise BadInput(f"call {number} is no method of the class")
        params, returns = (spec.constructor, None) if number == 1 else spec.methods[name]
        if type(group) is not list or len(group) != len(params):
            raise BadInput(f"call {number} has not the {len(params)} arguments its method takes")
        what = f"an argument of call {number}"
        calls.append(
            (
                name,
                returns,
                [to_value(kind, value, namespace, what) for (_, kind), value in zip(params, group)],
            )
        )

    def call():
        instance = namespace[spec.name](*calls[0][2])
        data, texts = [None], ["null"]
        for name, returns, arguments in calls[1:]:
            item, text = shown(returns, getattr(instance, name)(*arguments))
            data.append(item)
            texts.append("null" if returns is None else text)
        return data, "[" + ",".join(texts) + "]"

    return call


def cut(text, limit):
    """The first `limit` bytes of `text`."""
    return text.encode("utf-8", "replace")[:limit].decode("utf-8", "ignore")


class Capture(io.TextIOBase):
    """Keeps the first `limit` bytes of what is printed between two calls of `take`."""

    def __init__(self, limit):
        super().__init__()
        self.limit, self.size, self.parts, self.cut = limit, 0, [], False

    def writable(self):
        return True

    def write(self, text):
        if self.cut:
            return len(text)
        data = text.encode("utf-8", "replace")
        room = self.limit - self.size
        self.cut = len(data) > room
        self.parts.append(data[:room])
        self.size += min(len(data), room)
        return len(text)

    def take(self):
        """The text kept, and whether more was printed; starts afresh."""
        kept, was_cut = b"".join(self.parts), self.cut
        self.size, self.parts, self.cut = 0, [], False
        return kept.decode("utf-8", "ignore"), was_cut


@contextlib.contextmanager
def printing_to(capture):
    """What is printed goes to `capture`, when there is one."""
    if capture is None:
        yield
        return
    with contextlib.redirect_stdout(capture), contextlib.redirect_stderr(capture):
        yield


def said_by(error):
    return "".join(traceback.format_exception_only(type(error), error)).strip()


def frames_in(trace, solution, source, first_line):
    """The frames of `trace` that are in the solution: [line, function, source line], the outermost first."""
    frames = []
    for frame, line in traceback.walk_tb(trace):
        if frame.f_code.co_filename == solution:
            # (from the request's code: no file is read)
            at = line - first_line
            frames.append(
                [
                    line,
                    frame.f_code.co_name,
                    source[at].strip() if 0 <= at < len(source) else "",
                ]
            )
    skipped = len(frames) - 2 * KEPT_FRAMES
    if skipped > 0:
        return frames[:KEPT_FRAMES] + frames[-KEPT_FRAMES:], skipped
    return frames, 0


def on_alarm(_signal, _frame):
    raise TimeLimit()


def run_case(case, prepare, request, limits, capture):
    """One case's record. With a `capture` its prints are kept there and its time is limited."""
    source = request["code"].split("\n")
    record = {"index": case.get("index"), "status": "ok"}

    def failed(status, error, kind, message):
        frames, skipped = frames_in(error.__traceback__, request["solution"], source, request["first_line"])
        record["status"] = status
        record["error"] = {
            "type": kind,
            "message": cut(message, MESSAGE_BYTES),
            "frames": frames,
            "skipped": skipped,
        }

    def timed(call):
        started = time.perf_counter()
        if capture:
            signal.setitimer(signal.ITIMER_REAL, limits["case_seconds"])
        try:
            returned = call()
        finally:
            signal.setitimer(signal.ITIMER_REAL, 0)
            seconds = time.perf_counter() - started
            record["ms"] = round(seconds * 1000, 2)
        # (a bare `except` of the solution's can have taken the alarm)
        if capture and seconds > limits["case_seconds"]:
            raise TimeLimit()
        return returned

    try:
        lines = case.get("lines")
        if not isinstance(lines, list) or not all(isinstance(line, str) for line in lines):
            raise BadInput("the case is no list of lines")
        data, text = timed(prepare(lines))
        # (a class's output is in the order of the calls)
        any_order = request.get("any_order") is True and request["problem"]["kind"] == "function"
        record["compare"] = compare(data, case.get("expected"), any_order)
        record["output"] = cut(text, limits["output_bytes"])
        record["output_bytes"] = len(text.encode("utf-8", "replace"))
    except BadInput as bad:
        failed("bad_input", bad, "", str(bad))
    except TimeLimit as limit:
        failed("time_limit", limit, "", "no answer within {:g} seconds".format(limits["case_seconds"]))
    except SystemExit as exited:
        failed("error", exited, "SystemExit", "the solution called exit()")
    except MemoryError as memory:
        failed("error", memory, "MemoryError", "the solution needs more memory than a local run gives it")
    except WrongOutput as wrong:
        failed("error", wrong, "", str(wrong))
    except Exception as error:  # noqa: BLE001 (whatever the solution raises is the case's result)
        failed("error", error, type(error).__name__, said_by(error))
    if capture:
        record["printed"], record["printed_cut"] = capture.take()
    return record


# ------------------------------------------------------------------------------------------------ the run


def load(request):
    """The names of the solution: LeetCode's own (the prelude), then what the solution's code defines."""
    solution, first_line, code = (request.get(name) for name in ("solution", "first_line", "code"))
    if not isinstance(solution, str) or type(first_line) is not int or first_line < 1 or not isinstance(code, str):
        raise Refused("the request names no solution")
    module = types.ModuleType(SOLUTION)
    # (dataclasses and typing look a class's module up there)
    sys.modules[SOLUTION] = module
    namespace = vars(module)
    with open(request["prelude"], encoding="utf-8") as prelude:
        exec(compile(prelude.read(), request["prelude"], "exec"), namespace)  # noqa: S102
    try:
        # (lines before the code are empty, so that a line here is the line in the solution's file)
        exec(compile("\n" * (first_line - 1) + code + "\n", solution, "exec"), namespace)  # noqa: S102
    except SyntaxError as error:
        raise Refused(f"the solution has a syntax error: {error.msg}", error.lineno) from None
    except (Exception, SystemExit) as error:  # noqa: BLE001 (whatever the solution raises as it loads is reported)
        frames, _ = frames_in(error.__traceback__, solution, code.split("\n"), first_line)
        said = cut(said_by(error), MESSAGE_BYTES)
        raise Refused(f"the solution raised as it was loaded: {said}", frames[-1][0] if frames else None) from None
    return namespace


def defines(namespace, name, methods):
    """Whether the solution's own code defines the class `name` and every one of `methods`, in it or in a base class.
    The names are LeetCode's to choose, and so are the arguments: a class or method of a library's could do anything
    with them."""

    defined = namespace.get(name)

    def is_own(thing):
        return getattr(thing, "__module__", None) == SOLUTION

    def is_own_method(method):
        found = next((vars(base)[method] for base in defined.__mro__ if method in vars(base)), None)
        function = getattr(found, "__func__", found)  # of a static or a class method
        return is_own(function) and callable(function)

    return isinstance(defined, type) and is_own(defined) and all(is_own_method(method) for method in methods)


def read_problem(request, namespace):
    """What reads a case (see prepare_function), for the problem the request describes."""
    problem = request.get("problem")
    kind = problem.get("kind") if isinstance(problem, dict) else None
    if kind == "function":
        spec = Function(problem)
        if not defines(namespace, "Solution", [spec.name]):
            raise Refused(f"the solution defines no class Solution with a method {spec.name}")
        return lambda lines: prepare_function(spec, namespace, lines)
    if kind == "class":
        spec = Class(problem)
        if not defines(namespace, spec.name, spec.methods):
            raise Refused(f"the solution defines no class {spec.name} with the problem's methods")
        return lambda lines: prepare_class(spec, namespace, lines)
    raise Refused("the request describes neither a function nor a class")


def summary(record, case):
    """One line that says how a debugged case went."""
    words = "LeetCode case {}: ".format(record["index"])
    if record["status"] != "ok":
        error = record["error"]
        line = f" (line {error['frames'][-1][0]})" if error["frames"] else ""
        return words + error["message"] + line
    said = {
        "same": "same",
        "same_within": "same within 1e-5",
        "same_any_order": "same in another order",
        "differs": "differs",
    }
    words += "output {}".format(record["output"])
    if case.get("expected") is None:
        return words + "; no expected output is known"
    source = case.get("expected_source")
    words += "; expected {}{}".format(case["expected"], f" ({source})" if isinstance(source, str) else "")
    return words + ": " + said.get(record.get("compare"), "cannot be compared")


def read_limits(limits):
    names = ("case_seconds", "run_seconds", "printed_bytes", "output_bytes", "memory_bytes")
    if not isinstance(limits, dict) or not all(type(limits.get(name)) in (int, float) for name in names):
        raise Refused("the request has no limits")
    if not all(limits[name] > 0 for name in names):
        raise Refused("the request has a limit that is not positive")
    return limits


def kill_group():
    """Kills this process and what the solution started, when they are a process group of their own, as Neovim makes
    them."""
    if os.getpgrp() == os.getpid():
        os.killpg(0, signal.SIGKILL)


def end_when_alone(parent, seconds):
    """Ends the run once the process `parent` is gone, or after `seconds`."""
    deadline = time.monotonic() + seconds
    while os.getppid() == parent and time.monotonic() < deadline:
        time.sleep(0.5)
    kill_group()
    os._exit(1)


def limit_process(limits):
    """Limits the memory and the time of this process, and makes a case's timer end the case."""
    import resource

    resource.setrlimit(resource.RLIMIT_AS, (int(limits["memory_bytes"]),) * 2)
    signal.signal(signal.SIGALRM, on_alarm)
    # Neovim ends a run at run_seconds: the rest is for when it has died. The thread does not get to run while C code
    # keeps the interpreter's lock, which takes processor time.
    seconds = int(limits["run_seconds"]) + 5
    resource.setrlimit(resource.RLIMIT_CPU, (seconds, seconds + 5))
    threading.stack_size(THREAD_STACK_BYTES)
    threading.Thread(target=end_when_alone, args=(os.getppid(), seconds), daemon=True).start()


def run(request, results):
    """Runs the request's cases; `results` is the open file the records go to, or None under a debugger."""

    def report(event, **fields):
        if results:
            results.write(json.dumps(dict(fields, event=event), ensure_ascii=False) + "\n")
            results.flush()

    def say(line):
        if not results:
            print(line.encode("utf-8", "replace").decode("utf-8"))

    try:
        if request.get("version") != VERSION or request.get("mode") != ("run" if results else "debug"):
            raise Refused("the request is not one this driver reads")
        cases = request.get("cases")
        if not isinstance(cases, list) or not cases or not all(isinstance(case, dict) for case in cases):
            raise Refused("the request has no cases")
        limits = read_limits(request.get("limits"))
        sys.setrecursionlimit(RECURSION_LIMIT)
        if results:
            limit_process(limits)
        # Before the prelude, whose `from sys import *` binds the `stdout` of that moment. What the solution prints as
        # it is loaded counts to the first case.
        capture = Capture(limits["printed_bytes"]) if results else None
        with printing_to(capture):
            prepare = read_problem(request, load(request))
    except Refused as refused:
        report("refused", reason=refused.reason, line=refused.line)
        say(f"LeetCode: not run: {refused.reason}")
        return

    report("start", python=".".join(str(part) for part in sys.version_info[:3]))
    for case in cases:
        with printing_to(capture):
            record = run_case(case, prepare, request, limits, capture)
        report("case", **record)
        say(summary(record, case))
    report("end")


def main(arguments):
    with open(arguments[1], encoding="utf-8") as file:
        request = json.load(file)
    if not isinstance(request, dict):
        raise SystemExit("the request is no JSON object")
    if request.get("mode") == "debug":
        return run(request, None)
    # (a solution's text can hold half of a surrogate pair, which is no UTF-8)
    with open(arguments[2], "w", encoding="utf-8", errors="replace") as results:
        run(request, results)
    # (a process the solution left running keeps the pipes to Neovim open, and the run with them)
    kill_group()


main(sys.argv)
