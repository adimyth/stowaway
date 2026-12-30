# Stowaway

An iPhone app that records the microphone all day, with the screen locked, and turns each recording into a transcript, speaker labels, a summary and to-dos, all on the phone. Speech recognition is [TinyASR](https://github.com/dkaraush/tinyasr) (Telegram's on-device speech recognition, Apache 2.0). There is no account and no server: nothing leaves the device. See [PRIVACY.md](PRIVACY.md).

The app is called Stowaway on the phone; the Xcode project and target keep the working name ExpoScribe.

Please tell people before you record them. In many places recording a conversation without everyone's agreement is against the law; the app says so once before the first recording.

## Install

There is no App Store build yet, so the app is built from this repository on a Mac with Xcode (Xcode 26 for summaries by Apple Intelligence; Xcode 16 builds everything else).

One-time setup:

1. `brew install xcodegen ideviceinstaller`
2. `scripts/fetch_models.sh` downloads the speech models from Telegram's repository into `Models/` (about 400 MB; they are not kept in this repository).
3. `cp Local.xcconfig.example Local.xcconfig` and put in your Apple team id and a bundle identifier of your own.
4. On the Mac: Xcode > Settings > Accounts > **+** > sign in with an Apple Account (a free one works).
5. On the iPhone: connect by cable, unlock, tap Trust. Then Settings > Privacy & Security > Developer Mode > on (the phone restarts).

Then:

```bash
scripts/install.sh
```

The first time, on the iPhone: Settings > General > VPN & Device Management > trust the developer. With a free Apple Account the app stops opening after 7 days; run the script again to renew it.

The script signs with Xcode's automatic signing and installs with `ideviceinstaller` (`brew install xcodegen ideviceinstaller`). It does not use Xcode's Run button or `devicectl`, because both need Xcode's developer disk image mounted on the phone and Xcode 16.0's image has no variant for an iPhone 17. Xcode's iOS platform component (Xcode > Settings > Components) has to be installed once, so that Xcode sees the phone and registers it with the team.

## Use

1. Tap the record button, allow the microphone and notifications.
2. Lock the phone or switch apps. Recording and transcription keep running; iOS shows its orange microphone indicator.
3. Tap **Stop** at the end. The recording opens: its transcript, and a player for its audio (tap a sentence to hear it).

The home screen lists every recording by day; **Ask** answers questions about what was said in them. From a recording, the share button sends the transcript (with the summary on top when there is one) as PDF or plain text, or the audio with it.

Files are also in the Files app under On My iPhone > Stowaway > Sessions, one folder per session:

| File | Contents |
| --- | --- |
| `transcript.txt` | One line per sentence, with the wall-clock time it was spoken. Written and synced as each sentence finishes. |
| `transcript.jsonl` | The same lines as JSON, with offsets into the session and the language. |
| `audio_HH-mm-ss.m4a` | The recording in 5-minute segments (AAC, 16 kHz mono, about 14 MB per hour), named by the time each starts. |

### Settings

| Setting | Behaviour |
| --- | --- |
| Listen for | Tick up to four of 26 languages (default: English, Hindi and Hinglish). Every ticked language's recognizer transcribes everything, and where their sentences overlap the one that understood most is kept, so nothing has to be chosen while recording. A sentence shows in grey at once and settles within about a minute. Fewer languages use less processor time. |
| Battery saver | Automatic (default), Always or Off. In battery saver the audio is only saved while recording; the transcript is written by itself when the recording ends (under 20% battery it waits for the charger, or for the button on the recording's page). Automatic turns it on in Low Power Mode or under 20% battery, also in the middle of a recording. |
| Live Transcription | Words appear at once while the app is on screen. It costs several times the processor time and, with several languages on, picks one recognizer every 6 seconds, which catches less. It pauses when the phone is locked. |
| Appearance | Same as the phone, light or dark. |

A recording's share menu also has **Transcribe again**, which redoes its transcript from the saved audio with the current settings.

### Languages and mixed speech

TinyASR (version 10) recognises in exactly one language per recognition and never guesses it (`vendor/tinyasr/include/tinyasr.h`); the app runs every ticked language's model over the same audio and keeps the better rendering of each sentence. Mixing inside a sentence still works for a language with English, because each language's output vocabulary holds its own tokens plus English: the Hindi recogniser writes "मुझे कल का meeting ... client available नहीं है" in both scripts. Two non-English languages in one sentence (Hindi and Chinese) cannot be mixed. Ten model files are bundled (`Models/`, about 400 MB) and Settings lists 26 languages from them: the most spoken languages of the world (English, Mandarin, Hindi, Spanish, Arabic, French, Bengali, Portuguese, Indonesian, Urdu, Russian, German, Japanese) and the Indian languages TinyASR has (Marathi, Telugu, Tamil, Gujarati, Kannada, Malayalam, Punjabi, Odia, Assamese), plus Sinhala, Italian, Ukrainian and Malay, which come in the same files. Up to four can be on at once (`LanguageChoice.most`): each is a model running over the same audio. Between languages written in the same script (English and Spanish, Hindi and Marathi) the amount written says little, so tinylid hears the sentence and weights the candidates (`judge` in `TranscriptionEngine`). TinyASR has 40 model files for 75 languages (`vendor/tinyasr/models`, 1.3 GB in all); a model file placed in Application Support › `LanguageModels` is found too, which is where files fetched on demand would go.

### Who is speaking

After a recording ends (and before its summary is written) the app tells its voices apart on the phone, with FluidAudio's offline pipeline and models bundled in the app (`SpeakerModels/`, 21 MB). The result is `speakers.json` in the recording's folder: stretches of time per voice and one fingerprint per voice. Lines in the transcript, the export and the text given to the summary model then carry a speaker.

To teach it the owner's voice, hold a line in a transcript and choose **This is me**: that voice's fingerprint is kept (Application Support, `voice.json`, up to six samples) and every recording's matching voice is shown as "Me". A voice can also be given a name for one recording. Settings › Who is speaking shows and forgets the owner's voice.

On the trade-show test hour it separated the owner from everyone else (about four in five checkable lines right) and could not tell the stand staff from one another; a line that holds two speakers gets the one who spoke longer.

### Summaries

Each recording has two views, **Summary** and **Transcript**. The summary (a title, a few sentences, key points and to-dos) is written on the phone by a language model run with llama.cpp, from the transcript; nothing leaves the phone. Everything a finished recording lacks is done by itself while the app is on screen, in this order: the transcript (after battery saver), who spoke, then the summary. Opening a recording that lacks one starts it too. A card with the app's wave-into-lines animation (`WaveToLines` in `Theme.swift`) shows which step is running and how far it is, and the summary appears as it is written. The model takes the phone's graphics processor, so the app has to stay open while it runs.

Which model does the work is decided in `OnDeviceModels`: the downloaded model file (Gemma 4, run with llama.cpp) when it is on the phone, because its summaries are the better ones; otherwise, or when that one fails, the model built into iOS 26 (`AppleModel`, Foundation Models) when the phone has Apple Intelligence switched on, with nothing to download. The built-in model reads 4,096 tokens at a time, does not support Hindi or any other Indian language, and invents to-dos; it is made to fill in fixed fields part by part (`StructuredSummaryModel`), which keeps its summaries in shape but not always right. The built-in model is compiled in only with the iOS 26 SDK (Xcode 26); built with Xcode 16 the app has the model file alone.

### Ask

**Ask** on the home screen puts a question to every recording, and **Ask** on a recording to that one (`Asker`, `AskEngine`). The model is shown the whole transcript when it fits; otherwise what each recording was about (its summary) and the lines that share words with the question, with their neighbours. The answer names the recording and the time, and the lines it most likely came from are listed under it. `Tests/ask/main.swift` runs the same code on the Mac (`asktest ask <model.gguf> <contextTokens> "<question>" <transcript.txt> ...`).

The model is a `.gguf` file the app fetches once (Settings › Summaries; `SummaryWriter.modelLink`), or one copied by hand into the app's `Documents/Models` folder, which wins. A transcript longer than the model's 8,192-token window is read in parts and the notes on the parts are summarised. `Documents/summary.log` records timing and free memory for each run. If the app is killed while a summary is being written, summaries stop being written by themselves until one asked for by hand succeeds.

The recording's title in the list is the one typed by hand (swipe or long-press the row, or the share menu), else the summary's, else "Afternoon recording" and the like.

## What to expect

- **Quiet or distant speech is skipped.** The recognizer only decodes what its voice detector judges to be speech. On an hour recorded while walking a trade-show floor, about 14 minutes got text; the rest was crowd, distance or silence. The audio is all there to listen to.
- **Accuracy in a noisy hall is limited.** TinyASR is a 35 MB model; Telegram's own figures put it at 27.7% word error rate on meeting audio. Hold the phone close to the speaker when it matters. The audio is always saved, so anything important can be transcribed again later with a larger model.
- **An answered phone call pauses recording.** iOS gives the microphone to the call. The app restarts by itself when the call ends, and notifies you after 3 minutes if it has not. A call that only rings does not interrupt it.
- **Recording video in the Camera app also takes the microphone.** Same recovery as a call.
- **Force-quitting the app (swiping it away) stops it.** So does running out of battery; the transcript up to the last sentence and all closed audio segments survive.
- **Battery.** Expect a noticeable drain over a full day; carry a power bank.

## Roadmap

Stowaway is built one milestone at a time, in this order. Each milestone ends in something you can use, and has a test that says when it is finished.

| # | Milestone | What you get | Finished when | Status |
| --- | --- | --- | --- | --- |
| 1 | **First showing** | The app as it is today: record with the phone locked, a transcript in up to four of 26 languages, speakers told apart, a summary with key points and to-dos, Ask, and export to PDF and text. Source public, with a demo video. | A real conversation goes from one tap to a summary on the release build, and the repository is public. | In progress |
| 2 | **Install from a link** | A TestFlight build, so trying it no longer needs a Mac and Xcode. | Someone without a Mac installs it and records. | Next |
| 3 | **Speakers in a recording** | Everyone who spoke listed on the recording's page, and renamed with one tap. Today the voices are told apart and naming is behind a long press. | Speaker labels are checked against a real meeting and the names read correctly in the transcript, the summary and the export. | Partly built |
| 4 | **People across recordings** | Name someone once and later recordings label them by themselves. Today this works for the owner's own voice. | A person named in one recording is labelled correctly in the next three they appear in. | Planned |
| 5 | **Meetings told apart** | A recording left running all day split into its separate conversations, each with its own title and summary. | A day with three meetings and the gaps between them comes out as three recordings. | Planned |
| 6 | **A second pass over the transcript** | Misheard words corrected after the recording ends, with every change marked so it can be checked. A first version exists and gets about half of its changes right, which is not enough. | Wrong changes are rare enough for it to be on by default. | Prototype |
| 7 | **Better summaries** | Summaries tested in Hindi and Hinglish as well as English, and a minutes-of-meeting layout. | Summaries of the same meetings read as faithful in all three, checked against the recordings. | Planned |
| 8 | **Cooler and longer** | Summaries that do not heat the phone, and less battery used while recording (2 to 5% an hour today, measured on an iPhone 17). Includes comparing the engines that can run Gemma 4 on a phone: llama.cpp, which the app uses, against Google's LiteRT-LM and Apple's MLX. A first trial of LiteRT-LM was about 20% faster with a smaller download, used more memory, and gave slightly weaker summaries of noisy audio. | A summary of an hour-long recording leaves the phone's thermal state unchanged, and the engine is chosen on measured heat, speed, memory and summary quality. | Planned |
| 9 | **App Store** | A public listing. The app shrinks by fetching each language's model on demand instead of carrying all of them (about 400 MB today). | The listing is live. | Planned |

Two things hold for every milestone: nothing leaves the phone, and the app stays something you start with one tap and then forget about.

## How it is built

| Path | What it is |
| --- | --- |
| `Sources/Core/TinyASR.swift` | Swift wrapper over the TinyASR C API. |
| `Sources/Core/TranscriptionEngine.swift` | Turns 16 kHz audio into transcript lines on a serial queue: language choice, capture gaps, backlog. |
| `Sources/Core/SessionStore.swift` | Session folders and the transcript files. |
| `Sources/App/AudioCapture.swift` | Microphone capture and recovery from interruptions, route changes and audio-server resets. |
| `Sources/App/AudioSegmentWriter.swift` | The `.m4a` segments. |
| `Sources/App/Recorder.swift` | App state. |
| `Sources/App/ContentView.swift` | The screens: the list of recordings with the record button, the live recording view, settings. |
| `Sources/App/SessionsView.swift`, `SessionPlayback.swift` | A recording: transcript, player. |
| `Sources/App/TranscriptExport.swift` | Export to PDF and plain text. |
| `Sources/Core/Summarizer.swift` | The prompt, the reading of the model's answer, and the llama.cpp calls (compiled only where the `llama` framework is present: phone builds and the Mac test). |
| `Sources/App/SummaryWriter.swift` | Model download, running summaries, the crash guard and `summary.log`. |
| `Sources/App/Theme.swift` | The Paper look: colours (one accent in `Palette`), the Fraunces typeface, printed rules; recording titles. |
| `Sources/App/SpeakerTagger.swift` | Who spoke when (FluidAudio), the owner's voice, speaker labels, and a recording's audio as one wave file. |
| `Sources/App/LaterTranscriber.swift` | Transcribes saved audio after the fact (battery saver, Transcribe again). |
| `Design/` | Icon candidates (`icons/`, drawn by `make_icons.swift`) and screenshots. |
| `Vendor/TinyASR.xcframework` | The recognition library, built by `scripts/build_tinyasr.sh` from a TinyASR checkout. |
| `Models/` | The speech models, fetched by `scripts/fetch_models.sh`; not in the repository. |
| `project.yml`, `Local.xcconfig` | The Xcode project is generated from `project.yml` with `xcodegen generate`; the signing team and bundle identifier come from `Local.xcconfig`, which stays on your Mac. |
| `docs/app-store.md` | The path to TestFlight and the App Store, with draft listing text. |

Each session folder also gets a `debug.log` (microphone format, audio level and recognizer backlog every 5 seconds, battery level every 5 minutes) and `debug_raw.caf` (the first 15 seconds of unconverted microphone audio).

Sentence mode uses TinyASR's file API fed live (one full-context decode per sentence, at most 20 s per piece), which is far cheaper than its streaming session and bounded in memory. Word-by-word mode uses the streaming session with its low-CPU setting.

## Testing the recognition core on the Mac

`Tests/main.swift` runs the same engine against a 16 kHz mono WAV file:

```bash
(cd ../vendor/tinyasr && cargo build --release --features c-api)
swiftc -O -I Vendor/include -L ../vendor/tinyasr/target/release -ltinyasr Sources/Core/*.swift Tests/main.swift -o /tmp/asrtest
/tmp/asrtest Models speech.wav auto          # en+hi; or a list such as en,es or one language; add "live" for word-by-word
LOOP=85 /tmp/asrtest Models speech.wav auto  # soak test: the file 85 times over
```

## Testing summaries on the Mac

`Vendor/llama/ios-arm64/llama.framework` is the device slice of llama.cpp's release `llama-b13815-xcframework.zip`; that release has no simulator slice, so simulator builds leave summaries out. The same code runs on the Mac against the release's macOS slice:

```sh
F=/path/to/llama.xcframework/macos-arm64_x86_64
swiftc -O -F $F -framework llama -Xlinker -rpath -Xlinker $F Sources/Core/Summarizer.swift Sources/Core/AppleModel.swift Tests/summary/main.swift -o /tmp/summarytest
/tmp/summarytest model.gguf transcript.txt 8192 gpu
```

## Licences

The app's own code is under the Apache License 2.0 (see [LICENSE](LICENSE)). It builds on TinyASR and its models (Telegram, Apache 2.0), llama.cpp (MIT), Gemma 4 (Google, Apache 2.0; downloaded by the user, not included), FluidAudio (Apache 2.0) and the pyannote speaker-diarization-community-1 and WeSpeaker voice models (CC BY 4.0). The display typeface is Fraunces (SIL Open Font License 1.1, `Resources/Fraunces-OFL.txt`).
