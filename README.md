# Stowaway

**Your iPhone is already the meeting recorder.** Tap once, lock the phone, and come back to a transcript, who said what, a summary and your to-dos. Everything runs on the phone: no account, no server, nothing uploaded.

![Stowaway: the list of recordings, recording, a summary, and an answer from Ask](docs/images/hero.png)

[Watch the 78-second demo](Design/demo/stowaway-demo.mp4)

- **Records with the screen locked**, all day if you want.
- **Transcribes on the phone** in 26 languages, including Hindi mixed with English.
- **Tells the voices apart** and labels each line.
- **Generates the summary**, key points and to-dos, and answers questions about anything that was said.
- **Keeps it yours.** Audio and text stay in the app's folder on your phone. See [PRIVACY.md](PRIVACY.md).

> Tell people before you record them. In many places recording a conversation without everyone's agreement is against the law.

## What it does

| Record | Read | Listen |
| :---: | :---: | :---: |
| <img src="docs/images/recording.png" width="250" alt="The recording screen"> | <img src="docs/images/summary.png" width="250" alt="A recording's summary"> | <img src="docs/images/transcript.png" width="250" alt="A transcript with the line being played highlighted"> |
| One tap starts it. Lock the phone and put it away. | Each recording gets a title, a summary, key points and to-dos. | Tap any line to hear it. The line being played is marked. |

| Ask | Languages | Dark |
| :---: | :---: | :---: |
| <img src="docs/images/ask.png" width="250" alt="An answer from Ask, with the lines it came from"> | <img src="docs/images/settings.png" width="250" alt="Choosing languages in Settings"> | <img src="docs/images/dark.png" width="250" alt="The app in dark mode"> |
| Ask one recording or all of them. Answers point at the lines they came from. | Pick up to four of 26. The app works out the language sentence by sentence. | Follows the phone, or set it yourself. |

Transcripts export as PDF or plain text, with the summary on top.

## Install

There is no App Store build yet, so you build it from this repository. You need a Mac with Xcode, an iPhone on iOS 17 or later, and an Apple Account (a free one works).

**Once:** sign in to Xcode (Settings > Accounts), connect the iPhone by cable, and switch on Developer Mode (Settings > Privacy & Security on the phone).

```bash
brew install xcodegen ideviceinstaller
scripts/fetch_models.sh                      # speech models, about 400 MB
cp Local.xcconfig.example Local.xcconfig     # then put in your Apple team id and a bundle id of your own
scripts/install.sh                           # builds, signs and installs on the connected iPhone
```

**First launch:** on the phone, trust the developer in Settings > General > VPN & Device Management. Summaries need Gemma 4, a 3.1 GB download you start in the app's Settings.

With a free Apple Account the app stops opening after 7 days; run `scripts/install.sh` again to renew it.

## How it works

Three models do the work, and all three run on the phone.

```mermaid
flowchart LR
    mic([Microphone]) --> audio[Audio file]
    mic --> asr[TinyASR<br/>speech to text]
    asr --> text[Transcript]
    audio --> who[FluidAudio<br/>who spoke]
    who --> text
    text --> llm[Gemma 4<br/>on llama.cpp]
    llm --> sum[Summary, key points,<br/>to-dos]
    llm --> ask[Ask]
```

| Job | Done by | Size | When |
| --- | --- | --- | --- |
| Speech to text | [TinyASR](https://github.com/dkaraush/tinyasr) from Telegram, one small model per language group | 406 MB, in the app | While recording |
| Who spoke | [FluidAudio](https://github.com/FluidInference/FluidAudio) with pyannote and WeSpeaker voice models | 21 MB, in the app | After the recording ends |
| Summary, to-dos, Ask | Gemma 4 E2B, run by [llama.cpp](https://github.com/ggml-org/llama.cpp) | 3.1 GB, downloaded once | After the recording ends, with the app on screen |

On phones with Apple Intelligence, the model built into iOS generates summaries until Gemma 4 is downloaded.

**Measured on an iPhone 17**

| | |
| --- | --- |
| Battery while recording | 2 to 5% an hour |
| Processor while recording, screen locked | about 17% of one core |
| Memory while recording | about 235 MB |
| Memory while labelling speakers or generating a summary | up to 440 MB |
| Audio saved | about 14 MB an hour |
| Summary of a 45-minute recording | 32 seconds |
| Summary of a 74-minute recording | 36 seconds |
| App size | 470 MB |

<details>
<summary>Where the code is</summary>

| Path | What it holds |
| --- | --- |
| `Sources/Core/TinyASR.swift`, `TranscriptionEngine.swift` | Speech to text: the TinyASR wrapper, language choice, sentence building. |
| `Sources/App/AudioCapture.swift`, `AudioSegmentWriter.swift`, `Recorder.swift` | The microphone, the saved audio, and recovery from calls and interruptions. |
| `Sources/App/SpeakerTagger.swift` | Who spoke when, and the owner's voice. |
| `Sources/Core/Summarizer.swift`, `Sources/App/SummaryWriter.swift`, `OnDeviceModels.swift` | Summaries: the prompt, the llama.cpp calls, the model download. |
| `Sources/Core/Asker.swift`, `Sources/App/AskEngine.swift` | Ask. |
| `Sources/App/ContentView.swift`, `SessionsView.swift`, `Theme.swift` | The screens and the Paper look. |
| `Sources/App/TranscriptExport.swift` | PDF and plain-text export. |
| `project.yml`, `Local.xcconfig` | The Xcode project is generated with `xcodegen generate`; your signing team stays in `Local.xcconfig` on your Mac. |

</details>

Settings, file formats and how each part works are in [docs/details.md](docs/details.md).

## Limits

- **Quiet or distant speech is skipped.** Only what the voice detector judges to be speech is transcribed. The audio is all there to listen to.
- **Noisy rooms cost accuracy.** The speech models are small. Keep the phone close to whoever is speaking when it matters.
- **A phone call pauses recording.** iOS gives the microphone to the call. Recording restarts by itself when the call ends.
- **Summaries need the app on screen.** They stop if you leave the app and pick up when you return.
- **Speaker labels take time.** A 55-minute meeting took about 11 minutes to label.
- **Force-quitting the app stops the recording.** Everything up to that moment is kept.

## Roadmap

Built one milestone at a time, in this order.

| # | Milestone | What you get | Finished when | Status |
| --- | --- | --- | --- | --- |
| 1 | **Install from a link** | A TestFlight build, so trying it no longer needs a Mac. | Someone without a Mac installs it and records. | Next |
| 2 | **Speakers in a recording** | Everyone who spoke listed on the recording's page, renamed with one tap. | Labels checked against a real meeting. | Partly built |
| 3 | **People across recordings** | Name someone once and later recordings label them. | A named person is labelled correctly in the next three recordings. | Planned |
| 4 | **Meetings told apart** | An all-day recording split into its separate conversations. | A day with three meetings comes out as three recordings. | Planned |
| 5 | **A second pass over the transcript** | Misheard words corrected afterwards, every change marked. | Wrong changes are rare enough to switch it on by default. | Prototype |
| 6 | **Better summaries** | Tested in Hindi and Hinglish, plus a minutes-of-meeting layout. | Summaries read as faithful in all three languages. | Planned |
| 7 | **Cooler and longer** | Summaries that do not heat the phone, less battery while recording, and a comparison of llama.cpp with Google's LiteRT-LM and Apple's MLX. | An hour-long recording is summarised without the phone warming up. | Planned |
| 8 | **App Store** | A public listing, with language models fetched on demand to shrink the app. | The listing is live. | Planned |

## Licences

Stowaway's own code is under the [Apache License 2.0](LICENSE).

| Part | Licence |
| --- | --- |
| TinyASR and its models (Telegram) | Apache 2.0 |
| llama.cpp | MIT |
| Gemma 4 (Google), downloaded by you and not included | Apache 2.0 |
| FluidAudio | Apache 2.0 |
| pyannote speaker-diarization-community-1 and WeSpeaker voice models | CC BY 4.0 |
| Fraunces typeface | SIL Open Font License 1.1 |
