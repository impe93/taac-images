"""The image models: text-to-image, following a guide, instruction-based editing, extending and enlarging,
through mflux."""

import copy
from pathlib import Path

import numpy as np
from mflux.models.anima.variants.txt2img.anima import Anima
from mflux.models.common.config import ModelConfig
from mflux.models.qwen21.latent_creator.qwen_image21_latent_creator import QwenImage21LatentCreator
from mflux.models.qwen21.model.qwen21_text_encoder.grounding import QwenImage21Grounding
from mflux.models.qwen21.variants.edit.qwen_image_21_edit import QwenImage21Edit
from mflux.models.seedvr2.variants.upscale.seedvr2 import SeedVR2
from mflux.models.z_image import ZImage
from mflux.models.z_image.variants.controlnet.control_types import ControlSpec, ControlType
from mflux.models.z_image.variants.controlnet.controlnet_util import ZImageControlnetUtil
from mflux.models.z_image.variants.controlnet.z_image_turbo_controlnet import ZImageTurboControlnet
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

# The form the pool keeps the photorealistic model in while a control network steers it.
GUIDED = "guided"

# The app draws every guide itself, light on black: the skeleton of a pose, the outlines of a sketch, the
# depth of a scene. mflux would prepare it once more for its kind, with networks that need PyTorch, which
# the runtime leaves out: the guide reaches the control network as the app drew it.
ZImageControlnetUtil._preprocess = staticmethod(lambda image, kind: image)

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

# Width, in pixels, of the band along an extended image's new edges that is drawn again to blend into
# the new space. Narrower, a line shows where a plain sky meets the new one; this wide, the image changes
# by about 3 levels in 255 next to its edge and not at all past the band.
BLEND = 48
# What the new space of an extended image shows the edit model before it is drawn.
EMPTY = "white"


def _warm(request: dict, report, pool, loader, form: str = "", also: tuple[str, ...] = ()):
    """The model of the request in `form`, loaded on first use."""
    if not pool.is_loaded(request["model"], form):
        report.progress("loading")
    return pool.get(request["model"], loader, form, also)


def _load(request: dict, report, pool, loader, form: str = "", also: tuple[str, ...] = ()):
    """The model of the request in `form`, set to report each of its denoising steps."""
    model = _warm(request, report, pool, lambda path: _with_progress(loader(path)), form, also)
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


def _guided_model(path, control_net: Path):
    """The photorealistic model with the control network beside it, held in 8 bits as the model is."""
    config = copy.copy(ModelConfig.z_image_turbo_controlnet_union_2_1())
    config.controlnet_model = str(control_net)
    return ZImageTurboControlnet(model_path=str(path), model_config=config, quantize=8)


def follow(request: dict, report, pool) -> dict:
    """Text-to-image that keeps what `guide` shows: a picture the app drew of what the new image takes from
    another one (the skeleton of a pose, the outlines of a sketch, the depth of a scene), `width` by `height`.
    The network in `control_net` holds the drawing to it with `strength`; everything else comes from the prompt.
    """
    control_net = request["control_net"]
    model = _load(request, report, pool, lambda path: _guided_model(path, pool.path(control_net)), GUIDED, (control_net,))
    image = model.generate_image(
        seed=request["seed"],
        prompt=request["prompt"],
        # Any kind: the network tells a pose from outlines or depth by looking at the guide.
        controls=[ControlSpec(type=ControlType.hed, image_path=request["guide"])],
        num_inference_steps=request["steps"],
        width=request["width"],
        height=request["height"],
        controlnet_strength=request["strength"],
    )
    return _save(image.image.convert("RGB"), request["output"])


def _edit_model(path):
    return QwenImage21Edit(model_path=str(path), model_config=ModelConfig.qwen_image_21_turbo())


def _area_mask(area: list[float], size: tuple[int, int]) -> Image.Image:
    """The mask of an `area` given as fractions of the image (left, top, right, bottom): white inside,
    with the margin and the soft edge the edit model gives the boxes it finds by itself."""
    return QwenImage21Grounding.rasterize_mask(tuple(area), size)


def edit(request: dict, report, pool) -> dict:
    """Edits `images[0]` following the prompt, with the other images as references.

    With an `area` (left, top, right, bottom, as fractions of the image) only that area is repainted.
    The model draws at its own size and the area is put back into the source at the source's size,
    `width` by `height`: every pixel outside it stays exactly as it was.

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
    model = _load(request, report, pool, _edit_model)
    area = request.get("area")
    size = (request["width"], request["height"])
    # An area is drawn at the model's own size for the shape and put back at the source's.
    drawn = QwenImage21LatentCreator.dimensions(REFERENCE, size[0] / size[1]) if area else size

    def run(mask_target):
        return model.generate_image(
            seed=request["seed"],
            prompt=request["prompt"],
            num_inference_steps=request["steps"],
            width=drawn[0],
            height=drawn[1],
            image_paths=request["images"],
            mask_image=_area_mask(area, drawn) if area else None,
            auto_mask=mask_target,
            strength=strength,
            verify=verify,
            verify_retries=1,
            output_resolution=MASKED_REFERENCE if mask_target or area else REFERENCE,
        )

    mask_target = None if area else request.get("mask_target")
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
    source = open_oriented(request["images"][0]).convert("RGB")
    if area:
        source = source.resize(size, Image.Resampling.LANCZOS)
        edited = Image.composite(edited.resize(size, Image.Resampling.LANCZOS), source, _area_mask(area, size))
    elif not mask_target and strength == 1:
        edited = _keep_untouched(source, edited)
    result = _save(edited, request["output"])
    if verify:
        passed = "retried" if image.verification["retries"] else "passed"
        result["check"] = passed if image.verification["verified"] else "failed"
    return result


def extend(request: dict, report, pool) -> dict:
    """Gives `image` more room: placed at `placement` (left, top, right, bottom, in pixels) on a canvas of
    `width` by `height`, it is shown to the edit model with the new space empty, and the model fills that
    space following the prompt. Every pixel of the image is kept, except a narrow band along the edges
    that meet the new space, drawn again so that the old and the new blend without a seam.
    """
    model = _load(request, report, pool, _edit_model)
    left, top, right, bottom = request["placement"]
    width, height = request["width"], request["height"]
    image = open_oriented(request["image"]).convert("RGB").resize((right - left, bottom - top), Image.Resampling.LANCZOS)
    canvas = Image.new("RGB", (width, height), EMPTY)
    canvas.paste(image, (left, top))

    # What is kept: the image, short of the blend band on each side that has new space beyond it.
    mask = Image.new("L", (width, height), 255)
    kept = (
        left + BLEND if left > 0 else 0,
        top + BLEND if top > 0 else 0,
        right - BLEND if right < width else width,
        bottom - BLEND if bottom < height else height,
    )
    mask.paste(0, kept)
    # Soft across the band, and fully drawn again from the image's edge outward: nothing of the empty space is kept.
    mask = mask.filter(ImageFilter.GaussianBlur(BLEND / 4))

    extended = model.generate_image(
        seed=request["seed"],
        prompt=request["prompt"],
        num_inference_steps=request["steps"],
        width=width,
        height=height,
        image_paths=[canvas],
        mask_image=mask,
        output_resolution=REFERENCE,
    )
    return _save(extended.image.convert("RGB"), request["output"])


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
