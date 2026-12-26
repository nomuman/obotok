#!/usr/bin/env python3
"""Breadth-first safety check for a small, data-only JSON transition system."""

import json
import sys
from collections import deque
from pathlib import Path


def unique_keys(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValueError(f"duplicate JSON key: {key!r}")
        obj[key] = value
    return obj


def fields(obj, path, required, optional=()):
    if not isinstance(obj, dict):
        raise ValueError(f"{path}: expected an object")
    missing = sorted(set(required) - obj.keys())
    unknown = sorted(obj.keys() - set(required) - set(optional))
    if missing or unknown:
        raise ValueError(f"{path}: missing {missing}, unknown {unknown}")


def identifier(value, path):
    if not isinstance(value, str) or not value or value.strip() != value:
        raise ValueError(f"{path}: expected a nonblank, trimmed string")


def validate(model):
    fields(model, "model", ("initial", "actions", "invariants"), ("goals", "max_states"))
    limit = model.setdefault("max_states", 10000)
    if type(limit) is not int or not 1 <= limit <= 100000:
        raise ValueError("max_states: expected an integer from 1 to 100000")
    initial = model["initial"]
    if not isinstance(initial, dict) or not initial:
        raise ValueError("initial: expected a nonempty object")
    for key, value in initial.items():
        identifier(key, "initial key")
        if type(value) not in (bool, int, str):
            raise ValueError(f"initial.{key}: expected a boolean, integer or string")

    model.setdefault("goals", [])
    ids = set()
    action_names = set()
    for group, label, patterns in (
        ("actions", "name", ("when", "set")),
        ("invariants", "id", ("forbid",)),
        ("goals", "id", ("match",)),
    ):
        rows = model[group]
        if not isinstance(rows, list) or (not rows and group != "goals"):
            raise ValueError(f"{group}: expected an array, only goals may be empty")
        used = action_names if group == "actions" else ids
        for i, row in enumerate(rows):
            path = f"{group}[{i}]"
            fields(row, path, (label, *patterns))
            name = row[label]
            identifier(name, f"{path}.{label}")
            if name in used:
                raise ValueError(f"{path}: duplicate {label} {name!r}")
            used.add(name)
            for pattern in patterns:
                values = row[pattern]
                if not isinstance(values, dict) or (not values and pattern != "when"):
                    raise ValueError(f"{path}.{pattern}: expected an object, only when may be empty")
                for key, value in values.items():
                    if key not in initial or type(value) is not type(initial[key]):
                        raise ValueError(f"{path}.{pattern}.{key}: unknown variable or type mismatch")


def check(model):
    initial = model["initial"]
    limit = model["max_states"]
    parents = {}
    todo = deque()
    missing = {g["id"] for g in model["goals"]}
    transitions = 0

    def admit(state, parent):
        key = tuple(state[k] for k in initial)
        if key in parents:
            return
        if len(parents) >= limit:
            return dict(status="inconclusive", reason="max_states")
        parents[key] = parent
        if parent is not None:
            for goal in model["goals"]:
                if goal["match"].items() <= state.items():
                    missing.discard(goal["id"])
        for rule in model["invariants"]:
            if rule["forbid"].items() <= state.items():
                trace = []
                while parents[key] is not None:
                    key, action = parents[key]
                    trace.append(action)
                return dict(status="violation", invariant=rule["id"], trace=trace[::-1], state=state)
        todo.append((key, state))

    result = admit(initial, None)
    while todo and result is None:
        key, state = todo.popleft()
        for action in model["actions"]:
            if action["when"].items() <= state.items():
                transitions += 1
                successor = state.copy()
                successor.update(action["set"])
                result = admit(successor, (key, action["name"]))
                if result:
                    break

    complete = result is None
    if complete:
        if not model["goals"]:
            result = dict(status="inconclusive", reason="no_goals")
        elif missing:
            result = dict(status="inconclusive", reason="missing_goals")
        else:
            result = dict(status="bounded_ok")
    result.update(
        states=len(parents), transitions=transitions, complete=complete,
        missing_goals=sorted(missing),
        scope=dict(max_states=limit, variables=list(initial),
                   actions=[a["name"] for a in model["actions"]],
                   invariants=[i["id"] for i in model["invariants"]],
                   goals=[g["id"] for g in model["goals"]]),
    )
    return result


def main():
    try:
        if len(sys.argv) != 2:
            raise ValueError("usage: python3 model.py MODEL.json|-")
        path = sys.argv[1]
        raw = sys.stdin.buffer.read() if path == "-" else Path(path).read_bytes()
        model = json.loads(raw.decode("utf-8"), object_pairs_hook=unique_keys)
        validate(model)
        report = check(model)
    except (ValueError, OSError, RecursionError) as exc:
        report = dict(status="invalid", error=str(exc))
    print(json.dumps(report))
    return {"bounded_ok": 0, "violation": 1}.get(report["status"], 2)


if __name__ == "__main__":
    sys.exit(main())
