# FretFlow chord recognition accuracy on GADA

[한국어](ACCURACY.md)

## 0.6.0 evaluation · 2026-12-10

The same GADA archive and first-confirmed-chord procedure were used to reevaluate 3,449 electric guitar recordings.

| Version | Correct | Wrong | Missed | Accuracy |
| --- | ---: | ---: | ---: | ---: |
| 0.5.2 | 3,128 | 270 | 51 | 90.69% |
| 0.6.0 | 3,181 | 236 | 32 | **92.23%** |

Correct E detections rose from 211/256 to 227/256. E misidentified as Eadd9 fell from 34 to 16 clips. Three previously correct clips regressed, two Am and one G. The false detection count for bass single notes stayed at 154/550. The 0.6.0 comparison covers the electric and bass recordings from the ZIP. The eight acoustic demos are reported for 0.5.2 below.

Median server analysis time on the same Mac fell from 0.151 ms to 0.051 ms per audio window. This timing excludes microphone input and display latency.

## 0.5.2 evaluation · 2026-11-30

The installed **FretFlow 0.5.2** returned the correct first confirmed chord on **3,133 of 3,457 recordings (90.63%)**. Version 0.5.1 scored 81.40% under the same procedure, a gain of **9.23 percentage points** in 0.5.2. Electric guitar accuracy was **90.69%**, and the acoustic demo result was **5 of 8 recordings (62.50%)**.

## Evaluation data

- The evaluation read all 3,999 WAV files in the authors' `data_repaired.zip`: 3,449 chord recordings from eight electric guitars and 550 bass single notes. The archive contained no acoustic WAVs, so eight acoustic recordings from the authors' demo page were added. [GADA project](https://gingerpianist.github.io/GADA_demo_page/) · [Original archive](https://drive.google.com/file/d/1yAnUh0Txv7RzXawuUQVIIUR5VtuIA1Nv/view)
- Ground truth came from the chord name in each filename, covering 14 major and minor labels. Bass single notes were scored separately for false chord detections. The authors recorded electric and bass guitars via direct input (DI) and acoustic guitars with a condenser microphone. [GADA paper](https://gingerpianist.github.io/GADA_demo_page/GADA_Paper.pdf)
- Of the 28 demos used in the earlier exploratory check, 20 electric recordings were byte-for-byte matches for files in the archive and were counted once. With those 20 excluded, 0.5.2 still scored **3,109/3,429 (90.67%)** on electric guitar. The other eight demos are the acoustic subset in this report.

The earlier exploratory score of **26/28** used windows aligned around the estimated onset. With the app's window spacing starting at the beginning of each file, the same 28 recordings yielded **24/28** correct.

## Procedure

1. The benchmark ran the `FretServer` from the installed 0.5.2 app. For comparison, the 0.5.1 server was built in Release mode from source commit `32396b5`. Both servers received the same recordings in the same order.
2. Input was mono PCM with the original gain. Starting at the beginning of each file, the benchmark used the app's linear resampling method to form 8,192-sample windows (about 372 ms) at 22,050 Hz. Each window advanced by 2,048 samples (about 93 ms) and was sent over a local TCP connection.
3. The confirmation state was reset for each file. The **first chord returned in two consecutive windows** was scored. The cutoff was 1.25 seconds after the estimated onset or the end of the file, whichever came first. Onset was the first 128-sample block whose RMS exceeded 15% of that file's peak block RMS.
4. A **correct** result matched both root and chord type. A **wrong** result confirmed a different chord first. **No detection** means that no chord was confirmed before the cutoff. Accuracy includes all wrong results and missed detections in its denominator.

## Overall results

| Version | Recordings | Correct | Wrong | No detection | Accuracy |
| --- | ---: | ---: | ---: | ---: | ---: |
| 0.5.1 | 3,457 | 2,814 | 459 | 184 | 81.40% |
| **0.5.2** | **3,457** | **3,133** | **273** | **51** | **90.63%** |

### 0.5.2 by recording type

| Recording type | Recordings | Correct | Wrong | No detection | Accuracy |
| --- | ---: | ---: | ---: | ---: | ---: |
| Electric | 3,449 | 3,128 | 270 | 51 | 90.69% |
| Acoustic | 8 | 5 | 3 | 0 | 62.50% |

A chord was confirmed on **3,406/3,457 recordings (98.52%)**. Of these, **3,133/3,406 (91.98%)** were correct. The mean of the 14 chord accuracies, giving each chord equal weight, was **90.77%**.

Among correct detections, the median **audio time** from estimated onset to confirmation was **363 ms** and the 90th percentile was **470 ms**. This was calculated from sample times and excludes the physical microphone and screen display delays.

## 0.5.2 results by chord

| Expected chord | Recordings | Correct | Wrong | No detection | Accuracy |
| --- | ---: | ---: | ---: | ---: | ---: |
| A | 268 | 237 | 24 | 7 | 88.43% |
| Am | 274 | 234 | 34 | 6 | 85.40% |
| B | 219 | 217 | 1 | 1 | 99.09% |
| Bm | 221 | 199 | 22 | 0 | 90.05% |
| C | 268 | 257 | 10 | 1 | 95.90% |
| Cm | 220 | 197 | 13 | 10 | 89.55% |
| D | 266 | 241 | 24 | 1 | 90.60% |
| Dm | 267 | 227 | 39 | 1 | 85.02% |
| E | 256 | 211 | 43 | 2 | 82.42% |
| Em | 267 | 245 | 15 | 7 | 91.76% |
| F | 224 | 202 | 17 | 5 | 90.18% |
| Fm | 221 | 199 | 14 | 8 | 90.05% |
| G | 265 | 252 | 12 | 1 | 95.09% |
| Gm | 221 | 215 | 5 | 1 | 97.29% |

### Most common errors

| Expected chord | First confirmed result | Count |
| --- | ---: | ---: |
| E | Eadd9 | 34 |
| Dm | Asus4 | 32 |
| Am | Esus4 | 24 |
| D | Asus4 | 23 |
| Bm | B | 14 |

From 0.5.1 to 0.5.2, `C → Cmaj7` fell from **64 to 5** cases and `G → Gmaj7` fell from **86 to 12**. `E → Eadd9` rose from **29 to 34**. The three acoustic errors were one `C → Cmaj7` and two `Dm → Bbmaj7` cases.

## 0.5.2 results by guitar model

| Guitar model | Recordings | Correct | Wrong | No detection | Accuracy |
| --- | ---: | ---: | ---: | ---: | ---: |
| ArgSG | 436 | 373 | 57 | 6 | 85.55% |
| EpiSG | 161 | 137 | 22 | 2 | 85.09% |
| EpiSG2 | 421 | 364 | 43 | 14 | 86.46% |
| Gretsch | 422 | 395 | 23 | 4 | 93.60% |
| HBBTT | 420 | 380 | 25 | 15 | 90.48% |
| HBLP | 421 | 402 | 17 | 2 | 95.49% |
| HBStrat | 701 | 658 | 37 | 6 | 93.87% |
| HBTE52 | 467 | 419 | 46 | 2 | 89.72% |
| TBJ0BS | 4 | 2 | 2 | 0 | 50.00% |
| VintageV300VSB | 4 | 3 | 1 | 0 | 75.00% |

## False chord detections on bass single notes

A separate check counted any chord confirmed on a bass single note as a false detection. Version 0.5.2 reported a chord on **154 of 550 single notes (28.00%)**.

| Version | Single notes | No chord confirmed | False chord | False chord rate |
| --- | ---: | ---: | ---: | ---: |
| 0.5.1 | 550 | 400 | 150 | 27.27% |
| 0.5.2 | 550 | 396 | 154 | 28.00% |

## Limitations

The overall score is dominated by directly recorded electric guitar major and minor chords. The acoustic subset contains four recordings from each of two guitars, so it cannot establish accuracy on a user's microphone. The evaluation does not measure physical capo placement, chord transitions, playing with an audible metronome, or recognition of played seventh, suspended, and add9 chords.

## Reproduction

The evaluation ran on **macOS 15.8.1 / Apple Silicon / Python 3.11.0 / NumPy 2.4.6**. NumPy is needed for the benchmark only. Download the original archive above and save the eight WAV files in the GADA demo's **Acoustic guitars** table to one folder using their original filenames. Run the command below from the repository root. [Benchmark script](../scripts/benchmark_gada.py)

```sh
python3 -B scripts/benchmark_gada.py /path/to/data_repaired.zip \
  --server "$HOME/Applications/FretFlow.app/Contents/MacOS/FretServer" \
  --demo-dir /path/to/acoustic-demo-wavs \
  --output /tmp/fretflow-gada-v052.csv
```

The CSV records the filename, ground truth, first confirmed result, outcome, and confirmation time for each recording. To reproduce the 0.5.1 comparison, point `--server` to the Release `FretServer` built from commit `32396b5`.

- Original archive SHA-256 `89e3692889c039baea7c7c69ef2518b1429165b99269590be48223a80e73809d`
- Evaluated 0.5.2 server SHA-256 `85b0580893b8cd80a991c0e5a15b546183059f8cdee26816390af6de7b3f6dfe`
