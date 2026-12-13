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

    A repository can be loaded in more than one `form`: the language model with and without its image
    input, the photorealistic model with and without the network that steers it. The forms hold the
    same weights, so loading one releases the others.
    """

    def __init__(self, folder: Path):
        self.folder = folder
        self._budget = os.sysconf("SC_PHYS_PAGES") * os.sysconf("SC_PAGE_SIZE") - RESERVE
        # (repo, form) -> (model, bytes), least recently used first
        self._loaded: dict[tuple[str, str], tuple[object, int]] = {}

    def path(self, repo: str) -> Path:
        """Where a repository's files live: `<models>/<owner>--<name>`."""
        return self.folder / repo.replace("/", "--")

    def is_loaded(self, repo: str, form: str = "") -> bool:
        return (repo, form) in self._loaded

    def get(self, repo: str, load: Callable[[Path], object], form: str = "", also: tuple[str, ...] = ()):
        """The loaded model for `repo` in `form`, loading it with `load(path)` on first use.

        `also` names the other repositories whose weights the form loads, counted in its footprint.
        """
        key = (repo, form)
        if key in self._loaded:
            self._loaded[key] = self._loaded.pop(key)  # now the most recently used
            return self._loaded[key][0]

        on_disk = sum(file.stat().st_size for name in (repo, *also) for file in self.path(name).rglob("*") if file.is_file())
        size = int(FOOTPRINT * on_disk)
        for other in [loaded for loaded in self._loaded if loaded[0] == repo]:
            self._release(other)
        while self._loaded and size + sum(used for _, used in self._loaded.values()) > self._budget:
            self._release(next(iter(self._loaded)))

        model = load(self.path(repo))
        self._loaded[key] = (model, size)
        return model

    def _release(self, key: tuple[str, str]) -> None:
        del self._loaded[key]
        gc.collect()
        mx.clear_cache()
