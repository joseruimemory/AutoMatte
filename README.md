<p align="center"><img src="docs/icon.png" width="128" alt="AutoMatte Ray icon"></p>

# AutoMatte Ray

A small native Mac app (and a command-line tool) that takes product photos of box sets, slipcases and special
editions and removes the background. Drop the photo on the window, drag the clean image out.

Publisher photos of boxed products arrive in every possible framing: some fill the frame, some float small in a sea of
white, many carry a soft shadow on the floor. AutoMatte Ray cuts the object out and, by default, crops the image to the
object's edges, with the photo's own pixels: it is never enlarged (that adds no detail), only made smaller when its
longest side passes the size limit. A shop that places its images by area (the same visual weight for a tall book and
a wide box set) does that when it shows them. Optionally, AutoMatte Ray puts every object on a square canvas instead,
scaled so that its *area*, not its bounding box, covers a fixed share of it.

![Before and after](docs/before-after.png)

*Made-up product photos (top) and what AutoMatte Ray makes of them on the square canvas (bottom), shown on a page colour.
The shadows are gone, and the three objects now carry the same visual weight. The wide one could not grow to the target
area without breaking the margin, so it is flagged for review instead of being cropped.*

Everything runs on your Mac with Apple frameworks only (Vision, Core Image, ImageIO, SwiftUI). No network, no
telemetry, no downloaded models.

## The app

- Drop one or many images on the window (or on the Dock icon). JPEG, PNG, HEIC, AVIF, WebP and anything else
  ImageIO reads.
- The background is swept away, and the result appears on a checkerboard, or on your page colour with the toolbar
  toggle. Hold the eye button to see the original.
- Drag the result out to the Finder or to another app, or press **Save** (⌘S) to write it beside the original as
  `<original>-automatte.png` (and `.jpg`, `.avif`, as chosen); a name already taken gets `-2`, `-3`, …, so nothing is
  ever written over. **Save As** (⇧⌘S, or ⌥-click Save) asks where; **Save All** saves every finished image beside its
  original. Naming the output after a six-digit SKU is for the command-line tool (`--sku`).
- **Ray gun** (the scope button in the toolbar): click a piece of background the cut left behind, and it goes, with
  a soft edge, as in the automatic cut; Option-click brings back a piece that went by mistake (the white top of a box).
  The image is cut to the object again, and ⌘Z undoes each shot. A touched-up result counts as not saved: the next
  Save writes a new file beside the first, never over it. While you aim, a loupe beside the sight shows the result four times larger.
- **Ray gun in the Finder**, as AppZapper's: ⌥⌘Z, or the scope in the menu bar, puts the gun in the pointer over every
  screen; click a picture on the Desktop or in any Finder view (Icons, List, Columns, or Gallery preview), and its background goes, with the PNG beside it (named
  `<original>-automatte.png`; nothing of yours is replaced, a name already taken gets `-2`, `-3`, …). Esc, a right click or ⌥⌘Z put
  it down. macOS asks once for the Accessibility permission, to know which file is under the gun (with the ad-hoc
  signature of a local build, it may ask again after each build). The app stays in the menu bar when its window is
  closed; quit it from there or with ⌘Q.
- **Modular instrument deck (DIN A6 · 340 × 480 pt):** toggle checkerboard vs. page colour, touch-up mode, output formats (`PNG`, `JPG`, `AVIF`), or paste directly from the clipboard (`⌘V`) from the main window. Toggle the alignment grid under **Dev › Show Grid (`⌥⌘G`)**.
- Part of the **Arsenal Ray Guns** family of native macOS micro-apps alongside [ShrinkRay](https://github.com/joseruimemory/ShrinkRay) and [ErrorGun](https://github.com/joseruimemory/ErrorGun).
- Folders can be dropped too: the images inside them join the queue. **Stop** (⌘.) drops the images still waiting.
- A badge says **Ready** or **Check**. Check means one of these happened:
  - on the square canvas, the object is too wide or too tall to reach the target area inside the minimum margin, so it
    was scaled less;
  - the colour cut and the subject detection disagree by more than 25 % of the area;
  - the object runs off the edge of the original photo;
  - no subject was found, so a shadow on the floor may have stayed.
- Under the result: its size in pixels and the scale (above 1 only on the square canvas, where a small photo is
  enlarged).
- Settings: shape (cut to the object, or the square canvas), size limit or canvas size, and for the square canvas
  the target area, minimum margin and centring; tolerances, output formats, JPEG background colour, output folder,
  page colour.

The interface is in English and European Portuguese.

## The command-line tool

```sh
automatte in1.avif in2.jpg -o out/ --size 2048 --format png,jpeg
automatte in1.avif in2.jpg -o out/ --square --area 0.42 --size 2048
automatte 81Hf37YX6ML._SL1500_.jpg.avif --sku 204512 --format jpeg --flatten FFFFFF
automatte *.avif -o out/ --json
```

| Option | Default | |
|---|---|---|
| `-o`, `--output` | current folder | output folder |
| `--size` | 2048 | longest side of the cut-out (never enlarged to it); with `--square`, side of the canvas |
| `--square` | off | the object on a square canvas, at the same visual weight, instead of cut to its edges |
| `--area` | 0.42 | with `--square`: share of the canvas covered by the object's alpha |
| `--margin` | 0.04 | with `--square`: minimum free margin on each side, as a share of the side |
| `--format` | png | any of `png`, `jpeg`, `avif`, comma separated |
| `--flatten` | FFFFFF | background colour for JPEG |
| `--bg-tolerance` | 8 | the most ΔE a pixel reached from the border may be from the background colour; the flood uses less on a clean background (3 on a pure white), following how much the background itself varies |
| `--shadow-tolerance` | 45 | how much darker than the background (L\*) a cast shadow can be (it may be slightly tinted, chroma below 10) |
| `--vision-only` | off | Apple's subject mask alone, even on a plain background (the app's AI SUBJECT engine) |
| `--centroid` | off | with `--square`: centre on the alpha centroid instead of the bounding box |
| `--sku` | | name the output after this SKU (single image only) |
| `--json` | off | machine-readable report |

Exit status: 0 when every image was written, 1 when one could not be read or written. An image that needs a look is
still written, and marked `review` in the output (and in `--json`), so scripts running under `set -e` carry on.

WebP output is not offered: ImageIO reads WebP but cannot write it, and AutoMatte has no third-party dependencies.

## How it works

**1. What is the background?** The outer two-pixel ring is sampled. If at least 95 % of it, or of three of its four
sides, is within ΔE 3 of one colour (almost always white), the background is *uniform*: an object cut by one edge of
the photo leaves the other three sides plain. Otherwise the subject mask alone is used, and if part of the border is
plain and the subject mask keeps much less than the colour does, the image is marked for review.

**2. Uniform background: a hybrid matte.**

- **Colour flood** (`M_flood`): everything the background cannot reach from the plain sides of the border, walking
  only through pixels close to the background colour: within ΔE 3 on a clean white, more on a noisy background (three
  times its spread, up to `--bg-tolerance`). A face of a colour close to white (a cream cover) is not walked into. White *inside* the object stays, because the walk never gets there, and a
  saturated band at the base of a box stays, because it is not background-coloured. This is where Vision alone
  fails: it tends to eat patterned bands at the base of box sets.
- **Shadow candidates** (`S`): pixels the flood kept that are neutral or slightly tinted (chroma below 10: studio
  shadows are often a little blue), darker than the background but not by more than the shadow tolerance, smooth,
  and connected to the background. Smooth because printed art is grainy: a grey drawing at the box's bottom edge,
  next to the shadow, has grain (how far each pixel is from the median of its neighbours), the shadow has none, so the
  shadow stops where the drawing starts (on a noisy photo the grain limit rises with the background's noise). And a big
  candidate piece with no dark part and a tint of its own (a cream cover) is a light face of the box, not a shadow: a
  cast shadow darkens towards what casts it, and on a white background it is grey.
- **Subject mask** (`M_vision`): Apple's on-device subject lifting (`VNGenerateForegroundInstanceMaskRequest`), all
  instances merged.
- **Faces**: rectangles found with high confidence (`VNDetectRectanglesRequest`), a box's front and spine. A face the
  flood mostly kept is filled in, and counts as subject: cover art that runs white into the white background at the
  box's edge (clouds, snow) stays, also when the subject lifting took a figure in the cover art for the subject.
- **Final mask** = `M_flood − (S ∩ ¬M_vision)`, plus the parts of the subject mask's confident core that touch it.
  A grey cast shadow goes, because it is neutral and Vision says it is background. A silver slipcase stays: it is
  neutral too, but Vision says it is the object. An almost-white top face, which the colour flood takes for
  background, comes back from the subject mask. If no subject is found at all, nothing is subtracted and the image is
  flagged.

**3. Edges.** For each edge pixel, the object colour F is taken from the solid pixels next to it and the background
colour B from the pixels just outside (the background, or the grey of a removed shadow). The coverage is the
projection `α = (I − B)·(F − B) / |F − B|²`, and the colour is decontaminated, `C = (I − (1 − α)·B) / α`, so there is
no white fringe when the cut-out sits on a dark page.

**4. Cropping.** The image is cropped to the alpha's bounding box. By default that is the output, at the photo's own
size, made smaller only when its longest side passes the limit (2048 px).

**Equal-area normalisation (the square canvas).** The cropped object is scaled by

```
k = √(A · N² / Σα)
```

where A is the target area (0.42), N the canvas side and Σα the object's alpha summed over the original pixels. Every
object then covers the same share of the canvas, whatever its shape: a tall book, a wide box set and a small square
volume look equally heavy next to each other. If the scaled object would not fit inside the minimum margin, k is capped
and the image is flagged. The object is centred on its bounding box (or, optionally, on its alpha centroid).

**5. Output.** PNG (RGBA, 8-bit, sRGB) or AVIF keep the transparency. JPEG is flattened onto a colour of your choice,
for pipelines that only take JPEG. Nothing is added: no synthetic shadows, reflections or perspective.

## Building

Requires macOS 14 or later and Xcode 15 or later (Swift 5.10).

```sh
swift test -c release       # the tests (seconds; a debug build takes a couple of minutes)
./Scripts/build-app.sh      # build/AutoMatte Ray.app and build/automatte, ad-hoc signed
```

`swift Scripts/make-icon.swift` redraws the icon.

With `RAYGUN_SIGN_IDENTITY` set to a Developer ID certificate, the app and the tool are signed with the hardened runtime and a secure timestamp, as notarisation requires (the same variable serves all the Ray Guns); without it they are signed ad hoc, for this Mac only. The same certificate every time keeps the Accessibility permission across builds. To share the binary, notarise it as well.

## Tests

`swift test` runs synthetic fixtures for the four hard cases: a silver box with a shadow, a saturated band that the
subject mask misses, an almost-white top face, and a wide multi-piece object. The subject mask is injected, so these
tests do not depend on what Vision makes of a drawing. Each test checks that:

- the four corners are transparent;
- the area is on target ±0.5 %, unless the scale was capped;
- there is no halo: the mean luminance of the soft edge is within 10 % of the solid pixels next to it;
- the specific feature survives.

There are also tests on four real product photos (a silver slipcase, a tall deluxe edition, a box set with a patterned
band, and a three-piece set with a floor shadow), with the real Vision mask. Those photos belong to their publishers
and are not in this repository. Put them in `Samples/` (or point `AUTOMATTE_SAMPLES` at a folder) to run them;
otherwise they are skipped.

## License

MIT. See [LICENSE](LICENSE).
