# TaacImage

**Create and edit images by chatting, entirely on your Mac.**

TaacImage is a macOS app for making pictures the way you would ask a person: describe what you want in a
chat, point at a photo, mark an area, say "make it bluer" or "show more of the sky". A local language
model reads your request, writes the prompt the right image model responds to, picks the pipeline and its
settings, and the image appears on the canvas. Every model runs on-device.

## Why

Two things stand between most people and good image models:

- **Privacy.** The convenient tools upload your prompts and your photos (your face, your family, your
  drafts) to someone else's servers. TaacImage keeps everything on your Mac: no account, no API key,
  nothing sent anywhere. The only network traffic is the one-time model download.
- **Complexity.** The private tools mean node graphs, samplers, step counts, LoRAs and model-specific
  prompt dialects. TaacImage hides all of that behind a conversation: the assistant chooses the model, the
  steps, the canvas, the strength of an edit and the quality, so you only say what you want.

## What it can do

- **Generate** photographs (Z-Image Turbo) or anime, manga and illustrations (Anima Turbo), as a quick
  draft or at full quality, one image or several alternatives.
- **Edit** an image with an instruction, lightly or fully, on the whole picture or only on an area you
  mark (Qwen-Image 2.1).
- **Extend** a picture to another shape or toward one side, with the scene continuing into the new space.
- **Follow** the pose or the layout of a reference picture (ControlNet + Depth Anything).
- **Swap faces** and **compose** several photos into one (the person from one, the outfit from another).
- **Finish** a draft at full quality, or **upscale** any other image to about 4 megapixels (SeedVR2).

The assistant is Gemma 4 (E4B or 12B), with vision for the photos you upload. On first launch the app
suggests the model that fits your Mac's memory and downloads everything it needs.

## How it works

The app is two processes:

- **TaacImages/** — the SwiftUI app: chat, canvas, conversations, model library, and the agent that turns
  each message into an action (`Agent/`). The assistant calls tools (`generate_image`, `edit_image`,
  `extend_image`, …) and `PipelinePlanner` turns each call into engine operations.
- **Engine/** — a Python engine on [MLX](https://github.com/ml-explore/mlx) (`mflux`, `mlx-lm`,
  `mlx-vlm`). It reads one JSON request per line on stdin, answers with JSON events on stdout, and keeps
  models warm within the Mac's memory. The app embeds a self-contained Python runtime, so the finished app
  has no external dependency.

Models live in `~/Library/Application Support/TaacImages/Models`, conversations and their images in
`~/Library/Application Support/TaacImages/Conversations`.

## Requirements

- A Mac with Apple silicon and macOS 27; 32 GB of unified memory recommended (smaller Macs get the
  lighter assistant).
- About 50 GB of free disk space for the models.
- To build: Xcode 27 and [`uv`](https://docs.astral.sh/uv/).

## Build and test

Open `TaacImages.xcodeproj` and run the `TaacImages` scheme. The "Embed Inference Engine" build phase runs
`Engine/build_runtime.sh`, which builds the Python runtime into `Engine/dist/runtime` the first time (and
whenever the requirements change) and copies it into the app bundle.

```bash
xcodebuild -project TaacImages.xcodeproj -scheme TaacImages -configuration Debug -derivedDataPath DerivedData test
```

```bash
PYTHONPATH=Engine Engine/dist/runtime/bin/python3 -B -m unittest discover -s Engine/tests
```

The Swift tests run inside the app without starting the engine; the engine tests need the runtime built
by the first command.

## License

TaacImage's code is released under the [MIT License](LICENSE).

The models it downloads are not part of this repository and keep their own licenses, shown in Settings. Most are Apache 2.0; Gemma follows the Gemma
Terms of Use. Two restrict commercial use: images made or edited with **Qwen-Image** may not be used
commercially, and **Anima** is for non-commercial use (the images it generates may be used commercially).
