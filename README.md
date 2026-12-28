<div align="center">
<img src="app-icon.png" width="80" alt="">
<h1>Still Frame</h1>
<p>For the two things I keep saying on my Mac.</p>
</div>

| “Here, let me show you.” | “Wait, it only happens when I click.” |
| :---: | :---: |
| [![Screenshot mode with an area selected](screenshots/capture.png)](screenshots/capture.png) | [![Screen Record mode with microphone and camera controls](screenshots/record.png)](screenshots/record.png) |
| <kbd>⇧ ⌘ 9</kbd> Screenshot | <kbd>⌃ ⇧ R</kbd> Screen recording |

Hover over a window and click, or drag around just the bit you need. Changed your mind? Hit <kbd>Esc</kbd>. To stop a recording, press <kbd>⌃ ⇧ R</kbd> again.

## A few little things I like

- **Scroll** captures a long page in one image. Goodbye, part 1 of 7.
- **OCR** copies text from places that won't let you select it.
- **Spotlight** dims everything around the bit you're pointing at.
- **History** can stitch several screenshots together. Sometimes there really are seven.

## Can I try it?

I'm getting the first [GitHub download](https://github.com/MunasibApurbo/Still-Frame/releases) ready for Apple silicon Macs running macOS 26 or later.

<details>
<summary>Where do my screenshots go?</summary>

Quick Save puts them in `~/Pictures/Stillframe` by default. Change that in **Settings → Export**. Removing a History entry leaves the file on disk.

Captures stay local by default. Making a temporary link uploads a copy to Litterbox or your configured service. Visual search uses Litterbox and Google Lens. Opening an image in Photopea shares it with an external editor. Skip these options for private captures.

</details>

<details>
<summary>First launch and permissions</summary>

Open the DMG, drag Still Frame to Applications and launch it from there. Allow screen recording in **System Settings → Privacy & Security**. Reopen the app if macOS asks. Camera and microphone access are optional.

To uninstall, quit Still Frame and move it to the Trash. Your saved captures stay put.

</details>

[Found a bug?](https://github.com/MunasibApurbo/Still-Frame/issues/new/choose) Tell me what you clicked and what happened. Issues are public, so please leave out private screenshots.
