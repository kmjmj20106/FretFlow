#!/bin/bash
# Install only into FretFlow's per-user separation runtime.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RUNTIME_DIR="${FRETFLOW_SEPARATION_RUNTIME:-$HOME/Library/Application Support/FretFlow/Separation}"
export FRETFLOW_SEPARATION_RUNTIME="$RUNTIME_DIR"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
export PYTHONUTF8=1

if ! command -v ffmpeg >/dev/null || ! command -v ffprobe >/dev/null; then
    printf '%s\n' 'FFmpeg가 필요합니다. Homebrew를 사용한다면 brew install ffmpeg를 실행하세요.' >&2
    exit 1
fi

ENV_PYTHON="$RUNTIME_DIR/venv/bin/python"
READY_FILE="$RUNTIME_DIR/.ready"
READY_VERSION="htdemucs_6s+mega53-ensemble-v1"
if [[ -f "$READY_FILE" && -x "$ENV_PYTHON" ]] &&
    [[ "$(cat "$READY_FILE")" == "$READY_VERSION" ]] &&
    "$ENV_PYTHON" "$SCRIPT_DIR/separate_audio.py" --check >/dev/null; then
    printf '%s\n' '음원 분리 엔진이 준비되어 있습니다.'
    exit 0
fi
rm -f "$READY_FILE"

if [[ ! -x "$ENV_PYTHON" ]]; then
    PYTHON_BIN=""
    for candidate in "${FRETFLOW_SETUP_PYTHON:-python3}" python3.13 python3.12 python3.11 python3.10; do
        if command -v "$candidate" >/dev/null &&
            "$candidate" -c 'import sys; sys.exit(not ((3, 10) <= sys.version_info[:2] <= (3, 13)))'; then
            PYTHON_BIN="$candidate"
            break
        fi
    done
    if [[ -z "$PYTHON_BIN" ]]; then
        printf '%s\n' 'Python 3.10–3.13이 필요합니다. Python 설치 후 다시 실행하세요.' >&2
        exit 1
    fi
    mkdir -p "$RUNTIME_DIR"
    "$PYTHON_BIN" -m venv "$RUNTIME_DIR/venv"
fi

printf '%s\n' '음원 분리 엔진을 설치하는 중'
"$ENV_PYTHON" -m pip --disable-pip-version-check install 'demucs==4.0.1' 'torch==2.8.0' 'torchaudio==2.8.0'
"$ENV_PYTHON" -m pip --disable-pip-version-check install \
    'beartype==0.23.1' 'einops==0.8.1' 'rotary-embedding-torch==0.9.2' 'packaging==26.4'

MODEL_DIR="$RUNTIME_DIR/models"
ROFORMER_DIR="$RUNTIME_DIR/roformer"
ROFORMER_CODE="$ROFORMER_DIR/models/bs_roformer"
mkdir -p "$MODEL_DIR" "$ROFORMER_CODE"
TEMP_DOWNLOAD=""
trap '[[ -z "$TEMP_DOWNLOAD" ]] || rm -f -- "$TEMP_DOWNLOAD"' EXIT

file_is_valid() {
    [[ -f "$1" ]] && /usr/bin/shasum -a 256 "$1" |
        /usr/bin/awk -v hash="$2" '$1 == hash { found = 1 } END { exit !found }'
}
download() {
    local url="$1" destination="$2" hash="$3"
    if file_is_valid "$destination" "$hash"; then return; fi
    TEMP_DOWNLOAD="$(mktemp "$destination.partial.XXXXXXXX")"
    /usr/bin/curl --fail --location --silent --show-error --retry 2 --max-time 300 \
        "$url" --output "$TEMP_DOWNLOAD"
    if ! file_is_valid "$TEMP_DOWNLOAD" "$hash"; then
        printf '%s\n' '다운로드한 파일이 모델의 검증값과 일치하지 않습니다.' >&2
        exit 1
    fi
    mv -f "$TEMP_DOWNLOAD" "$destination"
    TEMP_DOWNLOAD=""
}

printf '%s\n' '기타·베이스 분리 모델을 내려받는 중'
MODEL_NAME='5c90dfd2-34c22ccb.th'
download "https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/$MODEL_NAME" \
    "$MODEL_DIR/$MODEL_NAME" '34c22ccb381c6f9fdbf324f04e1e2fe21aaaf293f5ded163a162697ff9a02ddd'

printf '%s\n' '일렉기타·통기타 분리 모델을 내려받는 중'
# The upstream MIT license covers architecture code. The derivative repository
# provides checkpoints but does not state a separate weight license.
MODEL_HUB='https://huggingface.co/noblebarkrr/BS-Roformer-MVSep-Mega-53-stems/resolve/0677941f9cdfd891a6bc3336229244e197035327/v1'
download "$MODEL_HUB/bs_mega_53stem_acoustic-guitar_mvsep.ckpt" \
    "$MODEL_DIR/acoustic-guitar.ckpt" 'fa386b2e7b1ea4f12b9b5c557444c0dc78648ef4ee299de2759d86457e182b3e'
download "$MODEL_HUB/bs_mega_53stem_electric-guitar_mvsep.ckpt" \
    "$MODEL_DIR/electric-guitar.ckpt" 'cd506bfce9474f91a31001967f2c4935ce4e67f643da3df20d04058da927c553'
printf '%s\n' '건반·신디사이저·브라스 분리 모델을 내려받는 중'
download "$MODEL_HUB/bs_mega_53stem_digital-piano_mvsep.ckpt" \
    "$MODEL_DIR/digital-piano.ckpt" '481c741ff36208c9b11860297ff5c9a502873662724d35a437bf64aaade890bd'
download "$MODEL_HUB/bs_mega_53stem_synth_mvsep.ckpt" \
    "$MODEL_DIR/synth.ckpt" '04749df7e2fab770a0d26bf9aa4850c1a6cd89547fc8bfe9c9d223602c0afb82'
download "$MODEL_HUB/bs_mega_53stem_brass_mvsep.ckpt" \
    "$MODEL_DIR/brass.ckpt" 'e7d7bf86a031f3253019ff9dc424485d8085946fc428ab66522c568ee17b8027'

ROFORMER_SOURCE='https://raw.githubusercontent.com/ZFTurbo/Music-Source-Separation-Training/ea7eb9c20ea0e3f94368a30fc1654b51cdd55789'
download "$ROFORMER_SOURCE/LICENSE" "$ROFORMER_DIR/LICENSE" \
    '3282dc057695ef5b9a64909a7092ca40b2c292c232580fc6ace6e5d665cc0207'
download "$ROFORMER_SOURCE/models/bs_roformer/bs_roformer.py" "$ROFORMER_CODE/bs_roformer.py" \
    'e6b3643ae040e63d77730313341109ca123c14f05f5a98b27a48e497b9ae3d70'
download "$ROFORMER_SOURCE/models/bs_roformer/attend.py" "$ROFORMER_CODE/attend.py" \
    '0459d799ade55541df2994b0becf7aec12214491360c5a06e346f6d615eaed15'

"$ENV_PYTHON" -c 'import numpy, torchaudio; from demucs.apply import apply_model'
"$ENV_PYTHON" "$SCRIPT_DIR/separate_audio.py" --check
printf '%s\n' "$READY_VERSION" > "$READY_FILE"
printf '%s\n' '음원 분리 엔진 설치를 마쳤습니다.'
