"""Model downloads from Hugging Face into the models folder."""

import threading

from huggingface_hub import HfApi, snapshot_download

# Marks a model folder whose download finished; the app reads it to know what is installed.
COMPLETION_MARKER = ".taac-complete"


def download(request: dict, report, pool) -> dict:
    """Downloads a repository, reporting the fraction of bytes on disk. Resumes a partial download.

    With `files`, only those files of the repository are downloaded.
    """
    repo = request["repo"]
    path = pool.path(repo)
    files = request.get("files")
    siblings = HfApi().model_info(repo, files_metadata=True).siblings
    total = sum(file.size or 0 for file in siblings if not files or file.rfilename in files)

    finished = threading.Event()

    def watch() -> None:
        while not finished.wait(0.5):
            on_disk = sum(file.stat().st_size for file in path.rglob("*") if file.is_file())
            report.progress("downloading", min(on_disk / total, 1.0) if total else None)

    watcher = threading.Thread(target=watch, daemon=True)
    watcher.start()
    try:
        snapshot_download(repo, local_dir=path, allow_patterns=files)
    finally:
        finished.set()
        watcher.join()

    (path / COMPLETION_MARKER).touch()
    return {}
