# Stowaway in detail

The [README](../README.md) is the short version. This page holds the detail: what each setting does, how each part works, and how to test the summary code on a Mac.

The app is called Stowaway on the phone; the Xcode project and target keep the working name ExpoScribe. Xcode 16 builds everything except summaries by Apple Intelligence, which need Xcode 26.

## Recording files

Files are also in the Files app under On My iPhone > Stowaway > Sessions, one folder per session:

| File | Contents |
| --- | --- |
| `transcript.txt` | One line per sentence, with the wall-clock time it was spoken. Written and synced as each sentence finishes. |
| `transcript.jsonl` | The same lines as JSON, with offsets into the session and the language. |
| `audio_HH-mm-ss.m4a` | The recording in 5-minute segments (AAC, 16 kHz mono, about 14 MB per hour), named by the time each starts. |

Each session folder also gets a `debug.log` (microphone format, audio level and recognizer backlog every 5 seconds, battery level every 5 minutes) and `debug_raw.caf` (the first 15 seconds of unconverted microphone audio).

Sentence mode uses TinyASR's file API fed live (one full-context decode per sentence, at most 20 s per piece), which is far cheaper than its streaming session and bounded in memory. Word-by-word mode uses the streaming session with its low-CPU setting.

## Settings

| Setting | Behaviour |
| --- | --- |
| Listen for | Tick up to four of 26 languages (default: English, Hindi and Hinglish). Every ticked language's recognizer transcribes everything, and where their sentences overlap the one that understood most is kept, so nothing has to be chosen while recording. A sentence shows in grey at once and settles within about a minute. Fewer languages use less processor time. |
| Battery saver | Automatic (default), Always or Off. In battery saver the audio is only saved while recording; the transcript is written by itself when the recording ends (under 20% battery it waits for the charger, or for the button on the recording's page). Automatic turns it on in Low Power Mode or under 20% battery, also in the middle of a recording. |
| Live Transcription | Words appear at once while the app is on screen. It costs several times the processor time and, with several languages on, picks one recognizer every 6 seconds, which catches less. It pauses when the phone is locked. |
| Appearance | Same as the phone, light or dark. |

A recording's share menu also has **Transcribe again**, which redoes its transcript from the saved audio with the current settings.

## Languages and mixed speech

- **One language per pass.** TinyASR recognises in exactly one language at a time and never guesses it (`vendor/tinyasr/include/tinyasr.h`). The app runs every ticked language's model over the same audio and keeps the better rendering of each sentence.
- **Mixing with English works.** Each language's model writes its own script plus English, so the Hindi model writes "मुझे कल का meeting ... client available नहीं है" in both scripts. Two non-English languages in one sentence (Hindi and Chinese) cannot be mixed.
- **26 languages from ten model files.** The files are bundled (`Models/`, about 400 MB). Settings lists the languages they cover: the world's most spoken ones and the Indian languages TinyASR has.
- **Up to four at once** (`LanguageChoice.most`), because each is a model running over the same audio.
- **Same script, different language.** Between languages written alike (English and Spanish, Hindi and Marathi) the amount written says little, so tinylid hears the sentence and weights the candidates (`judge` in `TranscriptionEngine`).
- **More languages.** TinyASR has 40 model files for 75 languages (1.3 GB in all). A model file placed in Application Support › `LanguageModels` is found too, which is where files fetched on demand would go.

## Who is speaking

After a recording ends (and before its summary is written) the app tells its voices apart on the phone, with FluidAudio's offline pipeline and models bundled in the app (`SpeakerModels/`, 21 MB). The result is `speakers.json` in the recording's folder: stretches of time per voice and one fingerprint per voice. Lines in the transcript, the export and the text given to the summary model then carry a speaker.

To teach it the owner's voice, hold a line in a transcript and choose **This is me**: that voice's fingerprint is kept (Application Support, `voice.json`, up to six samples) and every recording's matching voice is shown as "Me". A voice can also be given a name for one recording. Settings › Who is speaking shows and forgets the owner's voice.

On the trade-show test hour it separated the owner from everyone else (about four in five checkable lines right) and could not tell the stand staff from one another; a line that holds two speakers gets the one who spoke longer.

## Summaries

Each recording has two views, **Summary** and **Transcript**. The summary (a title, a few sentences, key points and to-dos) is written on the phone by a language model run with llama.cpp, from the transcript; nothing leaves the phone. Everything a finished recording lacks is done by itself while the app is on screen, in this order: the transcript (after battery saver), who spoke, then the summary. Opening a recording that lacks one starts it too. A card with the app's wave-into-lines animation (`WaveToLines` in `Theme.swift`) shows which step is running and how far it is, and the summary appears as it is written. The model takes the phone's graphics processor, so the app has to stay open while it runs.

Which model does the work is decided in `OnDeviceModels`: the downloaded model file (Gemma 4, run with llama.cpp) when it is on the phone, because its summaries are the better ones; otherwise, or when that one fails, the model built into iOS 26 (`AppleModel`, Foundation Models) when the phone has Apple Intelligence switched on, with nothing to download. The built-in model reads 4,096 tokens at a time, does not support Hindi or any other Indian language, and invents to-dos; it is made to fill in fixed fields part by part (`StructuredSummaryModel`), which keeps its summaries in shape but not always right. The built-in model is compiled in only with the iOS 26 SDK (Xcode 26); built with Xcode 16 the app has the model file alone.

## Ask

**Ask** on the home screen puts a question to every recording, and **Ask** on a recording to that one (`Asker`, `AskEngine`). The model is shown the whole transcript when it fits; otherwise what each recording was about (its summary) and the lines that share words with the question, with their neighbours. The answer names the recording and the time, and the lines it most likely came from are listed under it. `Tests/ask/main.swift` runs the same code on the Mac (`asktest ask <model.gguf> <contextTokens> "<question>" <transcript.txt> ...`).

The model is a `.gguf` file the app fetches once (Settings › Summaries; `SummaryWriter.modelLink`), or one copied by hand into the app's `Documents/Models` folder, which wins. A transcript longer than the model's 8,192-token window is read in parts and the notes on the parts are summarised. `Documents/summary.log` records timing and free memory for each run. If the app is killed while a summary is being written, summaries stop being written by themselves until one asked for by hand succeeds.

The recording's title in the list is the one typed by hand (swipe or long-press the row, or the share menu), else the summary's, else "Afternoon recording" and the like.

## Installing: why the script works the way it does

The script signs with Xcode's automatic signing and installs with `ideviceinstaller` (`brew install xcodegen ideviceinstaller`). It does not use Xcode's Run button or `devicectl`, because both need Xcode's developer disk image mounted on the phone and Xcode 16.0's image has no variant for an iPhone 17. Xcode's iOS platform component (Xcode > Settings > Components) has to be installed once, so that Xcode sees the phone and registers it with the team.

## Testing summaries on the Mac

`Vendor/llama/ios-arm64/llama.framework` is the device slice of llama.cpp's release `llama-b13815-xcframework.zip`; that release has no simulator slice, so simulator builds leave summaries out. The same code runs on the Mac against the release's macOS slice:

```sh
F=/path/to/llama.xcframework/macos-arm64_x86_64
swiftc -O -F $F -framework llama -Xlinker -rpath -Xlinker $F Sources/Core/Summarizer.swift Sources/Core/AppleModel.swift Tests/summary/main.swift -o /tmp/summarytest
/tmp/summarytest model.gguf transcript.txt 8192 gpu
```
