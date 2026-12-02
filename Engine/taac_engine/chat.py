"""The language model: one chat turn that answers in text or calls a tool."""

import mlx.core as mx
from mlx_lm import load, stream_generate
from mlx_lm.sample_utils import make_logits_processors, make_sampler

MAX_TOKENS = 1024
# How the next token is drawn, as `make_sampler` takes it.
SAMPLING = {"temp": 0.7, "top_p": 0.95, "top_k": 64}
# What Gemma writes on both sides of a string argument in a tool call.
STRING_MARK = '<|"|>'
# How many of the latest tokens are read to tell that a string argument is about to start.
KEY_TOKENS = 12


def warm(request: dict, report, pool) -> dict:
    """Loads the model ahead of the first message, so the first answer does not wait for it."""
    pool.get(request["model"], lambda path: load(str(path)))
    return {}


def chat(request: dict, report, pool) -> dict:
    """Runs `messages` through the model. Returns its `text` and, if it called one, the `tool_call`.

    A message may carry `images`: photos the model looks at, each with the `label` the text calls it by
    and its `path`.
    """
    if any(message.get("images") for message in request["messages"]):
        # Imported on first use: most conversations have no photos, and the engine starts faster without it.
        from . import vision

        return vision.chat(request, report, pool)

    if not pool.is_loaded(request["model"]):
        report.progress("loading")
    model, tokenizer = pool.get(request["model"], lambda path: load(str(path)))

    report.progress("thinking")
    tools = request.get("tools") or None
    prompt = tokenizer.apply_chat_template(
        request["messages"], tools=tools, add_generation_prompt=True, enable_thinking=False
    )
    text = "".join(
        response.text
        for response in stream_generate(
            model,
            tokenizer,
            prompt,
            max_tokens=MAX_TOKENS,
            sampler=make_sampler(**SAMPLING),
            logits_processors=no_reasoning(tokenizer) + marked_strings(tokenizer, tools),
        )
    )
    return split_tool_call(text, tokenizer, tools)


def no_reasoning(tokenizer) -> list:
    """Logits processors that keep the model from opening a reasoning block.

    The prompt switches reasoning off, yet the model can still open a block, and now and then keeps
    writing empty ones until it runs out of tokens. Barring the token that opens one rules that out.
    """
    if not tokenizer.think_start:
        return []
    opening = tokenizer.encode(tokenizer.think_start, add_special_tokens=False)[0]
    return make_logits_processors(logit_bias={opening: float("-inf")})


def marked_strings(tokenizer, tools) -> list:
    """Logits processors that open every string argument of a tool call with its mark.

    Depending on the conversation, the model starts some strings without the mark, and the call then
    derails into text no parser reads. Right after the name of a string parameter the mark is the only
    valid token, so it is the only one left to choose.
    """
    mark = tokenizer.encode(STRING_MARK, add_special_tokens=False)
    names = {
        name
        for tool in tools or []
        for name, schema in tool["function"]["parameters"]["properties"].items()
        if schema.get("type") == "string"
    }
    if len(mark) != 1 or not names:
        return []
    # Arguments are written `{name:value,name:value}`, without spaces.
    keys = tuple(f"{before}{name}:" for name in names for before in "{,")

    def process(tokens, logits):
        if not tokenizer.decode(tokens[-KEY_TOKENS:].tolist()).endswith(keys):
            return logits
        only_mark = mx.full(logits.shape, -mx.inf)
        only_mark[:, mark[0]] = 0
        return only_mark

    return [process]


def split_tool_call(text: str, tokenizer, tools) -> dict:
    """Separates the model's tool call, written in its own markup, from the surrounding text."""
    start, end = tokenizer.tool_call_start, tokenizer.tool_call_end
    if not tools or not start or start not in text:
        return {"text": text.strip()}

    before, _, rest = text.partition(start)
    body, _, after = rest.partition(end)
    try:
        call = tokenizer.tool_parser(body, tools)
    except ValueError:  # the model garbled its call: its markup is nothing to show the user
        raise ValueError("The assistant's answer came out garbled. Send your message again.") from None
    if isinstance(call, list):
        call = call[0]
    return {"text": (before + after).strip(), "tool_call": call}
