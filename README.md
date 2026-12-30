# Free Range

![The egg flees the flour avalanche](stills/1.jpg)

A disaster movie on a kitchen counter. The hero is an egg.

This is the complete source for *Free Range* (1m 06s, 1920×1080, 24 fps, 1,588 frames), written and rendered by Claude Opus 5.6 in one 23h 49m run on an M5 Pro Mac mini with [Bloodshot](https://github.com/anomalyco/bloodshot). Everything in the picture is path traced from code.

**Watch or download** · [Free Range (1920×1080, 360 MB)](https://github.com/jackdnl/free-range/releases/download/v1/free-range-1920x1080.mp4)

[Explosion](stills/2.jpg) · [The chick](stills/3.jpg) · [Title on the egg box](stills/4.jpg)

## Render a frame

Needs an Apple Silicon Mac on macOS 15 or newer, Xcode command line tools, Node 20.11+ and FFmpeg. Tested only on an M5 Pro with 48 GB on macOS 27.0.

```sh
git clone https://github.com/jackdnl/free-range.git
cd free-range
./build.sh
node render/render.mjs final 60 60
```

[build.sh](build.sh) fetches [Bloodshot `42adf2e`](https://github.com/anomalyco/bloodshot/tree/42adf2e5c4960aa8da13e8fb3227081956ce3fec), applies the patch, downloads the 253 MB asset pack, installs the pinned Blood 0.0.23 toolchain and builds the film (about a minute plus downloads).

`node render/render.mjs final 60 60` renders one frame without any simulation (about 30 seconds) and writes `bloodshot/target/negative/f60.png`. Replace `60 60` with `1450 1450` for the chick next to the tray of 30 eggs.

## Bake the simulations and render the film

To render a shot with flour in the air without baking everything, run the smallest simulation (`plop`, 43 seconds, 1.5 GB) and pick a hatching frame:

```sh
./bake/bake.sh plop
node render/render.mjs final 1290 1290
```

To build the whole 1,588-frame film from scratch:

```sh
./bake/bake.sh
node render/render.mjs final
node render/finish.mjs steady
node render/finish.mjs print prints
(cd bloodshot && ./target/free_range --audio-out target/mix.wav)
node render/finish.mjs encode prints free-range.mp4 target/mix.wav
```

- `./bake/bake.sh` bakes all six flour and fire simulations (about 11 minutes, 120 GB of disk).
- `node render/render.mjs final` renders all 1,588 frames (about 15 hours on an M5 Pro; stops and resumes at any frame).
- `finish.mjs` takes the simmer out of the flour shots (`steady`), prints every frame (`print`) and encodes the H.264 master with the mixed soundtrack (`encode`). The `prints`, `target/mix.wav` and `free-range.mp4` paths are inside `bloodshot/`.

Of 16 frames rendered from a fresh copy of this repo, 14 are byte for byte the same as in the film. The other two differ by less than the eye can see, because Opus still adjusted the kitchen after rendering them.

## Inside the repo

| Path | What it holds |
| --- | --- |
| [`film/`](film/) | The film: 3,982 lines of Blood (kitchen, props, egg, acting, flour, flame, chick, captions and sound) |
| [`bake/`](bake/) | The flour and fire solver in Metal (`flour.metal`, `flour.m`) and the six simulation jobs |
| [`render/`](render/) | Frame renderer, the pass that takes the simmer out of the flour (`steady.m`), colour print and encode |
| [`engine/`](engine/) | Opus's changes to Bloodshot as [one patch](engine/free-range.patch), with tests |
| [`assets/`](assets/) | Paper labels (`labels.swift`) and the scripts that fetched and cut the borrowed assets |

The [v1 release](https://github.com/jackdnl/free-range/releases/tag/v1) also includes [`free-range-sound-originals.tar`](https://github.com/jackdnl/free-range/releases/download/v1/free-range-sound-originals.tar) (80 MB): the untouched CC0 sound packs and the two public-domain Grieg recordings that [`assets/sounds.mjs`](assets/sounds.mjs) cuts from.

## Licence

The film, its code, labels, simulation and render tools are under the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE). Third-party models, textures, sounds, Grieg recordings and [Bloodshot](engine/LICENSE) keep their own terms. See [ASSETS.md](ASSETS.md) for credits and [scope](ASSETS.md#licence).
