"""The language model looking at photos: a chat turn whose messages carry images.

mlx-lm runs Gemma as a text model and leaves out the weights of its image input. mlx-vlm loads them
too, so a turn with photos runs there, under the same sampling and the same guards as any other turn.
"""

from mlx_lm.sample_utils import make_sampler
from mlx_lm.utils import load_tokenizer
from mlx_vlm import load, stream_generate

from .chat import MAX_TOKENS, SAMPLING, marked_strings, no_media_marks, no_reasoning, split_tool_call

# The form the pool keeps this build of the model under, apart from the text-only one.
FORM = "vision"


def chat(request: dict, report, pool) -> dict:
    """`chat.chat` for a request with photos: the model sees them where the messages show them."""
    if not pool.is_loaded(request["model"], FORM):
        report.progress("loading")
    model, processor, tokenizer = pool.get(request["model"], _load, FORM)

    report.progress("thinking")
    tools = request.get("tools") or None
    messages, photos = with_image_parts(request["messages"])
    prompt = tokenizer.apply_chat_template(
        messages, tools=tools, add_generation_prompt=True, enable_thinking=False, tokenize=False
    )
    text = "".join(
        response.text
        for response in stream_generate(
            model,
            processor,
            prompt,
            image=photos,
            max_tokens=MAX_TOKENS,
            sampler=make_sampler(**SAMPLING),
            logits_processors=no_reasoning(tokenizer) + no_media_marks(tokenizer) + marked_strings(tokenizer, tools),
        )
    )
    return split_tool_call(text, tokenizer, tools)


def _load(path):
    """The model, the processor that turns photos into its input, and mlx-lm's tokenizer, which is the
    one that knows Gemma's tool-call markup."""
    model, processor = load(str(path))
    return model, processor, load_tokenizer(path)


def with_image_parts(messages: list[dict]) -> tuple[list[dict], list[str]]:
    """The messages as the chat template reads images, and the photos' paths in the order it meets them.

    A message's `images` go in front of its text, each introduced by its `label`.
    """
    shown, photos = [], []
    for message in messages:
        parts = []
        for image in message.get("images") or []:
            parts += [{"type": "text", "text": f"{image['label']}:"}, {"type": "image"}]
            photos.append(image["path"])
        content = [*parts, {"type": "text", "text": message["content"]}] if parts else message["content"]
        shown.append({"role": message["role"], "content": content})
    return shown, photos
