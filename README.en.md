# FretFlow

[한국어](README.md)

**Live guitar tools on macOS, with stem separation and tablature on the web and macOS.**

[Open the web app](https://fretflow-web.vercel.app) · [Download for macOS](https://github.com/kmjmj20106/FretFlow/releases/latest)

Use the practice studio to identify chords, find playable fingerings, and try the next chord. Open an audio file to isolate guitar and bass parts, listen to each track, and transcribe it to tablature. Audio processing runs locally and requires no API key.

## Using the web app

The studio opens with a 30-second demo, **Midnight Drive**. Click the headphones to solo a track and click again to restore the previous selection. Choose fewer measures per line under **한 줄 (Measures per line)** to enlarge the notation and fret numbers.

**Playback shortcuts**

Press `Space` to play or pause and `←` or `→` to skip five seconds. Text and number fields keep their normal typing behavior. Use the arrows beside the measure counter to move between measures. On the web, enter a measure number to jump there. In **집중 모드 (Focus mode)**, click a note to seek and press `Esc` to return. On small screens, tap **트랙 (Tracks)** or **편집 도구 (Editing tools)** to expand the controls.

1. [Open FretFlow](https://fretflow-web.vercel.app) and select an audio file up to eight minutes long. Support for WAV, MP3, M4A and FLAC depends on the browser.
2. For a solo recording or a stem, click **기타 타브 만들기 (Guitar Tab)** or **베이스 타브 만들기 (Bass Tab)** to transcribe it directly. For a full mix, click **분리 시작 (Separate)**. The web model estimates guitar, bass, vocals, drums and piano. **선택 WAV 저장 (Save Selected WAV)** downloads the checked tracks. The web separator estimates one guitar stem and can split it when it detects strongly distinct left and right positions. The first run downloads a 136 MB model.
3. Click **타브 만들기 (Create Tab)** on a guitar or bass track. Automatic guitar transcription supports simultaneous notes. Edit notes, frets and tempo, and follow the score as the source or selected tracks play. Guitar transcription automatically analyzes both channels. Use **타브 다시 만들기 (Regenerate Tab)** to rebuild an existing score. **P.M.** marks probable palm muting and can be edited.
4. Click **PDF 저장 (Save PDF)** and select **Save as PDF** in the print dialog. **프로젝트 저장 (Save Project)** downloads a `.fretflow` file with the source audio, stems, edits and playback position. Reopen it with **프로젝트 열기 (Open Project)**.

Open **YouTube 링크 (YouTube Link)** to play a video. After transcribing a local copy of the song, select **YouTube** as the playback source to follow the score or click a measure to seek the video. If the video has a separate intro, enter its length under **영상 시작 차이(초) (Video Offset)**. Projects retain the link and offset.

The web app uses the official YouTube player. Separation and transcription run on the selected local audio file. Live microphone chord recognition and the tuner are available in the macOS app.

Use **악보 열기 (Open Score)** to import editable Guitar Pro or MusicXML for guitar and bass. Use expanded repeats and a constant time signature. PDF scores are displayed as original pages. After opening a YouTube video, align a measure or PDF page to the video’s current time. Projects retain these synchronization points.

In the macOS app, **로컬 악보 작업판 (Local Score Studio)** starts the same editor on your Mac. The native app uses the same guitar and bass transcription engines. With FFmpeg installed, use **원본으로 기타 타브 만들기** or **원본으로 베이스 타브 만들기** to transcribe a solo recording directly.

To run the web app from source with Node.js 22 or later, run the following and open [the local app](http://localhost:4178).

```sh
cd web
npm ci
npm test
npm run build
npm start
```

The browser uses [six-source HTDemucs ONNX](https://huggingface.co/StemSplitio/htdemucs-6s-onnx) for separation and Spotify’s [Basic Pitch](https://github.com/spotify/basic-pitch/tree/v0.4.0) for guitar transcription. Multiple parts in the same guitar stem and muted strums can require manual editing.

## macOS installation

FretFlow requires macOS 14 or later. The downloadable app and separation engine support Apple Silicon (M-series Macs). On Intel Macs, the practice features can be built from source.

### Download the Apple Silicon app

1. Open [GitHub Releases](https://github.com/kmjmj20106/FretFlow/releases/latest) and download `FretFlow-macOS-arm64.zip` from **Assets**.
2. Extract the ZIP, move `FretFlow.app` to **Applications** in Finder, and open it.
3. The downloadable app has not been notarized by Apple. If macOS blocks it from opening, build from source using the steps below.

### Build from source

You need the Apple Command Line Tools with Swift 5.9 or later. If you have not installed them yet, run this command in Terminal:

```sh
xcode-select --install
```

Then clone the repository, build, and open the app:

```sh
git clone https://github.com/kmjmj20106/FretFlow.git
cd FretFlow
bash scripts/build-app.sh
open "$HOME/Applications/FretFlow.app"
```

The build script packages the app and its TCP server together. It installs the app at `~/Applications/FretFlow.app` and writes a ZIP to `dist/`.

## Using the app

The app interface uses Korean labels. The labels below match the buttons in the app.

1. **데모 시작 (Start Demo)** lets you try the app without a guitar or microphone. The TCP server analyzes synthesized guitar samples and the app displays the detected chord.
2. To play your guitar, select **마이크 (Microphone)**, click **마이크 시작 (Start Microphone)**, and allow microphone access.
3. Click a suggested chord to see its fingering. Use **코드 라이브러리 (Chord Library)** to search for a chord or hear how a fingering sounds.
4. To tune, open **기타 튜너 (Guitar Tuner)**, choose **마이크 시작 (Start Microphone)**, and pluck one open string at a time. The tuner finds the nearest standard string (E2 A2 D3 G3 B3 E4, A4 = 440 Hz), or you can select a string manually. Aim for 0¢. The app shows **잘 맞았어요 (In tune)** within ±3¢.

### Capo, current chord tab, and metronome

- Choose the physical capo position (frets 1–12) from **카포 (Capo)** in the studio. With a capo at fret 2, a C shape appears as a large **C** next to a smaller **실음 D (sounding D)**. Suggestions and fingerings use the same labels. The demo also uses the selected capo position.
- **현재 코드 타브 (Current Chord Tab)** shows one playable fingering for the detected chord. The top line is the high e string. **0** means the capo position, or the open string with no capo. **x** means skip the string.
- Click **메트로놈 시작 (Start Metronome)** and set a tempo from 40 to 240 BPM. The 4/4 metronome accents the first beat. Starting the microphone mutes the click, and the beat indicators keep moving. Use headphones if you turn the click back on while recording.

### Separating a song and creating tablature

1. Open **음원 분리 (Stem Separation)** and select or drop a WAV, MP3, M4A, or FLAC file up to eight minutes long. **링크에서 가져오기 (Import Link)** accepts accessible public YouTube videos.
2. Install Python 3.10–3.13 and FFmpeg, then click **분리 엔진 설치 (Install Separation Engine)**. With Homebrew use `brew install python@3.12 ffmpeg`. YouTube import also needs `brew install yt-dlp deno`. The runtime and models take about 1 GB.
3. **악기별 (By Instrument)** estimates vocals, drums, keys, bass, acoustic guitar, and electric guitar and displays tracks with evidence of activity. Distinct electric guitar stereo locations can yield up to three tracks. **빠르게 (Fast)** combines guitars and uses piano-focused keys extraction.
4. Listen to or export the checked tracks. Switch to **원본 (Original)** to hear the original mix. Playback speed can be reduced for practice.
5. **타브 만들기 (Create Tab)** arranges guitar and bass notes into measures with rhythmic values and fret positions. The score follows playback, and clicking a measure or note seeks the audio. The editor supports adding, deleting, moving, and changing notes, adjusting the beat offset, and marking slides. Saved JSON can be reopened from the same track's tab view.
6. A standard staff appears above the tab in systems. **PDF 저장 (Save PDF)** exports the current score to A4 pages. **트랙 목록 (Track List)** returns to the separated tracks.
7. **프로젝트 저장 (Save Project)** stores the source audio, stems, edited scores, and playback state in a portable `.fretflow` file. Open it with **프로젝트 열기 (Open Project)** in the macOS app or web app to resume.

Separation runs locally. Electric guitars at the same stereo position can remain grouped. Similar keyboard and guitar timbres may cause spill or missed notes. Dense chords, nonstandard tunings, and tempo changes can require manual editing.

### Trying it with a guitar

- Use standard tuning (`E A D G B e`, low to high), and select your capo fret in the app if you use one.
- FretFlow listens to the first channel of the Mac's default input device. You can choose the input in **System Settings → Sound → Input**.
- In a quiet room, strum a chord and let it ring for about a second. Try `C → G → Am → Em` first.
- If the displayed chord is wrong, use **코드 직접 선택 (Choose Chord)** to correct it.
- Reference playback is disabled while the microphone is active to prevent the app from analyzing its own output.
- The detection score measures similarity to a chord template. The app keeps the audio in memory and sends it only to the server on the same Mac at `127.0.0.1`.

## Features

- **96 chords** across 12 roots and eight types: major, minor, dominant seventh, major seventh, minor seventh, sus2, sus4, and add9. The library supports enharmonic spelling in search.
- **Live recognition.** The app analyzes overlapping microphone windows of about 0.37 seconds at roughly 93 ms intervals. It displays a chord after two consecutive matching results. Actual response time depends on the device and the performance.
- **Chord analysis.** A Hann window, FFT, and spectral peaks produce a 12-note chroma profile for comparison with chord templates. Bass evidence helps distinguish sus2 and sus4 chords with the same notes. For common seventh-chord fingerings, the fifth can be omitted.
- **Next-chord suggestions.** Free recommendations use up to eight recent chords, shared notes, pitch movement, standard fingering movement, and recent repetition. Three cards suggest a smooth continuation, a change in color, and an unexpected turn, with a reason for each.
- **Optional key lock.** Choose from 24 major and minor keys. The easy fingering filter can further narrow the list.
- **Fingering and practice tools.** Diagrams show frets, finger numbers, barres, open strings, and muted strings. The app also includes a searchable chord library, a history of the last 16 chords, a chroma display, and reference audio.

## How TCP is used

```text
FretFlow.app                           FretServer (separate process)
Microphone or demo PCM
    └── NWConnection ─── TCP ───────→ NWListener (127.0.0.1)
                  Float32 PCM           │ FFT and chord analysis
    ←─────────────────── TCP ───────────┘
                  JSON result
    └── Chord, suggestions, and fingering
```

The SwiftUI app uses Apple's Network framework to connect directly to a local TCP listener. It sends binary PCM audio and receives JSON analysis results over the same connection. The application uses TCP for its backend transport.

TCP delivers an ordered byte stream. FretFlow adds a four-byte length prefix so the receiver can reconstruct messages that arrive in parts and separate messages that arrive together. The stand-alone TCP integration check exercises these cases. Stem separation runs in a local Python process. See [the protocol notes (Korean)](docs/PROTOCOL.md).

## Running the checks

```sh
swift build
swift run FretCoreChecks
python3 scripts/test_tcp.py
```

The Swift checks cover the analyzer, chord data, recommendations, tab transcription, and TCP framing. The Python 3 integration test starts a separate server and sends synthesized audio over real TCP sockets. It also checks split and combined messages and malformed input.

Real-guitar results depend on the instrument, room, microphone, and playing style. See [validation results (Korean)](docs/VALIDATION.md), [the recorded guitar accuracy report](docs/ACCURACY.en.md), and [the guitar test worksheet (Korean)](docs/TESTING.md).

## Project layout

| Path | Contents |
| --- | --- |
| [web](web) | Browser separation, tablature editor, and Vercel configuration |
| [Sources/FretCore](Sources/FretCore) | Chord data, recommendations, FFT analysis, tablature, and TCP framing |
| [Sources/FretServer](Sources/FretServer) | Local TCP server executable |
| [Sources/FretFlow](Sources/FretFlow) | SwiftUI app, microphone capture, TCP client, and server lifecycle |
| [Tests/FretCoreTests](Tests/FretCoreTests) | Automated Swift checks |
| [scripts](scripts) | App packaging, separation setup and worker, and TCP integration checks |
| [docs](docs) | Protocol, testing, validation, and development notes in Korean |

## Current limitations

Recognition uses signal processing and chord templates. Noise, fast changes, arpeggios, alternate tunings, and other instruments can affect the result. Diminished, augmented, minor-major seventh, ninth, eleventh, thirteenth, and slash chords are outside the supported set. When two chords contain the same notes, a strong bass note helps the analyzer tell them apart. Different fingerings can produce the same notes, so the app shows one playable example.

## How agentic AI was used

The project creator chose the idea and the macOS platform. Codex helped design the app and TCP protocol, implement the code, run automated checks, fix issues, and package the app. The running app uses local signal processing, musical rules, and downloaded separation models. See [the development log (Korean)](docs/AGENTIC_AI.md).

## References

- [Demucs](https://github.com/facebookresearch/demucs)
- [Mega-53 RoFormer model](https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/tag/v1.0.21)
- [Mega-53 electric and acoustic guitar weights](https://huggingface.co/noblebarkrr/BS-Roformer-MVSep-Mega-53-stems/tree/0677941f9cdfd891a6bc3336229244e197035327/v1)

- [Apple Network framework](https://developer.apple.com/documentation/network)
- [Apple NWListener](https://developer.apple.com/documentation/network/nwlistener)
- [Apple NWConnection](https://developer.apple.com/documentation/network/nwconnection)
- [Apple AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine)
- [Fender's guide to suspended chords](https://www.fender.com/articles/chords/the-sus-piciously-easy-way-to-liven-up-basic-chords)
- [Fender's guide to B7 and dominant seventh chords](https://www.fender.com/articles/chords/learn-how-to-play-b7-guitar-chord)
- [Yamaha's guide to chord construction](https://hub.yamaha.com/guitars/g-how-to/constructing-chords-part-2/)
