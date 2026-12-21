"""Private status stream for Codex Island. No message bodies leave this process."""
import importlib.util
import json
import os
import re
import socket
import time
from datetime import datetime
from pathlib import Path

spec = importlib.util.spec_from_file_location("reader", Path(__file__).with_name("codex-desktop-watcher.py"))
reader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reader)
original = reader.event_from_line


def parse(line):
    try:
        result = original(line)
    except (AttributeError, TypeError):
        return
    if result:
        stamp, p = result
        return stamp, {"type": p["type"], "turn_id": p["turn_id"]}
    if b"function_call" not in line and b"send_user_message_question_reply" not in line:
        return
    try:
        record = json.loads(line)
        p = record["payload"]
        if record["type"] != "response_item":
            return
        if p.get("type") == "message" and p.get("role") == "user":
            for part in p.get("content", []):
                text = part.get("text", "").strip()
                if text.startswith("<send_user_message_question_reply>"):
                    ids = re.findall(r"\bcall_[a-zA-Z0-9_-]+", text)
                    if ids:
                        return record["timestamp"], {"type":"answered", "id":ids[0]}
            return
        if not isinstance(p.get("call_id"), str):
            return
        if p["type"] == "function_call_output":
            return record["timestamp"], {"type": "resume", "id": p["call_id"]}
        if p["type"] == "function_call" and "request_user_input" in p.get("name", ""):
            kind = "async_ask" if p["name"].endswith("_async") else "ask"
            return record["timestamp"], {"type": kind, "id": p["call_id"]}
    except (ValueError, TypeError, AttributeError, KeyError):
        return


class Model:
    def __init__(self):
        self.tasks = {}
        self.serial = 0

    def feed(self, thread, stamp, event):
        kind = event["type"]
        task = self.tasks.get(thread)
        if kind == "task_started":
            if task and task["turn"] == event["turn_id"]:
                return
            self.serial += 1
            self.tasks[thread] = dict(turn=event["turn_id"], start=stamp,
                                      number=self.serial, pending=set(), end=None)
        elif task and task["end"] is None:
            if kind == "async_ask":
                task["pending"].add(("async", event["id"]))
            elif kind == "answered":
                task["pending"].discard(("async", event["id"]))
            elif kind == "ask":
                task["pending"].add(event["id"])
            elif kind == "resume":
                task["pending"].discard(event["id"])
            elif task["turn"] == event.get("turn_id"):
                if kind == "turn_aborted":
                    del self.tasks[thread]
                elif kind == "task_complete":
                    task["pending"].clear()
                    task["end"] = stamp

    def snapshot(self):
        rows = []
        for task in self.tasks.values():
            state = "done" if task["end"] is not None else "waiting" if task["pending"] else "working"
            rows.append(dict(state=state, number=task["number"], start=task["start"], end=task["end"]))
        return sorted(rows, key=lambda row: (["waiting","working","done"].index(row["state"]), -row["number"]))

    def hook(self, name, thread, tool):
        task = self.tasks.get(thread)
        if not task or task["end"] is not None:
            return
        key = ("permission", tool)
        if name == "PermissionRequest":
            task["pending"].add(key)
        elif name in {"PostToolUse", "PostToolUseFailure"}:
            task["pending"].discard(key)
        elif name == "UserPromptSubmit":
            task["pending"].clear()


def seconds(stamp):
    return datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()


def main():
    directory = Path.home() / "Library/Application Support/CodexIsland"
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    if directory.is_symlink() or directory.stat().st_uid != os.getuid():
        raise PermissionError("Unsafe status directory")
    os.umask(0o077)
    endpoint = directory / "events"
    if endpoint.is_socket():
        endpoint.unlink()
    inbox = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
    inbox.bind(str(endpoint))
    inbox.setblocking(False)
    model = Model()
    offsets = {}
    skips = set()
    previous = None
    startup = True
    parent = os.getppid()
    refresh = 0
    while os.getppid() == parent:
        if time.monotonic() >= refresh:
            files = [p for p in reader.SESSIONS.rglob("rollout-*.jsonl")
                     if "保密" not in str(p) and not p.is_symlink() and reader.THREAD_ID.search(p.name)]
            refresh = time.monotonic() + 20
        today = reader.SESSIONS / datetime.now().strftime("%Y/%m/%d")
        daily = (p for p in today.glob("rollout-*.jsonl") if "保密" not in p.name and not p.is_symlink() and reader.THREAD_ID.search(p.name))
        files = list(dict.fromkeys([*files, *daily]))
        backlog = False
        for path in files:
            thread = reader.THREAD_ID.search(path.name).group(1)
            try:
                stat = path.stat()
                if startup:
                    offsets[path] = stat.st_size
                    if time.time() - stat.st_mtime < reader.STALE_FILE_SECONDS:
                        last = reader.latest_event(path, stat.st_size)
                        if last and last[1]["type"] == "task_started":
                            model.feed(thread, seconds(last[0]), last[1])
                    continue
                pos = offsets.get(path, 0)
                if pos == stat.st_size:
                    continue
                if pos > stat.st_size:
                    pos = 0
                    skips.discard(path)
                off, events, skip = reader.new_events(path, pos, path in skips)
                offsets[path] = off
                (skips.add if skip else skips.discard)(path)
                backlog |= off < stat.st_size and off > pos
                for stamp, event in events:
                    model.feed(thread, seconds(stamp), event)
            except FileNotFoundError:
                continue
        if startup:
            reader.event_from_line = parse
        for _ in range(100):
            try:
                name, thread, tool = json.loads(inbox.recv(4096))
                if isinstance(thread, str) and isinstance(tool, (str, type(None))):
                    model.hook(name, thread, tool)
            except BlockingIOError:
                break
            except (ValueError, TypeError):
                continue
        model.tasks = {k: t for k, t in model.tasks.items()
                       if t["end"] is None or time.time() - t["end"] < 600}
        rows = model.snapshot()
        if rows != previous and not backlog:
            print(json.dumps(rows), flush=True)
            previous = rows
        startup = False
        time.sleep(0.15 if backlog else 1)


if __name__ == "__main__":
    main()
