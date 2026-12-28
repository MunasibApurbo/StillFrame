<p align="center"><img src="assets/icon.png" width="72" alt=""></p>
<h1 align="center">Still Frame</h1>

[**Download the 2.1 preview**](https://github.com/MunasibApurbo/StillFrame/releases/download/v2.1-preview.216/StillFrame-2.1.dmg) · Apple silicon · macOS 26 or later

This build hasn’t been notarized by Apple. [macOS may block it from opening.](https://support.apple.com/en-us/102445)

Capture a window or record your screen, then edit it right on your Mac.

### Screenshots

Press <kbd>⇧ ⌘ 9</kbd> and pick a window or drag to select an area. Add an arrow, highlight a detail or blur something private.

![Still Frame’s markup tools with an arrow pointing to a monitor in the video](assets/markup.png)

### Screen recording

Press <kbd>⌃ ⇧ R</kbd> to start and again to stop. In the editor, trim the clip, zoom in on a detail or change the frame before exporting.

![Still Frame’s recording editor showing the frame at 2:23 and an example zoom timeline](assets/recording.png)

Both examples use a still from [*Can You Trust MKBHD?* by Marques Brownlee at 2:23](https://www.youtube.com/watch?v=KTDJiVpSDTI&t=143s).

[Setup, privacy and uninstall](HELP.md) · [Releases](https://github.com/MunasibApurbo/StillFrame/releases) · [Report a bug](https://github.com/MunasibApurbo/StillFrame/issues/new/choose)

### Build from source

On an Apple silicon Mac with macOS 26 or later and Xcode 26 or later, run these commands in the repo.

```sh
swift test
bash Scripts/build.sh
open "build/Still Frame.app"
```

The shared interface package lives in `Packages/MunasibSuiteUI`. To test it separately, run `swift test --package-path Packages/MunasibSuiteUI`.

The [shared UI package](Packages/MunasibSuiteUI/LICENSE) uses MIT. The Still Frame app license is pending. The video frame in the screenshots belongs to its original creator.
