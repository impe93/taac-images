"""Unit tests of the engine's own logic. No model is loaded.

Run with the embedded runtime, from the repository root:

    PYTHONPATH=Engine Engine/dist/runtime/bin/python3 -B -m unittest discover -s Engine/tests
"""

import io
import json
import tempfile
import unittest
from pathlib import Path

import mlx.core as mx
import numpy as np
from PIL import Image

from taac_engine import pool as pool_module
from taac_engine.__main__ import Reporter
from taac_engine.chat import marked_strings, no_reasoning, split_tool_call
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
    tools = [{"type": "function", "function": {"name": "generate_image"}}]

    def test_plain_text_is_returned_trimmed(self):
        self.assertEqual(split_tool_call("  Hello.  ", FakeTokenizer, self.tools), {"text": "Hello."})

    def test_a_tool_call_is_separated_from_the_text_around_it(self):
        call = {"name": "generate_image", "arguments": {"prompt": "A fox"}}
        text = f"On it. <|tool_call>{json.dumps(call)}<tool_call|>"
        self.assertEqual(split_tool_call(text, FakeTokenizer, self.tools), {"text": "On it.", "tool_call": call})

    def test_a_malformed_call_is_an_error_not_text_for_the_user(self):
        with self.assertRaises(ValueError):
            split_tool_call("<|tool_call>not json<tool_call|>", FakeTokenizer, self.tools)

    def test_without_tools_the_markup_is_just_text(self):
        text = "<|tool_call>{}<tool_call|>"
        self.assertEqual(split_tool_call(text, FakeTokenizer, None), {"text": text})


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
