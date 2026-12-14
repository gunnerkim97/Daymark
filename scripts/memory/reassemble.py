"""Reference client for Daymark's optional --reuse briefing format.

Call assemble(previous, reply) with the prior complete result and the new
structuredContent. Discard both inputs on error and request a full briefing.
No cache, network or external dependencies. An assembled result can become
the next previous value. Never mix clients or workspaces.
"""
import hashlib
import hmac
import json
import sys
import uuid


def _check(ok):
    if not ok:
        raise ValueError("Request a full briefing.")


def _parts(value):
    _check(isinstance(value, str) and len(value.encode("utf-8")) <= 24000)
    # Foundation may preserve Unicode line separators inside a JSON string.
    # Split only on the protocol's literal LF. Never reserialize a line.
    if not value:
        return "", []
    head, *lines = value.split("\n")
    _check(bool(head) and 1 <= len(lines) <= 60)
    for line in lines:
        _check(isinstance(json.loads(line), dict))
    return head, lines


def assemble(previous, reply):
    """Return a fresh full result, without any prior prose or continuation metadata."""
    _check(isinstance(previous, dict) and isinstance(reply, dict))
    _check(uuid.UUID(previous["receipt"]) == uuid.UUID(reply["previous"]))
    _check(previous.get("project") == reply.get("project"))
    _check(uuid.UUID(reply["receipt"]) != uuid.UUID(reply["previous"]))
    old_header, old = _parts(previous["context"])
    new_header, fresh = _parts(reply["context"])
    order = reply["order"]
    _check(isinstance(order, list) and len(order) == reply["count"] <= 60)
    _check(len(old) == previous["count"])
    _check(all(type(p) is int and 0 <= p <= len(old) for p in order))
    reused = {p for p in order if p}
    _check(len(reused) == reply["reused"] == len(order) - order.count(0))
    _check(len(fresh) == reply["fresh"] == order.count(0))
    _check(reply["dropped"] == [p for p in range(1, len(old) + 1) if p not in reused])
    changes = iter(fresh)
    rows = []
    for new, prior in enumerate(order, 1):
        line = old[prior - 1] if prior else next(changes)
        if reply.get("numbered") is True:
            if prior and prior != new:
                # Replace exactly one top-level string ID. Quotes in literal
                # text are JSON-escaped. Do not reserialize the other fields.
                key = f',"id":"{prior}",'
                _check(line.count(key) == 1)
                line = line.replace(key, f',"id":"{new}",', 1)
            _check(json.loads(line).get("id") == str(new))
        rows.append(line)
    context = "\n".join([new_header or old_header] + rows) if rows else ""
    data = context.encode("utf-8")
    limit = reply.get("bytes", 24000)
    _check(type(limit) is int and 1 <= limit <= 24000 and len(data) <= limit)
    _check(hmac.compare_digest(hashlib.sha256(data).hexdigest(), reply["contextSHA256"]))
    _check((len(data) + 2) // 3 == reply["reassembledTokens"] <= reply["budget"])
    keys = ("receipt", "budget", "sourceTokens", "elapsedMs", "count", "project", "embeddingModel", "textFallback", "numbered", "bytes")
    result = {key: reply[key] for key in keys if key in reply}
    result.update(context=context, estimatedTokens=reply["reassembledTokens"])
    return result


if __name__ == "__main__":
    try:
        obj = json.load(sys.stdin)
        complete = assemble(obj["previous"], obj["reply"])
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError):
        sys.exit("Discard the cached briefing and request a full one.")
    print(json.dumps(complete, ensure_ascii=False, separators=(",", ":")))
