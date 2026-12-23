# MedicalTranscribe

A Mac app that transcribes medical recordings on the Mac itself. It labels who is speaking, adds timestamps, and never uploads audio or text. The internet is only used to download models.

Runs on macOS 14 or later, on Apple silicon and Intel.

## Installing

1. Download the zip from the [latest release](https://github.com/MattModeCode/MedicalTranscribe/releases/latest), unzip it and move the app to Applications.
2. Open it. The app is not notarized by Apple, so macOS blocks it the first time. If you trust it, go to System Settings > Privacy & Security and choose Open Anyway.

This is not a certified medical device.

## Using it

1. Open the app and download the recommended model.
2. Drop in an audio or video file.
3. Click any paragraph to correct it. Click a speaker label to name that person or to change who said a paragraph.
4. Turn timestamps and speaker labels on or off, then copy, or export as text or Word. With both off you get plain text.

Every transcript is saved automatically. Sort them into folders, search names and text, and select several to move, export or delete together. Always check transcripts against the recording before clinical use.

Saved transcripts are unencrypted JSON files in the app's private container on this Mac, so keep FileVault on. Time Machine backs them up. Recordings are not copied or kept.

## Models

| Model | For | Runs on | Download |
|---|---|---|---|
| Cohere Transcribe 2.0 Nano | Visits and interviews, most accurate | Apple silicon (recommended) | 510 MB |
| Parakeet Ultra | Visits and interviews, fastest on Apple silicon | Both (slower on Intel) | 632 MB, 671 MB on Intel |
| Parakeet Compact | Visits and interviews | Intel (recommended) | 108 MB |
| MedASR | One clinician dictating | Both | 154 MB |
| Nemotron 3 Diarization | Telling up to eight speakers apart | Both | 199 MB, 68 MB on Intel |

Every file is checked against a pinned SHA-256 before use.

## Measured results

Apple M5 Pro, eight mock consultations from [PriMock57](https://github.com/babylonhealth/primock57) with both voices mixed into one track. Five of them were set aside and only used for the final check.

| | Cohere Transcribe 2.0 Nano | Parakeet Ultra |
|---|---|---|
| One hour of audio | 12 to 14 s | 6 to 9 s |
| 7 to 14 minute visit | 1.7 to 3.4 s | 1.2 to 3.8 s |
| Word error rate, five unseen visits | 10.3% (6.8 to 14.7%) | 11.6% (7.5 to 16.0%) |
| Words given to the right speaker | 99.2% or better | 98.8% or better |

Word error rate uses the Whisper English normalizer against the published human transcripts. Those transcripts have mistakes of their own: on the first three visits, four different models agreed with each other and against the human transcript on 7% of words. For comparison, the best cloud service on the [Open Medical ASR Benchmark](https://github.com/Omi-Health/medical-STT-eval), which includes this dataset, scores 7.2%.

These recordings have clean, separate voices. Expect lower accuracy from one microphone across a room. Do not use MedASR for conversations: it got most words wrong on the first of these visits.

The Intel version has only been run under Rosetta on Apple silicon, where the same 7.6 minute visit took 12 to 38 s depending on load, with a 16.9% word error rate. Speed on a real Intel Mac has not been measured.

## Building

Needs Xcode 26 and CMake (`brew install cmake`).

```bash
./scripts/build-app.sh
```

The first run compiles the speech runtime and takes several minutes. The app lands in `dist/`. It is signed for local use only; to share it, set `SIGN_IDENTITY` to a Developer ID Application certificate and notarize the zip.

```bash
swift test
```

`mt-cli` runs the same engine from the command line: `swift run -c release mt-cli recording.m4a --plain`.

## Layout

- `Sources/TranscribeCore`: audio decoding, engines, speaker assignment, saved transcripts, model downloads
- `Sources/MedicalTranscribe`: the SwiftUI app
- `Sources/mt-cli`: command line version
- `scripts`: runtime build, packaging, model manifest and icon

Apple silicon uses [FluidAudio](https://github.com/FluidInference/FluidAudio) (Core ML). Intel, and MedASR on both, use [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx).

## Licences

Models are downloaded from their publishers under their own terms: Cohere Transcribe 2.0 Nano (Apache 2.0), Parakeet (CC BY 4.0) and Nemotron 3 Diarization (OpenMDW 1.1). For MedASR: HAI-DEF is provided under and subject to the Health AI Developer Foundations Terms of Use found at https://developers.google.com/health-ai-developer-foundations/terms.

Licences for the libraries inside the app are in [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt).
