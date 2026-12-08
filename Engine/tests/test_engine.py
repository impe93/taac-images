"""Unit tests of the engine's own logic. No model is loaded.

Run with the embedded runtime, from the repository root:

    PYTHONPATH=Engine Engine/dist/runtime/bin/python3 -B -m unittest discover -s Engine/tests
"""

import io
import json
import tempfile
import threading
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

import mlx.core as mx
import numpy as np
from mlx_lm.tool_parsers import gemma4
from PIL import Image

from taac_engine import pool as pool_module
from taac_engine import download as download_module
from taac_engine.__main__ import Reporter
from taac_engine.chat import marked_strings, no_media_marks, no_reasoning, split_tool_call
from taac_engine import images
from taac_engine.images import _keep_untouched
from taac_engine.pool import ModelPool
from taac_engine.vision import with_image_parts


class FakeTokenizer:
    tool_call_start = "<|tool_call>"
    tool_call_end = "<tool_call|>"

    @staticmethod
    def tool_parser(body, tools):
        return json.loads(body)


class NoReasoningTests(unittest.TestCase):
    def test_the_token_that_opens_a_reasoning_block_cannot_be_sampled(self):
        class Tokenizer:
            think_start = "<|channel>thought"
            encode = staticmethod(lambda text, add_special_tokens: [2, 3])

        logits = mx.zeros((1, 5))
        for process in no_reasoning(Tokenizer):
            logits = process(mx.array([0]), logits)
        self.assertEqual(logits.tolist(), [[0, 0, float("-inf"), 0, 0]])

    def test_a_model_without_reasoning_is_left_alone(self):
        class Tokenizer:
            think_start = None

        self.assertEqual(no_reasoning(Tokenizer), [])


class NoMediaMarksTests(unittest.TestCase):
    def test_the_marks_of_photos_and_audio_cannot_be_sampled(self):
        class Tokenizer:
            encode = staticmethod(lambda text, add_special_tokens: {"<image|>": [1], "<audio|>": [4]}[text])

        logits = mx.zeros((1, 5))
        for process in no_media_marks(Tokenizer):
            logits = process(mx.array([0]), logits)
        self.assertEqual(logits.tolist(), [[0, float("-inf"), 0, 0, float("-inf")]])

    def test_a_model_that_spells_them_out_is_left_alone(self):
        class Tokenizer:
            encode = staticmethod(lambda text, add_special_tokens: [7, 8, 9])

        self.assertEqual(no_media_marks(Tokenizer), [])


class MarkedStringsTests(unittest.TestCase):
    tools = [{"type": "function", "function": {"name": "draw", "parameters": {"properties": {
        "prompt": {"type": "string"}, "image": {"type": "integer"},
    }}}}]

    class Tokenizer:
        """One token per character; the string mark is token 1."""

        @staticmethod
        def encode(text, add_special_tokens):
            return [1] if text == '<|"|>' else [ord(character) for character in text]

        @staticmethod
        def decode(tokens):
            return "".join(chr(token) for token in tokens)

    def choices(self, written: str) -> list:
        (process,) = marked_strings(self.Tokenizer, self.tools)
        logits = process(mx.array(self.Tokenizer.encode(written, False)), mx.zeros((1, 4)))
        return [index for index, logit in enumerate(logits.tolist()[0]) if logit > float("-inf")]

    def test_a_string_argument_can_only_open_with_the_mark(self):
        self.assertEqual(self.choices("call:draw{image:0,prompt:"), [1])
        self.assertEqual(self.choices("call:draw{prompt:"), [1])

    def test_everything_else_is_left_to_the_model(self):
        self.assertEqual(self.choices("call:draw{image:"), [0, 1, 2, 3])
        self.assertEqual(self.choices("Write a prompt:"), [0, 1, 2, 3])

    def test_without_tools_there_is_nothing_to_guard(self):
        self.assertEqual(marked_strings(self.Tokenizer, None), [])


class SplitToolCallTests(unittest.TestCase):
    tools = [
        {"type": "function", "function": {"name": name, "parameters": {
            "properties": dict.fromkeys(required + optional, {}), "required": required,
        }}}
        for name, required, optional in [
            ("generate_image", ["prompt", "style"], ["quality"]),
            ("edit_image", ["instruction"], ["target"]),
            ("more_like_this", [], []),
            ("finish_image", [], []),
        ]
    ]

    def test_plain_text_is_returned_trimmed(self):
        self.assertEqual(split_tool_call("  Hello.  ", FakeTokenizer, self.tools), {"text": "Hello."})

    def test_a_tool_call_is_separated_from_the_text_around_it(self):
        call = {"name": "generate_image", "arguments": {"prompt": "A fox"}}
        text = f"On it. <|tool_call>{json.dumps(call)}<tool_call|>"
        self.assertEqual(split_tool_call(text, FakeTokenizer, self.tools), {"text": "On it.", "tool_call": call})

    def test_a_malformed_call_is_an_error_not_text_for_the_user(self):
        with self.assertRaises(ValueError):
            split_tool_call("<|tool_call>not json<tool_call|>", FakeTokenizer, self.tools)

    def test_an_argument_name_written_twice_is_read_once(self):
        tokenizer = SimpleNamespace(
            tool_call_start=gemma4.tool_call_start, tool_call_end=gemma4.tool_call_end,
            tool_parser=gemma4.parse_tool_call,
        )
        text = '<|tool_call>call:generate_image{count:4,prompt,prompt:<|"|>Four covers, each one new<|"|>}<tool_call|>'
        self.assertEqual(split_tool_call(text, tokenizer, self.tools), {"text": "", "tool_call": {
            "name": "generate_image", "arguments": {"count": 4, "prompt": "Four covers, each one new"},
        }})

    def test_without_tools_the_markup_is_just_text(self):
        text = "<|tool_call>{}<tool_call|>"
        self.assertEqual(split_tool_call(text, FakeTokenizer, None), {"text": text})

    def test_arguments_written_alone_are_a_call_to_the_tool_they_belong_to(self):
        arguments = {"prompt": "A fox", "style": "illustration", "quality": "best"}
        self.assertEqual(
            split_tool_call(json.dumps(arguments, indent=2), FakeTokenizer, self.tools),
            {"text": "", "tool_call": {"name": "generate_image", "arguments": arguments}},
        )

    def test_json_that_is_no_tools_arguments_stays_text(self):
        for answer in ['{"prompt": "A fox"}', '{"prompt": "A fox", "style": "x", "size": 3}', "{}", "[1, 2]", '"A fox"']:
            self.assertEqual(split_tool_call(answer, FakeTokenizer, self.tools), {"text": answer})


class ImagePartsTests(unittest.TestCase):
    def test_photos_go_in_front_of_their_message_each_under_its_label(self):
        shown, photos = with_image_parts([
            {"role": "system", "content": "Be brief."},
            {"role": "user", "content": "Same build as image 2.", "images": [
                {"label": "image 1", "path": "/one.png"},
                {"label": "image 2", "path": "/two.png"},
            ]},
        ])
        self.assertEqual(shown, [
            {"role": "system", "content": "Be brief."},
            {"role": "user", "content": [
                {"type": "text", "text": "image 1:"},
                {"type": "image"},
                {"type": "text", "text": "image 2:"},
                {"type": "image"},
                {"type": "text", "text": "Same build as image 2."},
            ]},
        ])
        self.assertEqual(photos, ["/one.png", "/two.png"])


class KeepUntouchedTests(unittest.TestCase):
    def setUp(self):
        random = np.random.default_rng(0)
        self.source = Image.fromarray(random.integers(60, 200, (256, 256, 3), dtype=np.uint8))
        # What the edit model hands back for an untouched area: the source, slightly off everywhere.
        self.rendered = np.clip(np.asarray(self.source).astype(int) + random.integers(-4, 5, (256, 256, 3)), 0, 255)

    def test_a_local_edit_gets_the_source_pixels_back_around_it(self):
        edited = self.rendered.copy()
        edited[96:160, 96:160] = 255  # the edit: a white square
        result = np.asarray(_keep_untouched(self.source, Image.fromarray(edited.astype(np.uint8))))

        source = np.asarray(self.source)
        self.assertTrue((result[:64] == source[:64]).all(), "far from the edit, the source is restored exactly")
        self.assertTrue((result[104:152, 104:152] == 255).all(), "the edit itself is kept")

    def test_a_global_edit_is_left_alone(self):
        edited = Image.fromarray((self.rendered * 0.4).astype(np.uint8))  # the whole image darkened
        self.assertIs(_keep_untouched(self.source, edited), edited)


class EditTests(unittest.TestCase):
    """The edit request, with the edit model replaced by one that paints a white square on the source."""

    def setUp(self):
        folder = Path(tempfile.mkdtemp())
        random = np.random.default_rng(0)
        self.source = random.integers(60, 200, (256, 256, 3), dtype=np.uint8)
        Image.fromarray(self.source).save(folder / "source.png")
        rendered = np.clip(self.source.astype(int) + random.integers(-4, 5, (256, 256, 3)), 0, 255)
        rendered[96:160, 96:160] = 255
        self.calls = []
        self.verification = {"verified": True, "retries": 0}
        model = SimpleNamespace(
            progress=SimpleNamespace(report=None),
            generate_image=lambda **options: self.calls.append(options)
            or SimpleNamespace(image=Image.fromarray(rendered.astype(np.uint8)), verification=self.verification),
        )
        self.pool = SimpleNamespace(is_loaded=lambda repo: True, get=lambda repo, load: model)
        self.request = {
            "model": "a/edit", "seed": 1, "prompt": "Add a white square.", "steps": 8, "width": 256, "height": 256,
            "images": [str(folder / "source.png")], "output": str(folder / "edited.png"),
        }

    def edit(self, **options) -> dict:
        report = SimpleNamespace(progress=lambda stage, fraction=None: None)
        return images.edit({**self.request, **options}, report, self.pool)

    def edited(self, **options) -> np.ndarray:
        return np.asarray(Image.open(self.edit(**options)["path"]))

    def test_a_full_edit_runs_the_whole_schedule_and_restores_what_it_left_alone(self):
        result = self.edited()
        self.assertEqual(self.calls[0]["strength"], 1)
        self.assertTrue((result[:64] == self.source[:64]).all())

    def test_a_light_edit_runs_its_share_of_the_schedule_and_is_kept_as_drawn(self):
        result = self.edited(strength=0.65)
        self.assertEqual(self.calls[0]["strength"], 0.65)
        self.assertFalse((result[:64] == self.source[:64]).all())

    def test_an_edit_is_not_checked_unless_asked(self):
        self.assertNotIn("check", self.edit())
        self.assertFalse(self.calls[0]["verify"])

    def test_a_checked_edit_tells_how_the_check_went(self):
        outcomes = {"passed": (True, 0), "retried": (True, 1), "failed": (False, 1)}
        for check, (verified, retries) in outcomes.items():
            self.verification = {"verified": verified, "retries": retries}
            self.assertEqual(self.edit(verify=True)["check"], check)
        self.assertEqual((self.calls[-1]["verify"], self.calls[-1]["verify_retries"]), (True, 1))


class UpscaleTests(unittest.TestCase):
    """The upscale request, with the model replaced by one that only resizes."""

    def test_the_image_comes_back_at_exactly_the_size_asked_for(self):
        folder = Path(tempfile.mkdtemp())
        Image.new("RGB", (300, 200)).save(folder / "source.png")
        calls, stages = [], []
        # Told the shorter side, the model keeps the proportions and lands a few pixels off on the longer one.
        model = SimpleNamespace(
            generate_image=lambda **options: calls.append(options)
            or SimpleNamespace(image=Image.new("RGB", (options["resolution"] * 3 // 2 - 2, options["resolution"]))),
        )
        pool = SimpleNamespace(is_loaded=lambda repo: False, get=lambda repo, load: model)
        request = {
            "model": "a/upscale", "seed": 3, "image": str(folder / "source.png"), "width": 608, "height": 416,
            "output": str(folder / "large.png"),
        }
        report = SimpleNamespace(progress=lambda stage, fraction=None: stages.append((stage, fraction)))
        result = images.upscale(request, report, pool)

        self.assertEqual(calls, [{"seed": 3, "image_path": request["image"], "resolution": 416}])
        # Its one step says nothing about how far the work is: no fraction is reported.
        self.assertEqual(stages, [("loading", None), ("rendering", None)])
        with Image.open(result["path"]) as large:
            self.assertEqual(large.size, (608, 416))


class DownloadTests(unittest.TestCase):
    def download(self, **options) -> tuple[list, mock.Mock]:
        """Downloads a repository of two files, 30 and 70 bytes. Returns the fractions reported and the fetch."""
        folder = Path(tempfile.mkdtemp())
        (folder / "wanted.safetensors").write_bytes(bytes(30))
        siblings = [
            SimpleNamespace(rfilename="wanted.safetensors", size=30),
            SimpleNamespace(rfilename="other.safetensors", size=70),
        ]
        fractions = []
        reported = threading.Event()
        # The fetch lasts until the watcher has looked at the folder once.
        fetch = mock.Mock(side_effect=lambda *arguments, **keywords: reported.wait(5))
        with (
            mock.patch.object(download_module, "HfApi", lambda: SimpleNamespace(
                model_info=lambda repo, files_metadata: SimpleNamespace(siblings=siblings)
            )),
            mock.patch.object(download_module, "snapshot_download", fetch),
        ):
            download_module.download(
                {"repo": "a/model", **options},
                SimpleNamespace(progress=lambda stage, fraction=None: fractions.append(fraction) or reported.set()),
                SimpleNamespace(path=lambda repo: folder),
            )
        self.assertTrue((folder / download_module.COMPLETION_MARKER).exists())
        return fractions, fetch

    def test_a_whole_repository_is_measured_against_all_its_files(self):
        fractions, fetch = self.download()
        self.assertEqual(fractions[0], 0.3)
        self.assertIsNone(fetch.call_args.kwargs["allow_patterns"])

    def test_a_model_that_names_its_files_downloads_and_measures_only_those(self):
        fractions, fetch = self.download(files=["wanted.safetensors"])
        self.assertEqual(fractions[0], 1.0)
        self.assertEqual(fetch.call_args.kwargs["allow_patterns"], ["wanted.safetensors"])


class ModelPoolTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        for name, megabytes in [("a--one", 4), ("a--two", 4), ("a--three", 4)]:
            (self.folder / name).mkdir()
            (self.folder / name / "weights").write_bytes(bytes(megabytes * 1024 * 1024))
        self.pool = ModelPool(self.folder)
        # Room for two of the three models.
        self.pool._budget = int(2.5 * 4 * 1024 * 1024 * pool_module.FOOTPRINT)

    def test_a_model_is_loaded_once_and_then_reused(self):
        loads = []
        for _ in range(2):
            self.pool.get("a/one", lambda path: loads.append(path) or "model")
        self.assertEqual(loads, [self.folder / "a--one"])

    def test_the_least_recently_used_model_makes_room(self):
        for repo in ["a/one", "a/two"]:
            self.pool.get(repo, lambda path: object())
        self.pool.get("a/one", lambda path: object())  # now "two" is the least recently used
        self.pool.get("a/three", lambda path: object())
        self.assertEqual(
            [self.pool.is_loaded(repo) for repo in ["a/one", "a/two", "a/three"]], [True, False, True]
        )

    def test_the_forms_of_a_model_are_not_kept_together(self):
        self.pool.get("a/one", lambda path: object())
        self.pool.get("a/one", lambda path: object(), "vision")
        self.assertEqual([self.pool.is_loaded("a/one"), self.pool.is_loaded("a/one", "vision")], [False, True])


class ReporterTests(unittest.TestCase):
    def test_every_event_is_one_json_line_tagged_with_the_request(self):
        stream = io.StringIO()
        reporter = Reporter(stream, "42")
        reporter.progress("rendering", 0.5)
        reporter.done(None)
        reporter.error("Out of memory")
        self.assertEqual([json.loads(line) for line in stream.getvalue().splitlines()], [
            {"id": "42", "event": "progress", "stage": "rendering", "fraction": 0.5},
            {"id": "42", "event": "done", "result": {}},
            {"id": "42", "event": "error", "message": "Out of memory"},
        ])


if __name__ == "__main__":
    unittest.main()
