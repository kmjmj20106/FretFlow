# FretFlow

[한국어](README.md)

**A macOS app that recognizes the guitar chord you play, suggests what to play next, and shows you where to put your fingers.**

FretFlow was built for a computer networking assignment. It pairs a native SwiftUI app with a separate Swift server that analyzes audio over TCP. The app runs locally and requires no API keys, paid services, or third-party packages.

## Installation

FretFlow requires macOS 14 or later. The downloadable app is built for Apple Silicon (M-series Macs). Intel Mac users can build from source. Windows is unsupported.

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
3. Click a suggested chord to see its fingering. Open **TCP 모니터 (TCP Monitor)** to see PCM requests, server responses, and response times.
4. To tune, open **기타 튜너 (Guitar Tuner)**, choose **마이크 시작 (Start Microphone)**, and pluck one open string at a time. The tuner finds the nearest standard string (E2 A2 D3 G3 B3 E4, A4 = 440 Hz), or you can select a string manually. Aim for 0¢. The app shows **잘 맞았어요 (In tune)** within ±3¢.

### Capo, current chord tab, and metronome

- Choose the physical capo position (frets 1–12) from **카포 (Capo)** in the studio. With a capo at fret 2, a C shape appears as a large **C** next to a smaller **실음 D (sounding D)**. Suggestions and fingerings use the same labels. The demo also uses the selected capo position.
- **현재 코드 타브 (Current Chord Tab)** shows one playable fingering for the detected chord. The top line is the high e string. **0** means the capo position, or the open string with no capo. **x** means skip the string.
- Click **메트로놈 시작 (Start Metronome)** and set a tempo from 40 to 240 BPM. The 4/4 metronome accents the first beat. Starting the microphone mutes the click, and the beat indicators keep moving. Use headphones if you turn the click back on while recording.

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
- **TCP monitoring.** View connection status, byte counts, response times, and message logs, or reconnect to the local server.

## How TCP is used

```text
FretFlow.app                           FretServer (separate process)
Microphone or demo PCM
    └── NWConnection ─── TCP ───────→ NWListener (127.0.0.1)
                  Float32 PCM           │ FFT and chord analysis
    ←─────────────────── TCP ───────────┘
                  JSON result
    └── Chord, suggestions, fingering, and TCP metrics
```

The SwiftUI app uses Apple's Network framework to connect directly to a local TCP listener. It sends binary PCM audio and receives JSON analysis results over the same connection. The application uses TCP for its backend transport.

TCP delivers an ordered byte stream. FretFlow adds a four-byte length prefix so the receiver can reconstruct messages that arrive in parts and separate messages that arrive together. To demonstrate this in the app, start the demo and open **TCP 모니터 (TCP Monitor)**. Match an outgoing PCM request with its incoming analysis result using the sequence number. For the frame format and packet capture steps, see [the protocol notes (Korean)](docs/PROTOCOL.md).

## Running the checks

```sh
swift build
swift run FretCoreChecks
python3 scripts/test_tcp.py
```

The Swift checks cover the analyzer, chord data, recommendations, and TCP framing. The Python 3 integration test starts a separate server and sends synthesized audio over real TCP sockets. It also checks split and combined messages and malformed input. Python is only needed for this integration test.

The v0.3.1 checks passed with all 96 supported chords on synthesized input. Real-guitar results depend on the instrument, room, microphone, and playing style. See [validation results (Korean)](docs/VALIDATION.md) and [the guitar test worksheet (Korean)](docs/TESTING.md).

## Project layout

| Path | Contents |
| --- | --- |
| [Sources/FretCore](Sources/FretCore) | Chord data, recommendations, FFT analysis, TCP framing, and audio fixtures |
| [Sources/FretServer](Sources/FretServer) | Local TCP server executable |
| [Sources/FretFlow](Sources/FretFlow) | SwiftUI app, microphone capture, TCP client, and server lifecycle |
| [Tests/FretCoreTests](Tests/FretCoreTests) | Automated Swift checks |
| [scripts](scripts) | App packaging, icon generation, and TCP integration checks |
| [docs](docs) | Protocol, testing, validation, and development notes in Korean |

## Current limitations

Recognition uses signal processing and chord templates. Noise, fast changes, arpeggios, alternate tunings, and other instruments can affect the result. Diminished, augmented, minor-major seventh, ninth, eleventh, thirteenth, and slash chords are outside the supported set. When two chords contain the same notes, a strong bass note helps the analyzer tell them apart. Different fingerings can produce the same notes, so the app shows one playable example.

## How agentic AI was used

The project creator chose the idea and the macOS platform. Codex helped design the app and TCP protocol, implement the code, run automated checks, fix issues, and package the app. The running app uses local signal processing and musical rules. See [the development log (Korean)](docs/AGENTIC_AI.md).

## References

- [Apple Network framework](https://developer.apple.com/documentation/network)
- [Apple NWListener](https://developer.apple.com/documentation/network/nwlistener)
- [Apple NWConnection](https://developer.apple.com/documentation/network/nwconnection)
- [Apple AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine)
- [Fender's guide to suspended chords](https://www.fender.com/articles/chords/the-sus-piciously-easy-way-to-liven-up-basic-chords)
- [Fender's guide to B7 and dominant seventh chords](https://www.fender.com/articles/chords/learn-how-to-play-b7-guitar-chord)
- [Yamaha's guide to chord construction](https://hub.yamaha.com/guitars/g-how-to/constructing-chords-part-2/)
