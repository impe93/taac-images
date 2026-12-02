"""Loaded models, kept warm within a memory budget."""

import gc
import os
from pathlib import Path
from typing import Callable

import mlx.core as mx

GB = 1024**3
# Left free for the system and the other apps.
RESERVE = 8 * GB
# What a loaded model occupies, relative to its files: the weights plus the buffers it computes in.
FOOTPRINT = 1.3


class ModelPool:
    """Loads each model once and keeps it in memory for the next request.

    A model's footprint is estimated from its size on disk. When loading one would push the total past
    the machine's memory minus `RESERVE`, the least recently used models are released first.
    """

    def __init__(self, folder: Path):
        self.folder = folder
        self._budget = os.sysconf("SC_PHYS_PAGES") * os.sysconf("SC_PAGE_SIZE") - RESERVE
        self._loaded: dict[str, tuple[object, int]] = {}  # repo -> (model, bytes), least recently used first

    def path(self, repo: str) -> Path:
        """Where a repository's files live: `<models>/<owner>--<name>`."""
        return self.folder / repo.replace("/", "--")

    def is_loaded(self, repo: str) -> bool:
        return repo in self._loaded

    def get(self, repo: str, load: Callable[[Path], object]):
        """The loaded model for `repo`, loading it with `load(path)` on first use."""
        if repo in self._loaded:
            self._loaded[repo] = self._loaded.pop(repo)  # now the most recently used
            return self._loaded[repo][0]

        path = self.path(repo)
        size = int(FOOTPRINT * sum(file.stat().st_size for file in path.rglob("*") if file.is_file()))
        while self._loaded and size + sum(used for _, used in self._loaded.values()) > self._budget:
            del self._loaded[next(iter(self._loaded))]
            gc.collect()
            mx.clear_cache()

        model = load(path)
        self._loaded[repo] = (model, size)
        return model
