# MeetWatcher

An iPhone app that takes meeting notes. Put the phone on the table and talk, in English or in Hindi mixed with English.
You see the text live. After you press Stop, you see who said what, the to-dos with their owner and day, the decisions and a short summary.
Tap anything to fix it, or to hear that moment again.

**Nothing leaves the phone.** The models run on the phone, the app has no code that sends or downloads anything, and recordings are kept out of iCloud backup. It works in airplane mode.

## Run it

You need a Mac with **Xcode 26** (we use 26.6), an iPhone with iOS 17 or later, 15 GB free on the Mac and 8 GB on the iPhone. It is made for the iPhone 17.

**1. Get the three models (3.7 GB).** They are too big for GitHub. In Terminal, in this folder:

```bash
mkdir -p models/gemma
```
```bash
python3 NemotronKit/get_models.py models/fluid
```
```bash
curl -L -o models/gemma/gemma-4-E2B-it-Q4_0.gguf https://huggingface.co/ggml-org/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_0.gguf
```

The second command gets the speech and the speaker model and checks every file. If you have our zip, copy its `models` folder here instead. You should now have:

| Folder | What | Size |
|---|---|---|
| `models/fluid/asr/` | speech model: `encoder_v2.mlmodelc`, `decoder_joint.mlmodelc`, `tokenizer.json` and others | 0.67 GB |
| `models/fluid/diar/` | speaker model: `Nemotron3Diarizer_fast.mlmodelc`, `config.json` and two `.bin` files | 0.20 GB |
| `models/gemma/` | `gemma-4-E2B-it-Q4_0.gguf`, which writes the notes. Don't rename it | 2.84 GB |

**2. Sign.** Open `App/MeetWatcher.xcodeproj`. Click the blue MeetWatcher icon, then **Signing & Capabilities**, and pick your **Team**. If Xcode refuses the bundle ID, change `app.meetwatcher` to something of your own.

**3. Make it fast.** In **Product > Scheme > Edit Scheme > Run**, set **Build Configuration** to **Release**. Debug is much slower.

**4. Run.** Connect the iPhone, pick it at the top and press **Run**. Open the app and wait for **Ready**.

- If it says **Sample meeting**, the speech or speaker model isn't in its folder.
- If the app closes while it writes the notes, the phone has too little memory for Gemma. Delete the `.gguf` file, keep the `models/gemma` folder and press Run again. Simple rules then find the to-dos, and there is no summary.

## Swap a part

Every model is chosen in one place: [Parts.swift](MeetEngine/Sources/MeetEngine/Parts.swift). To try another one, write a type for its protocol, all in [Models.swift](MeetEngine/Sources/MeetEngine/Models.swift), and put it there. Nothing else has to change. [PartsTests.swift](MeetEngine/Tests/MeetEngineTests/PartsTests.swift) has a tiny example of each.

| Part | Now | Our code, in `MeetEngine/Sources/MeetEngine/` | Protocol | What yours has to do |
|---|---|---|---|---|
| Listening | iPhone microphone | `Audio.swift` | `AudioSource` | Add the sound to a file as it comes in: 16 kHz, 16-bit, mono |
| What was said, Hindi + English | NVIDIA Nemotron 3.5 | `Nemotron.swift` | `SpeechModel` | Return every word so far with its start and end time |
| What was said, English | Apple's own (iOS 26), with Nemotron for the live words | `AppleSpeech.swift` | `SpeechModel` | The same. Set it to `nil` and the one above does English too |
| Who said it | NVIDIA Nemotron 3 Diarization | `Nemotron.swift` | `SpeakerModel` | Every 80 ms, say how likely each of 8 voices is |
| To-dos, decisions, summary | Google Gemma 4 E2B | `Gemma.swift` | `NotesModel` | Return tasks, decisions and ideas, each with the number of the line it came from, and a summary. Our code drops what the meeting doesn't back up. Set it to `nil` for the simple rules |

To try your part on a Mac with a recording, without the iPhone (the last words are the people's names):

```bash
GEMMA=1 swift run -c release --package-path MeetEngine tryit models/fluid meeting.wav 1 Rahul Priya
```

## Known problems

- **The first opening is slow.** The phone prepares the models once. On our Mac that took 14 seconds for speech and 34 for speakers, and the iPhone will probably need longer. You can already record: the text catches up.
- **This version hasn't run on a real iPhone yet,** only on a Mac and in the simulator. Gemma is the biggest question on phones with 4 GB of memory, like the iPhone 13.
- **Keep the app open until the notes are there.** If iOS stops it halfway, the recording is safe and **Try again** finishes the notes.
- **Two people with similar voices can become one person.** You can change who said a line.
- **Names and English words inside Hindi are often misheard.** In our test on real conversations, about 1 word in 5 was wrong.
- **The English choice only shows on iOS 26 when Apple's English is already on the phone.** The app never downloads it. Without it, Nemotron does English too.
- **Other languages don't work.** We only tested Hindi and English.

## Credits and licences

| What | From | Licence |
|---|---|---|
| Speech and speaker models | [NVIDIA Nemotron 3.5](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b) and [Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization), in the iPhone versions by FluidInference ([speech](https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML), [speakers](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml)) | [OpenMDW 1.1](https://openmdw.ai/license/1-1/) |
| Notes model | [Google Gemma 4 E2B](https://huggingface.co/google/gemma-4-E2B-it), in the [small version by ggml-org](https://huggingface.co/ggml-org/gemma-4-E2B-it-GGUF) | Apache 2.0 |
| `NemotronKit/` | Cut down from [FluidAudio](https://github.com/FluidInference/FluidAudio) | Apache 2.0, see [LICENSE](NemotronKit/LICENSE) |
| `MeetEngine/llama.xcframework` | [llama.cpp](https://github.com/ggml-org/llama.cpp), which runs Gemma | MIT, see [LICENSE](MeetEngine/llama.xcframework/LICENSE) |
| Test conversations | [Indic DiarBench](https://huggingface.co/datasets/sarvamai/indic-diarbench) by Sarvam AI, see [CREDITS.md](testset/CREDITS.md) | CC BY 4.0 |
