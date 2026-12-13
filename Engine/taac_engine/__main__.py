"""TaacImage inference engine.

Reads one JSON request per line on standard input and answers with JSON events on standard
output, each tagged with the request's id:

    {"id": ..., "event": "progress", "stage": "rendering", "fraction": 0.5}
    {"id": ..., "event": "done", "result": {...}}
    {"id": ..., "event": "error", "message": "..."}

Requests run one at a time and loaded models stay warm between them.
"""

import argparse
import json
import os
import sys
import traceback
from pathlib import Path


class Reporter:
    """Sends the events of one request."""

    def __init__(self, stream, request_id: str):
        self._stream = stream
        self._id = request_id

    def progress(self, stage: str, fraction: float | None = None) -> None:
        self._send(event="progress", stage=stage, fraction=fraction)

    def done(self, result: dict | None) -> None:
        self._send(event="done", result=result or {})

    def error(self, message: str) -> None:
        self._send(event="error", message=message)

    def _send(self, **event) -> None:
        self._stream.write(json.dumps({"id": self._id, **event}) + "\n")
        self._stream.flush()


def main() -> None:
    parser = argparse.ArgumentParser(prog="taac_engine")
    parser.add_argument("--models", required=True, type=Path, help="folder holding the downloaded models")
    arguments = parser.parse_args()

    # Standard output carries the protocol only: whatever the libraries print goes to standard error.
    events = os.fdopen(os.dup(1), "w")
    os.dup2(2, 1)
    sys.stdout = sys.stderr

    import mlx.core as mx

    from . import chat, download, images
    from .pool import GB, ModelPool

    # MLX keeps every buffer it frees for reuse; unbounded, that adds gigabytes on top of the models.
    mx.set_cache_limit(GB)
    pool = ModelPool(arguments.models)
    handlers = {
        "download": download.download,
        "warm": chat.warm,
        "chat": chat.chat,
        "generate": images.generate,
        "follow": images.follow,
        "edit": images.edit,
        "extend": images.extend,
        "upscale": images.upscale,
    }

    for line in sys.stdin:
        if not line.strip():
            continue
        request = json.loads(line)
        reporter = Reporter(events, request["id"])
        try:
            reporter.done(handlers[request["op"]](request, reporter, pool))
        except Exception as error:  # the engine must outlive a failed request
            traceback.print_exc()
            reporter.error(str(error) or type(error).__name__)


if __name__ == "__main__":
    main()
