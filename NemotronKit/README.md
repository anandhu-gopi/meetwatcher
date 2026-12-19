# NemotronKit
NVIDIA's Nemotron speech model and speaker model on iPhone, loaded from local files only.

Trimmed from [FluidAudio](https://github.com/FluidInference/FluidAudio) commit 7c22cc6 (Apache-2.0, see LICENSE). Changes: only the files these two models need were kept, and every download function was removed. There is no networking code in here.

- Speech, live: `StreamingNemotronMultilingualAsrManager` → `loadModels(from:)`, `setLanguage("hi-IN")`, `process(samples:)`, `finish()`
- Speakers, after the meeting: `Nemotron3Diarizer_fast` (preset `fast`)
- For the MeetWatcher app, run this from the project folder: `python3 NemotronKit/get_models.py models/fluid`. The app project picks the models up from there
- For another app: `python3 get_models.py models` (865 MB, every file checked), then copy `models/asr` and `models/diar` into the app
- The first load on a device takes longer, because iOS prepares the model for that chip. Load once before the first meeting
- Memory on an M5 Mac: 75 MB peak footprint for speech (610 MB resident), 111 MB for speakers. Not measured on an iPhone yet
- Score on the test set (main project only): `swift run -c release --package-path NemotronKit score testset models/fluid speech` (or `speakers`)

```swift
let speech = StreamingNemotronMultilingualAsrManager()
try await speech.loadModels(from: asrFolder)
await speech.setLanguage("hi-IN")
await speech.setPartialCallback { text in /* live text */ }
_ = try await speech.process(samples: chunk)   // 16 kHz mono Float, any length
let final = try await speech.finish()
```
