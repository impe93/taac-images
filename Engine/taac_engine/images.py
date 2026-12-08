"""The image models: text-to-image, instruction-based editing and enlarging, through mflux."""

from pathlib import Path

import numpy as np
from mflux.models.anima.variants.txt2img.anima import Anima
from mflux.models.common.config import ModelConfig
from mflux.models.qwen21.variants.edit.qwen_image_21_edit import QwenImage21Edit
from mflux.models.seedvr2.variants.upscale.seedvr2 import SeedVR2
from mflux.models.z_image import ZImage
from mflux.utils.exif_orientation import open_oriented
from PIL import Image, ImageFilter


class StepProgress:
    """mflux in-loop callback that reports each denoising step to the current request."""

    def __init__(self):
        self.report = None

    def call_in_loop(self, t, seed, prompt, latents, config, time_steps) -> None:
        if self.report:
            self.report.progress("rendering", (t + 1) / config.num_inference_steps)


def _with_progress(model):
    """Attaches the step callback a loaded model keeps for its whole life."""
    model.progress = StepProgress()
    model.callbacks.register(model.progress)
    return model


# How to load the weights of each text-to-image family.
GENERATION_FAMILIES = {
    "z-image-turbo": lambda path: ZImage(model_path=str(path), model_config=ModelConfig.z_image_turbo()),
    "anima-turbo": lambda path: Anima(model_path=str(path), model_config=ModelConfig.anima_turbo()),
}

# Side, in pixels, of the square the reference images of an edit are scaled to fit.
REFERENCE = 1024
# A masked edit repaints one region and copies the rest from the source: a smaller reference is as good, and faster.
MASKED_REFERENCE = 768

# Side of the squares the edited image is compared to its source in, in pixels.
BLOCK = 16
# Mean difference (0-255) above which a block counts as changed by the edit.
CHANGED = 20
# Highest typical difference of the unchanged blocks for it to be mere re-rendering noise.
NOISE = 8


def _warm(request: dict, report, pool, loader):
    """The model of the request, loaded on first use."""
    if not pool.is_loaded(request["model"]):
        report.progress("loading")
    return pool.get(request["model"], loader)


def _load(request: dict, report, pool, loader):
    """The model of the request, set to report each of its denoising steps."""
    model = _warm(request, report, pool, lambda path: _with_progress(loader(path)))
    model.progress.report = report
    report.progress("rendering", 0)
    return model


def _save(image: Image.Image, output: str) -> dict:
    Path(output).parent.mkdir(parents=True, exist_ok=True)
    image.save(output)
    return {"path": output}


def _keep_untouched(source: Image.Image, edited: Image.Image) -> Image.Image:
    """Puts the source's own pixels back wherever the edit left the picture as it was.

    The edit model renders the whole image again, so areas it did not change still come back slightly
    different, and would wear down edit after edit. When the change is confined to a region and the
    rest matches the source up to that rendering noise, the rest is taken from the source.
    """
    source = source.resize(edited.size, Image.Resampling.LANCZOS)
    difference = np.abs(np.asarray(edited, np.int16) - np.asarray(source, np.int16)).mean(axis=2)
    grid = (edited.width // BLOCK, edited.height // BLOCK)
    blocks = np.asarray(Image.fromarray(difference.astype(np.uint8)).resize(grid, Image.Resampling.BOX))
    changed = blocks > CHANGED
    if changed.mean() > 0.5 or np.median(blocks[~changed]) > NOISE:
        return edited  # the whole image changed: there is nothing to put back

    # Grown by one block so the seam falls outside the change, then upscaled into a soft edge.
    mask = Image.fromarray(changed).convert("L").filter(ImageFilter.MaxFilter(3))
    return Image.composite(edited, source, mask.resize(edited.size, Image.Resampling.BILINEAR))


def generate(request: dict, report, pool) -> dict:
    """Text-to-image with the model family named in the request."""
    model = _load(request, report, pool, GENERATION_FAMILIES[request["family"]])
    image = model.generate_image(
        seed=request["seed"],
        prompt=request["prompt"],
        num_inference_steps=request["steps"],
        width=request["width"],
        height=request["height"],
    )
    return _save(image.image.convert("RGB"), request["output"])


def edit(request: dict, report, pool) -> dict:
    """Edits `images[0]` following the prompt, with the other images as references.

    With a `mask_target`, the model locates that region and repaints only it: every pixel outside is
    copied from the source. Without one, or if the region cannot be found, the whole image is edited
    and the parts that came back unchanged are restored from the source.

    A `strength` below 1 runs only that share of the schedule, starting from the source instead of
    from noise: the change is applied lightly and the image stays close to what it was. Such an edit
    moves the whole picture a little, so nothing in it counts as unchanged and nothing is restored.

    With `verify`, the model compares its result with the prompt and, when the change is not there,
    draws it once more from the next seed. The result's `check` tells how that went: "passed",
    "retried" when the second attempt brought the change out, "failed" when neither did.
    """
    model = _load(
        request,
        report,
        pool,
        lambda path: QwenImage21Edit(model_path=str(path), model_config=ModelConfig.qwen_image_21_turbo()),
    )

    def run(mask_target):
        return model.generate_image(
            seed=request["seed"],
            prompt=request["prompt"],
            num_inference_steps=request["steps"],
            width=request["width"],
            height=request["height"],
            image_paths=request["images"],
            auto_mask=mask_target,
            strength=strength,
            verify=verify,
            verify_retries=1,
            output_resolution=MASKED_REFERENCE if mask_target else REFERENCE,
        )

    mask_target = request.get("mask_target")
    strength = request.get("strength", 1)
    verify = request.get("verify", False)
    try:
        image = run(mask_target)
    except ValueError as error:
        if not mask_target or "auto_mask" not in str(error):
            raise
        mask_target = None
        image = run(None)

    edited = image.image.convert("RGB")
    if not mask_target and strength == 1:
        edited = _keep_untouched(open_oriented(request["images"][0]).convert("RGB"), edited)
    result = _save(edited, request["output"])
    if verify:
        passed = "retried" if image.verification["retries"] else "passed"
        result["check"] = passed if image.verification["verified"] else "failed"
    return result


def upscale(request: dict, report, pool) -> dict:
    """Enlarges `image` to `width` by `height`: the same picture, with the fine detail its new size calls for.

    The model is told the length of the shorter side and keeps the proportions of the image, which can
    leave the longer side a few pixels off: the result is fitted to the size asked for.
    """
    # Its weights are published in 16 bits: held in 8 they take a third less memory and draw the same picture.
    model = _warm(request, report, pool, lambda path: SeedVR2(model_path=str(path), quantize=8))
    # A single denoising step between two long passes of the autoencoder: there is no fraction worth showing.
    report.progress("rendering")
    size = (request["width"], request["height"])
    image = model.generate_image(seed=request["seed"], image_path=request["image"], resolution=min(size))
    return _save(image.image.convert("RGB").resize(size, Image.Resampling.LANCZOS), request["output"])
