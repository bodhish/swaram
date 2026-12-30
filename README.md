# Swaram · സ്വരം

Swaram is a private speech recorder for iPhone. Tap the orange microphone to record. Tap **Finish** to keep the audio and start a Malayalam transcript. English phrases stay in English when recognized. There is no translation step.

![Swaram’s home, recording and transcript views rendered from the SwiftUI source on macOS](Docs/Swaram.png)

The middle view shows live decoder text from the sample with a simulated timer and meter. The transcript and playback waveform come from a short test recording that combines a [Google FLEURS Malayalam sample](https://huggingface.co/datasets/google/fleurs/tree/70bb2e84b976b7e960aa89f1c648e09c59f894dd) (ml_in test, 10013487754489332324.wav, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), Conneau et al.) with two synthetic English phrases. There are no preloaded speeches in the app.

## Install on iPhone

[Follow the iPhone and TestFlight guide](Docs/iPhone.md) for step-by-step setup, private family invitations and a short first-recording checklist in English and Malayalam.

1. Open **Swaram.xcodeproj** in Xcode 26 or newer on a Mac. Let Xcode fetch the pinned Swift package on the first build. The speech model is included.
2. Select the **Swaram** target and your development team under **Signing & Capabilities**. Change the bundle identifier if your team needs a different one.
3. Connect an iPhone running iOS 17 or newer. Select it as the destination and press **Run**. Follow Apple's pairing and Developer Mode prompts if they appear.
4. Grant microphone access on the first recording. Choose **Settings → App language → മലയാളം** for Malayalam controls.

This is a source project for local signing. TestFlight or App Store distribution requires a separate signed release.

## Using Swaram

- **Record** starts a new speech. The timer and live level meter confirm the microphone is capturing sound. Pause and resume within the same recording. If an interruption ends capture, check the saved audio and start a new recording to continue.
- **Background recording** is on by default. Start recording with the app open. You can then lock the iPhone or open another app. To pause automatically when leaving Swaram, turn this off in Settings. Resume manually after returning. Force-quitting stops capture. Phone calls, alarms or another app taking the audio session may end the recording. Swaram keeps the audio captured up to that point. See [Apple’s background recording guidance](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/record).
- **Live transcript** shows the most recent words while Swaram is active. The wording may change as you speak. Live text uses the local Malayalam model and pauses when the app is inactive. On return it picks up near the current sentence. Turn it off in Settings to record without displaying words.
- **Finish** saves the file and queues a fresh on-device pass over the entire speech, including time spent in the background. Keep the app open for the fastest result. iOS may suspend processing when the app is in the background. Unfinished jobs restart after relaunch.
- **Import audio** copies an existing file into the library. With speeches in the library, use the arrow pointing into a tray. Search matches titles, import names, summaries and transcript text.
- **Summary** shows a key passage after transcription. Tap **Full summary** to see more when available. Tap any excerpt to play from the start of the paragraph containing it. Older speeches get their summary when you open them.
- **Read** opens the full transcript with adjustable text, day, sepia and night themes. Tap a paragraph to listen. Scroll away to read at your own pace, then use **Follow playback** to return to the current paragraph. Swaram saves your place when you leave the reader.
- **Listen** by tapping a timestamp, dragging across the waveform or using the 15-second buttons. Tap the speed to cycle from 1× through 1.25×, 1.5×, 2× and 0.75×.
- **Edit** a paragraph using its pencil. Swaram updates the summary after corrections. Tap the title to rename a speech. Your title stays in place until you change it or select **Use suggested title** from the menu. The share button exports audio, the complete transcript or a separate summary.
- **Back up important speeches** with Share → Save to Files. Deleting a speech removes both audio and text. Removing the iPhone app can remove its local library.

## Reading and summaries

![A summary and the daylight and night Reader views, rendered on Mac using an illustrative Malayalam story and a simulated waveform](Docs/Reading.png)

The Malayalam summary quotes up to four sentences from across the transcript. Swaram ranks sentences using recurring words, topic variety and time between passages. It selects a title from the original words. Very short clips or greetings can have too little material to summarize. These suggestions inherit recognition errors. Review the audio before quoting a speech.

For English, builds made with the iOS 26 SDK or later can also use [Apple’s on-device model](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) on an eligible device. It receives only selected text. The app falls back to extracts when the model is unavailable or its output fails validation. Both paths run locally. The transcript and original recording stay separate from the summary.

## Audio and recognition

Swaram writes mono 16 kHz, 16-bit PCM in CAF directly into Application Support under `Swaram/Speeches/<UUID>/`, about 115 MB per hour. Each speech has a separate JSON file containing its title, timestamps, text, waveform and job state. When available storage drops below roughly three hours of audio, the app displays an estimate of remaining minutes. A four-hour speech needs about 461 MB plus headroom. Original recordings remain intact when transcripts fail or change. At launch, the library looks for readable recordings that have lost their metadata. Recovery after a crash or sudden power loss is best effort.

Sharing a new recording makes a temporary compressed M4A. Imported audio retains its original format. No app account, server, API key or in-app model download is needed. Swaram does not upload recordings. System backups and user-initiated exports are separate from the app.

[Telegram TinyASR](https://github.com/dkaraush/tinyasr) runs through [TinyASRSwift 0.3.0](https://github.com/cayde-6/TinyASRSwift/tree/v0.3.0). It reads audio in bounded chunks, uses the `ml` language setting and groups timestamped words into readable passages. Some short English phrases may be skipped in Malayalam context. Swaram checks short gaps with speech-like energy for English phrases, accepting only close agreement between two decodes and keeping the first pass's words. Names, numbers, noisy rooms and switches between languages may still need review against the audio.

The uncompressed [South Indian language pack and Silero VAD](https://huggingface.co/TelegramMessenger/TinyASR/tree/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models) are in `App/Resources`. See [third-party notices](App/Resources/Notices.txt), [Rust notices](App/Resources/RustNotices.html) and [artwork credits](Docs/Artwork.md).

### Long recordings

The [iOS recording session](App/Audio/SpeechAudio.swift) has no app-imposed time limit. A read-only [preview worker](App/Library/LiveTranscript.swift) follows newly written PCM on a separate actor. A slow preview may skip old frames to stay current. The recorder never depends on this worker. On lock or app switch, the worker stops, drops its model and keeps only its position in the file. Live latency depends on how quickly the recorder makes samples available and how quickly the device can decode them. Background mode keeps the recording going, with no guarantee of transcription while locked.

## Local checks and Mac preview

Run these commands from the repository root with Apple command-line tools. The first run fetches the pinned TinyASRSwift repository into the ignored build directory.

```sh
./Scripts/check.sh
./Scripts/preview.sh
open .build/Swaram.app
```

The checks validate model hashes, parse project metadata, type-check the UI on macOS and Mac Catalyst, and exercise interrupted audio recovery, playback state, export, recognition, silence, cancellation, queueing, library persistence, deletion, recorded-file tailing across six simulated hours, caption updates, background transitions and resumption. Summary tests cover multilingual excerpts, a 2,400-paragraph timeline, legacy archives, edits, saved titles and export. To also test real recognition, pass a 10–30 second 16 kHz mono PCM Malayalam CAF recording starting with speech as the first argument to `Scripts/check.sh`. Test audio never ships in the app.

The Mac preview builds the same SwiftUI, audio and recognition code locally, with a native save panel for exports. Its library is separate from the iPhone library. It is signed locally for this Mac.

## Before recording an important speech

Test the signed build on the intended iPhone. Verify microphone permission, recording with the screen locked, pausing, resuming, interruptions, speaker playback, export and an offline transcript. Check a few minutes of the actual speaker in the venue. The Mac tests cannot verify the iPhone audio session or the acoustics of the room.

## Publisher resources

[App Store checklist](Docs/AppStore.md) · [Privacy policy](site/privacy/index.html) · [Support](site/index.html)

## License

Swaram’s own code is licensed under the [MIT License](LICENSE). The bundled TinyASR language pack and TinyASRSwift use Apache-2.0. Silero VAD uses MIT. The unmodified, decompressed models and third-party components retain their original terms. See the [notices](App/Resources/Notices.txt), [Rust credits](App/Resources/RustNotices.html), and [artwork notes](Docs/Artwork.md).
