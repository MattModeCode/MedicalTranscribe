# MedicalTranscribe

A Mac app that transcribes medical recordings on the Mac itself. It labels who is speaking, adds timestamps, and never uploads audio or text. The internet is only used to download models.

Runs on macOS 14 or later, on Apple silicon and Intel.

## Using it

1. Open the app and download the recommended model.
2. Drop in an audio or video file.
3. Turn timestamps and speaker labels on or off, then copy or export the text. With both off you get plain text.

Transcripts are not saved until you export them. Always check them against the recording before clinical use.

## Models

| Model | For | Runs on | Download |
|---|---|---|---|
| Parakeet Ultra | Visits and interviews | Apple silicon (recommended), Intel (slower) | 632 MB, 671 MB on Intel |
| Parakeet Compact | Visits and interviews | Intel (recommended) | 108 MB |
| MedASR | One clinician dictating | Both | 154 MB |
| Nemotron 3 Diarization | Telling up to eight speakers apart | Both | 199 MB, 68 MB on Intel |

Every file is checked against a pinned SHA-256 before use.

## Measured results

Apple M5 Pro, three mock consultations from [PriMock57](https://github.com/babylonhealth/primock57) with both voices mixed into one track.

| | Result |
|---|---|
| One hour of audio | 7 to 9 s |
| 7.6 minute visit | 1.3 to 3.8 s |
| Word error rate, conversation | 12.6 to 13.9% |
| Words given to the right speaker | 99.6% or better |

These recordings have clean, separate voices. Expect lower accuracy from one microphone across a room. Do not use MedASR for conversations: it scored a 72% word error rate on the first of these visits.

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

- `Sources/TranscribeCore`: audio decoding, engines, speaker assignment, model downloads
- `Sources/MedicalTranscribe`: the SwiftUI app
- `Sources/mt-cli`: command line version
- `scripts`: runtime build, packaging, model manifest and icon

Apple silicon uses [FluidAudio](https://github.com/FluidInference/FluidAudio) (Core ML). Intel, and MedASR on both, use [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx).

## Licences

Models are downloaded from their publishers under their own terms: Parakeet (CC BY 4.0) and Nemotron 3 Diarization (OpenMDW 1.1). For MedASR: HAI-DEF is provided under and subject to the Health AI Developer Foundations Terms of Use found at https://developers.google.com/health-ai-developer-foundations/terms.
