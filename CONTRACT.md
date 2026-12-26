# Ray Guns contract

Shared by the 13 macOS Ray Guns (AutoMatte Ray, Bit, Clean, Crochet, Crop, Error, Lens, Lenti, Mini, Mono, Shrink, Social and Text Ray) and Raybox (iOS, iPadOS and Mac Catalyst), which bundles the same 13 guns. The rule is that they are equal in features and corrections: a fix or a feature in one reaches the others, and only the look may differ. Every repo carries an identical copy of this file. To change it, change all 14 copies the same way.

## What all 14 share

1. **Arm, then fire.** Opening, dropping, pasting or *Open With* loads the original and arms the gun: a click, and the LED turns amber. Changing a mode, preset or setting only re-arms it, with a click. Only the trigger fires: the ZAP button or ⌘↩, plus the Desktop gun in the apps that have one. Every shot starts from the original, never from the previous result. One exception: when a result already exists, a spatial drag re-renders silently, with no click and no ZAP, and the chamber stays spent. This applies to Crop (the photo inside the crop), Mini (the focal line) and Lenti (the tilt). The trigger pulled during that re-render dry-fires. In Crop, a drag after a setting change that hasn't been fired yet only moves the framing, and the gun stays armed.
2. **DESCARREGADA (EMPTY 0/1).** The single-shot guns are AutoMatte, Bit, Clean, Crochet, Crop, Lenti, Mini, Shrink, Social and Text. Each spends its charge on a ZAP. The trigger then reads «0/1 DESCARREGADA» («0/1 EMPTY»), and pulling it plays a dry-fire click without firing again. The gun re-arms when a setting changes, another image is loaded, or Undo/Redo brings back a state that still needs its ZAP. The generative guns (Error, Lens and Mono) draw a new seed on every ZAP and never run empty.
3. **Saving.** ⌘S saves next to the original under the naming pattern, never over an existing file; after that, ⌘S shows the file in Finder. An image with no folder of its own (pasted) goes to Save As instead. ⇧⌘S (Save As) opens in the original's folder with the proposed name. Raybox has a single Save dialog because of the sandbox, and opens it in the original's folder when the system allows.
4. **File names.** The pattern is `<original>-<gun tag>[-<settings>].<ext>`. On a name collision a number is added (`-2`, `-3`, …); some guns add a timestamp instead. The original is never replaced, and file names are never translated.
5. **Undo and Redo.** 15 levels, ⌘Z and ⇧⌘Z, for the image in the chamber. A dry fire leaves no step.
6. **Sound («05 Seco»).**
   - A 60 ms detent click (700 Hz × pitch) when the gun is armed or a setting changes.
   - A 0.44 s ZAP with a 112 ms echo at the start of every shot.
   - A 32 ms dry-fire click on an empty chamber.
   
   The mute switch is remembered. The synthesis is the same on both platforms; Raybox adds haptics.
7. **Shortcuts.**
   - ⌘O open, ⌘V paste an image, ⌘C copy the result.
   - ⌘S save, ⇧⌘S Save As.
   - ⌘⌫ clear the chamber.
   - ⌘Z undo, ⇧⌘Z redo.
   - ⌘↩ ZAP.
   - Images can also be dropped on the window or opened from Finder with *Open With*.
   - Space switches to the original and back, in all 14. It never fires: ⌘↩ does.
8. **Languages.**
   - PT-PT, in the spelling from before the 1990 agreement, and English.
   - Any other language falls back to English, and `pt` gets the PT-PT text.
   - The 12 apps that were Portuguese-only use a String Catalog whose keys are the PT-PT text; AutoMatte uses `.strings` files with English keys; Raybox uses a String Catalog with semantic keys.
9. **Text Ray's line joining.** When prose lines are joined, a hyphen at the end of a line is a soft break in two cases:
   - before a lower-case letter («infor-» + «mação» → «informação»);
   - when both sides are in capitals («INFOR-» + «MAÇÃO» → «INFORMAÇÃO»).
   
   Before a capitalised word, a digit or a symbol, the hyphen stays («Jean-Paul», «2026-12»). A hyphen repeated at the start of the next line counts once («disse-» + «-me» → «disse-me»).
   
   Known limit: a real hyphenated compound split at its hyphen loses it («guarda-» + «chuva» → «guardachuva»).

## Documented differences

- **Window and glass.** The 13 keep a small fixed window, 340 × 480 pt (DIN A6 portrait), with no Liquid Glass. Raybox has an A6 minimum, stretches to 1200 × 1400 on the Mac, and uses Liquid Glass.
- **Memory caps.** On iPhone and iPad, Raybox caps input and working sizes where memory demands it, for example Mono at 1500 px against 2400 on the Mac. Each engine states its ceiling and the reason. The Mac apps work at the Mac sizes.
- **DESCARREGADA label.** Raybox writes «DESCARREGADA · AFINA OU + RAIO» on its wide trigger. The 140 pt trigger of the Mac apps shows «0/1 DESCARREGADA» and puts the hint in its tooltip; the Mac apps have no chain («+ RAIO»).
- **Raybox only.** The chain of guns, purchases, the Photos library, the share sheet, and the Lenti gyroscope.
- **macOS only.**
  - The Desktop gun, in AutoMatte, Clean, Crochet, Crop, Error, Lens, Lenti, Mono and Shrink.
  - Batches and Finder integration.
  - Shrink's manual sizes, kept EXIF and anti-bloat.
  - Clean's AVIF and kept EXIF and dates.
  - Lens's 2200 px and its Projection grid.
  - AutoMatte's square canvas, JPEG and AVIF output, and native size.
  - AutoMatte crops to the object again after an erase (brush or click gun), so its output stays cut to the object's edges. Raybox keeps the frame it cut.
  - Error Ray's own shot sound. The user can swap the synthesised ZAP for an audio file (.wav, .aiff or .mp3); the choice is remembered.
  - Shrink's Auto-Zap on load. It is an opt-in in the Potência menu, off by default; when on, loading photos fires at once. It is the only exception to §1.
  - Shrink has no Space action. Its chamber is a list of the original photos, with no result view to switch to. A plain Space is swallowed and never reaches the focused button.
  - Shrink's file names. Saving from the window keeps the original's name with the new extension (`foto.jpg`, then `foto-2.jpg`), with no gun tag. The Desktop gun saves next to the original as `foto_<power>.jpg` (`foto_micro.jpg`), or with the custom size tag (`foto_fit_1760x780.jpg`), adding `-2`, `-3` on collision.
  
  Raybox has Shrink PNG and Clean size presets that the Mac apps don't. These are platform choices, not drift.
- **Lenti FINE.** Raybox uses 64 ribs against 72 on the Mac, because 72 moirés on Raybox's 540 px live strip. On Mac Catalyst the static frame is 2400 px and the GIF 880 px, as on the Mac, but the live strip is the same, so FINE stays at 64.
- **File names in Raybox.** Raybox names its files as each Mac app does (`foto-lenticular-fine`, `foto_err_1A2B`, `foto-crochet-grelha-64pts-5c`). Shrink uses the Mac's Desktop-gun form, `foto_<power>`. A two-photo Error or Lenti shot is named after photo A only, because Raybox doesn't know photo B's file name. A photo with no file of its own (a Photos pick, a sample) is named `raybox`.
- **Crop PERSONALIZADO.** Raybox fits the whole photo inside W × H without cutting, the Mac's default (`fit-WxH`). The Mac's switch to crop to the exact size isn't in Raybox.
- **Clean memory in Raybox.** The file keeps the real size. The image kept in the chamber and in the Undo history is capped at 3200 px on every platform, Mac Catalyst included, and the Undo levels hold at most 160 MB of files: past that the oldest levels go, keeping at least two.
- **Sizes on Mac Catalyst.** Mono 2400, Error 2200, Mini 2200, Lenti 2400 and 880, and Crop up to 3200 px of input are the Mac sizes. Bit stages through 2400 on every platform. AutoMatte works at 1600 everywhere in Raybox; its native size is macOS only.
- **Crochet recipe.** Raybox writes the recipe in both modes; the Mac writes it with the chart only. This difference waits for Rui's decision.
- **Keyboard on iPhone.** An iPhone has no menu bar, so ⌘↩ isn't available there; the trigger is on screen. ⌘S, ⌘Z and ⌘C exist on iPad and Mac only.
- **Lens fringe.** The 0.96/1.04 chromatic fringe exists only in Raybox. This difference waits for Rui's decision.
