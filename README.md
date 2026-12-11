# FretFlow

[English](README.en.md)

**기타 코드 인식, 튜닝, 음원 분리와 타브 생성. 웹 작업판과 macOS 앱.**

[웹에서 열기](https://fretflow-web.vercel.app) · [macOS 앱 다운로드](https://github.com/kmjmj20106/FretFlow/releases/latest)

연습 스튜디오는 실시간으로 코드와 운지법을 보여 주고 다음 코드를 추천합니다. 음원 분리에서는 파일 속 기타와 베이스를 각각 듣고, 연주할 수 있는 타브로 변환할 수 있습니다. 분석은 Mac에서 처리하며 API 키가 필요 없습니다.

## 웹에서 사용

1. [FretFlow 웹](https://fretflow-web.vercel.app)을 열고 8분 이하의 음원 파일을 선택합니다. WAV, MP3, M4A, FLAC 지원 여부는 브라우저에 따라 다릅니다.
2. **분리 시작**을 누릅니다. 웹 모델은 기타, 베이스, 보컬, 드럼, 피아노를 추정합니다. **선택 WAV 저장**으로 체크한 트랙을 내려받습니다. 웹 분리 모델은 기타를 하나로 추정하고, 왼쪽과 오른쪽에 분명히 나뉜 소리가 감지되면 기타 트랙을 두 개로 나눕니다. 첫 실행에서는 136 MB 모델을 내려받습니다.
3. 기타나 베이스에서 **타브 만들기**를 누릅니다. 기타는 함께 울리는 음을 감지해 화음으로 표기합니다. 음표, 프렛, BPM을 편집하고 원본 또는 선택한 트랙을 재생하면 악보 커서가 따라갑니다. 기타 전사는 양쪽 채널을 자동으로 분석합니다. 기존 기타 타브는 **타브 다시 만들기**로 재분석할 수 있습니다. **P.M.**은 짧게 반복되는 저음에서 추정한 팜뮤트이며 편집할 수 있습니다.
4. **PDF 저장**을 누르고 인쇄 창에서 **PDF로 저장**을 선택합니다. **프로젝트 저장**은 원본, 분리 WAV, 편집본, 재생 위치를 담은 `.fretflow` 파일을 내려받습니다. **프로젝트 열기**로 이어서 작업할 수 있습니다.

**YouTube 링크**를 열어 영상을 재생할 수 있습니다. 같은 곡의 음원 파일에서 타브를 만든 뒤 재생 소스를 **YouTube**로 두면 영상에 맞춰 커서가 이동하고, 마디를 클릭해 영상 위치를 이동할 수 있습니다. 영상 앞에 인트로가 있다면 **영상 시작 차이(초)**에 그 길이를 입력합니다. 영상 주소와 차이는 `.fretflow`에 함께 저장됩니다.

웹은 YouTube 공식 플레이어를 사용합니다. 분리와 전사는 사용자가 연 음원 파일에서 처리합니다. 실시간 기타 코드 인식과 튜너는 macOS 앱에 있습니다.

**악보 열기**는 Guitar Pro와 MusicXML을 편집 가능한 타브로 가져옵니다. 화면에 표시한 박자표가 동일하고 반복을 펼친 기타·베이스 악보를 지원합니다. PDF는 원본 지면을 표시합니다. YouTube를 연 다음 마디나 PDF 쪽을 영상의 현재 시각에 맞추면 재생 중 커서나 페이지가 따라가며 프로젝트에 싱크점이 저장됩니다.

macOS 앱의 음원 분리에서 **로컬 악보 작업판**을 열면 같은 편집·악보 가져오기 기능을 이 Mac에서 실행합니다. 기존 Mac 분리 화면에서도 새 기타 전사 엔진을 사용합니다.

웹을 소스에서 실행하려면 Node.js 22 이상에서 다음 명령을 실행한 뒤 [로컬 작업판](http://localhost:4178)을 엽니다.

```sh
cd web
npm ci
npm test
npm run build
npm start
```

분리에는 [HTDemucs 6-source ONNX](https://huggingface.co/StemSplitio/htdemucs-6s-onnx), 기타 전사에는 Spotify의 [Basic Pitch](https://github.com/spotify/basic-pitch/tree/v0.4.0)를 사용합니다. 같은 기타 트랙에 섞인 여러 파트와 뮤트 스트로크는 악보에서 수동 편집이 필요할 수 있습니다.

## macOS 앱 설치

FretFlow는 macOS 14 이상에서 실행됩니다. 다운로드용 앱과 음원 분리 엔진은 Apple Silicon(M 시리즈)을 지원합니다. Intel Mac에서는 연습 기능을 소스에서 빌드할 수 있습니다.

### Apple Silicon용 앱 다운로드

1. [GitHub Releases](https://github.com/kmjmj20106/FretFlow/releases/latest)의 **Assets**에서 `FretFlow-macOS-arm64.zip`을 내려받습니다.
2. ZIP을 풀고 `FretFlow.app`을 Finder의 **응용 프로그램** 폴더로 옮긴 뒤 엽니다.
3. 배포 앱은 Apple 공증을 받지 않았습니다. macOS가 다운로드한 앱의 실행을 제한하면 아래 방법으로 직접 빌드할 수 있습니다.

### 소스에서 빌드

터미널에서 Apple Command Line Tools를 설치합니다. Swift 5.9 이상이 필요합니다. 이미 설치되어 있다면 이 단계를 건너뜁니다.

```sh
xcode-select --install
```

설치 완료 후 다음 명령을 실행합니다.

```sh
git clone https://github.com/kmjmj20106/FretFlow.git
cd FretFlow
bash scripts/build-app.sh
open "$HOME/Applications/FretFlow.app"
```

빌드 스크립트는 앱과 TCP 서버를 함께 패키징합니다. 결과는 `~/Applications/FretFlow.app`에 설치되며, 설치 ZIP도 `dist/`에 만들어집니다.

## 사용 방법

1. 기타 없이 확인하려면 **데모 시작**을 누릅니다. TCP 서버가 합성 기타 샘플을 분석하고 인식한 코드를 표시합니다.
2. 직접 연주하려면 **마이크 → 마이크 시작**을 누르고 접근 권한을 허용합니다.
3. 추천 코드 카드를 누르면 해당 운지가 표시됩니다. **코드 라이브러리**에서 코드 이름을 검색하고 운지와 소리를 확인할 수 있습니다.
4. 조율하려면 **기타 튜너 → 마이크 시작**을 누르고 개방현을 한 줄씩 튕깁니다. 표준 튜닝(E2 A2 D3 G3 B3 E4, A4 = 440 Hz)에서 가까운 줄을 자동으로 찾거나 직접 선택할 수 있습니다. 가운데 0¢에 맞추고, ±3¢ 안이면 화면에 **잘 맞았어요**가 표시됩니다.

### 카포, 현재 코드 타브, 메트로놈

- 연습 스튜디오의 **카포** 메뉴에서 실제 카포 위치(1~12프렛)를 선택합니다. 카포 2프렛에서 C 모양을 잡으면 큰 코드명 **C** 옆에 **실음 D**가 작게 표시됩니다. 추천과 운지에도 같은 표기가 적용됩니다. 데모에도 선택한 프렛이 적용됩니다.
- **현재 코드 타브**는 인식된 코드를 연주할 수 있는 예시 운지입니다. 위에서부터 높은 e현이며, **0**은 카포 위치(카포가 없으면 개방현), **x**는 치지 않는 줄입니다.
- **메트로놈 시작**을 누르고 40~240 BPM 사이로 설정합니다. 첫 박이 강조되는 4/4 박자입니다. 마이크를 시작할 때 클릭 소리가 자동으로 꺼지고, 화면의 박자 표시로 맞출 수 있습니다. 마이크와 소리를 함께 쓸 때는 헤드폰을 사용하세요.

### 음원 분리와 타브

1. **음원 분리**에서 8분 이하의 WAV, MP3, M4A 또는 FLAC 파일을 엽니다. 접근할 수 있는 공개 YouTube 링크는 **링크에서 가져오기**로 열 수 있습니다.
2. 처음 한 번 Python 3.10–3.13과 FFmpeg를 설치한 뒤 **분리 엔진 설치**를 누릅니다. Homebrew 명령은 `brew install python@3.12 ffmpeg`입니다. 모델과 실행 환경에 약 1GB가 필요합니다. YouTube 입력에는 `brew install yt-dlp deno`도 필요합니다.
3. **악기별**은 보컬, 드럼, 건반, 베이스, 통기타 및 일렉기타를 추정해 감지된 트랙을 표시합니다. 일렉기타의 스테레오 위치가 뚜렷하게 분리되면 최대 세 트랙으로 나눕니다. **빠르게**는 기타를 합치고 건반은 피아노를 중심으로 찾습니다.
4. 체크한 트랙만 함께 듣거나 **선택 트랙 WAV 저장**으로 저장합니다. **원본**으로 전환하거나 재생 속도를 낮출 수 있습니다.
5. 기타·베이스의 **타브 만들기**를 누르면 BPM과 타이밍을 추정해 마디, 음표 길이 및 줄·프렛을 표시합니다. 재생 중 현재 마디를 따라가며, 마디나 음표를 클릭하면 해당 위치로 이동합니다. **편집**에서 음표 추가·삭제, 길이, 프렛, 슬라이드와 박자 싱크를 고칠 수 있습니다. JSON 편집본은 같은 트랙의 타브 화면에서 다시 열 수 있습니다.
6. 오선과 타브를 한 단에 배치하고 4/4 악보는 보통 한 줄에 네 마디를 표시합니다. **PDF 저장**은 현재 편집본을 A4 인쇄용으로 내보냅니다. **트랙 목록**에서 다른 트랙을 선택할 수 있습니다.
7. **프로젝트 저장**으로 원음, 분리 트랙, 타브 편집 상태와 재생 위치가 담긴 `.fretflow` 파일을 만듭니다. **프로젝트 열기**에서 다시 열면 분리를 반복하지 않아도 됩니다. 이 파일은 macOS 앱과 웹 작업판에서 서로 열 수 있습니다.

분리는 Mac에서 실행됩니다. 같은 스테레오 위치에 겹친 일렉기타는 한 트랙으로 남을 수 있습니다. 기타와 건반이 비슷한 음색이면 잔여음이나 누락이 생길 수 있습니다. 타브는 표준 6현 기타와 4현 베이스의 운지를 추정하며, 복잡한 화음이나 템포 변화에서는 편집이 필요할 수 있습니다.

### 라이브 인식 테스트 안내

- 표준 튜닝은 낮은 현부터 `E A D G B e`입니다. 카포를 사용하면 앱에서 프렛을 선택하세요.
- 현재 macOS 기본 입력 장치의 첫 번째 채널을 사용합니다. 시스템 설정 → 사운드 → 입력에서 선택할 수 있습니다.
- 조용한 곳에서 한 코드를 스트로크하고 약 1초 유지합니다.
- 우선 `C → G → Am → Em`으로 테스트하세요. 인식이 다르면 **코드 직접 선택**으로 수정할 수 있습니다.
- 마이크 분석 중에는 참고음 재생이 비활성화됩니다. 스피커 소리를 다시 인식하는 것을 줄이기 위함입니다.
- 인식 점수는 **패턴 유사도**이며 정답 확률이 아닙니다.
- 녹음은 파일에 저장하지 않으며 외부로 보내지 않습니다. 앱과 서버는 이 Mac의 `127.0.0.1`에서만 통신합니다.

## 구현한 기능

- **96개 코드**: 12개 근음 × 메이저, 마이너, 7, maj7, m7, sus2, sus4, add9.
- `C C# D Eb E F F# G Ab A Bb B`를 기본 이름으로 사용하며 `Db`, `D#`, `Gb`, `G#`, `A#` 및 ♯/♭ 표기도 검색/조회할 수 있습니다. 같은 소리의 다른 이름은 별도 코드 개수로 세지 않습니다.
- AVAudioEngine 마이크 입력 → 약 0.37초 오디오 창 → 약 0.093초 간격으로 겹치는 창을 분석.
- 2개 연속 분석이 같은 코드일 때 마이크 결과를 확정합니다. 실제 표시 시간은 입력 장치의 버퍼와 연주에 따라 달라집니다.
- 기존 Hann 윈도우 + FFT + 스펙트럼 피크 + 12음 크로마 추출을 유지하고 코드 패턴 비교를 8유형으로 확장했습니다.
- 가장 낮은 유효 음을 참고해 구성음이 같은 sus2/sus4를 구별합니다. 일반적인 7th 운지의 5음 생략도 허용하며, 모호한 입력은 확정하지 않습니다.
- 기본값은 **키 선택 없는 자유 추천**. 최근 최대 8개 코드에서 24개 장·단조의 가능성을 가중치로 참고하며 조성 밖 코드도 후보에 둡니다.
- **기본 진행 / 코드 변형 / 대안 진행**을 하나씩 제시합니다. 공통음, 음 간 최소 이동, 표준 운지의 프렛 이동, 최근 반복을 평가하며 같은 근음의 다른 코드도 허용합니다. 공통음과 화성 해소 등을 카드에 표시합니다.
- 필요하면 24개 장·단조 중 **키 고정**을 선택할 수 있습니다. 이 모드에서는 해당 키의 코드만 추천하며 쉬운 운지까지 제한하면 후보가 3개보다 적을 수 있습니다.
- 쉬운 운지 필터, 바레 표시, 손가락 번호, 개방현/뮤트 표시. 높은 포지션의 시작 프렛과 4~5칸의 운지 범위를 자동 표시합니다.
- 코드 라이브러리 검색과 8유형 필터, 근음별 직접 선택 메뉴.
- 세션 내 최근 16개 코드 진행과 12음 성분 시각화.
- 별도 로컬 TCP 서버에서 Accelerate FFT로 코드 분석.
- 합성 오디오 데모와 참고음 재생. 데모 정답과 실제 분석 결과를 각각 표시합니다.

## 라이브 분석 구조

```text
FretFlow.app                         FretServer (별도 프로세스)
AVAudioEngine / 합성 PCM
       │
       └── NWConnection ── TCP ──→ NWListener (127.0.0.1:자동 포트)
                  PCM Float32          │ FFT · 코드 분석
       ←────────── TCP ────────────────┘
                  JSON 분석 결과
       │
       └── SwiftUI: 코드 · 추천 · 운지
```

라이브 코드 인식은 Network.framework의 `NWConnection` / `NWListener`와 `.tcp`를 사용합니다. 음원 분리는 별도의 로컬 Python 프로세스에서 실행됩니다.

TCP 바이트 스트림에서 애플리케이션 메시지 경계를 구분하려고 **4바이트 길이 프리픽스**를 직접 구현했습니다. 분할 수신과 여러 메시지의 합쳐진 수신을 모두 처리합니다. 자세한 규격과 캡처 절차는 [docs/PROTOCOL.md](docs/PROTOCOL.md)를 참고하세요.

## 자동 검사

```sh
# 프로젝트 디렉터리에서
swift build
swift run FretCoreChecks
python3 scripts/test_tcp.py
```

`swift run FretCoreChecks`는 분석기, 코드 데이터, 추천 조건, 타브 전사와 TCP 프레이밍을 검사합니다. `test_tcp.py`는 별도 서버를 실제로 띄워 소켓으로 합성 오디오를 전송하고, 분할/합쳐진 메시지와 잘못된 입력을 검사합니다.

**합성 샘플 통과는 실제 기타 정확도를 의미하지 않습니다.** 실제 마이크, 기타, 방의 울림과 잡음, 입력 장치별 검증은 아직 별도로 필요합니다. 사용자 테스트 기록용 표는 [docs/TESTING.md](docs/TESTING.md)에 있습니다.

버전별 검증과 녹음 데이터셋 결과는 [검증 기록](docs/VALIDATION.md)과 [코드 인식 정확도](docs/ACCURACY.md)에 기록했습니다.

## 구조

```text
Sources/FretCore/      음악 데이터 · 추천 · FFT 분석 · 타브 전사 · TCP 프레임
Sources/FretServer/    TCP 서버 실행 파일
Sources/FretFlow/      SwiftUI 화면 · 마이크 · TCP 클라이언트 · 서버 수명 관리
Tests/FretCoreTests/   단위 테스트
scripts/              앱 패키징 · 분리 엔진 설치와 실행 · TCP 통합 테스트
web/                  브라우저 음원 분리 · 타브 편집 · Vercel 설정
docs/                 프로토콜 설명 · 검증 체크리스트 · Agentic AI 개발 기록
dist/                 실행 앱 ZIP과 아이콘 (생성물)
```

## 현재 한계

초기 신호처리 기반 프로토타입이며, 학습된 기타 코드 인식 모델은 아닙니다. 잡음·빠른 전환·아르페지오·대체 튜닝·복수 악기에서 오인식할 수 있습니다. dim/aug, mMaj7, 9/11/13th, 슬래시 코드 이름은 지원하지 않습니다. `Csus2`와 `Gsus4`처럼 음 집합이 같은 경우 낮은 음을 참고하므로 근음이 가장 낮은 기본 운지를 권장합니다. 전위형이나 약한 베이스에서는 구분이 어려울 수 있습니다. 같은 음은 기타의 여러 위치에서 연주할 수 있어, 인식한 코드의 예시 운지를 보여줍니다. 다음 코드 추천은 선택한 조성과 일반적인 진행에 기반한 제안입니다.

## Agentic AI 개발 과정

사용자가 아이디어와 Mac 앱 플랫폼을 결정하고, Codex를 개발 파트너로 사용해 설계 → 구현 → 자동 테스트 → 오류 수정 → 앱 빌드를 진행했습니다. 구체적인 작업과 사용자 검증이 남은 부분은 [docs/AGENTIC_AI.md](docs/AGENTIC_AI.md)에 기록했습니다. 앱 실행 시 LLM 호출은 없습니다.

## 기술 참고

- [Apple Network framework](https://developer.apple.com/documentation/network)
- [Apple NWListener](https://developer.apple.com/documentation/network/nwlistener)
- [Apple NWConnection](https://developer.apple.com/documentation/network/nwconnection)
- [Apple AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine)
- [Fender: suspended chord 구성](https://www.fender.com/articles/chords/the-sus-piciously-easy-way-to-liven-up-basic-chords)
- [Fender: B7 및 dominant seventh 구성](https://www.fender.com/articles/chords/learn-how-to-play-b7-guitar-chord)
- [Yamaha: 코드 구성](https://hub.yamaha.com/guitars/g-how-to/constructing-chords-part-2/)

- [Demucs](https://github.com/facebookresearch/demucs)
- [Mega-53 RoFormer 모델](https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/tag/v1.0.21)
- [Mega-53 일렉기타·통기타 가중치](https://huggingface.co/noblebarkrr/BS-Roformer-MVSep-Mega-53-stems/tree/0677941f9cdfd891a6bc3336229244e197035327/v1)
