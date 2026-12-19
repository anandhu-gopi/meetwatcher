# How much can Apple do for us?

**Short answer, 19 Dec 2026:** use Apple for English speech, word times, "check this word" marks, recording and playback.
Keep our own models for Hindi and for telling voices apart, because Apple has neither offline. Keep Gemma for the notes.
Apple's on-device language model runs on an iPhone 17, but it refuses most Hindi-English meetings.

Target phone: iPhone 17. Tested = run on this Mac (macOS 26.4, SDK 26.5). Nothing here has run on an iPhone. Apple's docs are for iOS 27.

| Job | Apple's API | Offline? | iPhone 17? | What our test showed | Decision |
|---|---|---|---|---|---|
| Live words, English | `SpeechTranscriber`, fast setting | Yes, once its file is on the phone | Likely, unproven | Words appear **0.7–0.8 s** after they are said | **Apple** |
| Finished text, English | `SpeechTranscriber`, normal setting | Same | Same | **1.7%** of words wrong on 9 minutes of robot-voice meetings. About 3–4 s behind | **Apple** |
| Long recordings | `SpeechAnalyzer` | Yes | Same | 30 minutes went through in 21 s, nothing missing. No time limit found | **Apple** for English, **ours** for Hindi |
| Time of each word | `audioTimeRange` | Yes | Same | Every word had one, but **it includes the pause before the word** (see below) | **Apple** for English, **ours** for Hindi |
| Hindi, and Hindi mixed with English | None usable offline | No | No | Hindi is missing or needs a download, and Apple takes one language at a time | **Ours** (Nemotron) |
| Malayalam, Tamil, Telugu, Kannada | None | No | No | Nemotron can't write them either: its word list has no letters for them | **Ours, later** (see Languages) |
| Hints for names | `contextualStrings` | Yes | Same | **Ignored** by `SpeechTranscriber`: same text with and without hints | **Ours**: match against the names typed in |
| Spelling suggestions | `NSSpellChecker`, on iPhone `UITextChecker` | Yes | Likely, unproven | Fixes typing mistakes (5 of 5). Finds few speech mistakes: it flagged 2 of 580 words, both misheard names, and guessed both wrong | **Both:** Apple finds the unknown word, our list of typed names suggests the right one, the user accepts or rejects |
| Marking doubtful words | `transcriptionConfidence`, `alternativeTranscriptions` | Yes | Same as speech | Marks 9 of 15 wrong words, and 12 of 445 right ones by mistake | **Apple** finds the word, the user decides |
| Telling voices apart | None | – | – | Nothing in the 26.5 SDK or the iOS 27 docs | **Ours** (Nemotron-3-Diarization) |
| Written summary | `FoundationModels` | Yes | English only, with Apple Intelligence on | English: as good as Gemma. Hindi-English: it refuses, or makes mistakes | **Ours** (Gemma), one model for both languages |
| To-dos and decisions | `FoundationModels` | Yes | Same | English: about as good as Gemma, with the same questions. Hindi-English: refused 10 of 13 meetings | **Ours** (Gemma, with our checks; rules as backup) |
| Recording, saving, calls, playback | `AVAudioEngine`, `AVAudioSession`, `AVAudioPlayer` | Yes | Yes | Already used. Not tested here | **Apple**, plus our restart timer |

## The three tests

**1. Summary and to-dos: Apple against Gemma.** Both got the same instructions, worked example and four questions (tasks, decisions,
dropped ideas, summary). One run each. For Apple the example had to be translated to English, because it refuses Hindi.

| | Apple | Gemma 4 E2B |
|---|---|---|
| English practice meeting: 4 to-dos | 4 found, plus 1 outdated and 1 false | 4 found, plus 1 outdated |
| Same, after our checks | 3 right. Apple had the testing right, but our check moved it to the wrong person | **All 4 right** |
| After our checks: 3 decisions, 1 dropped idea, 1 open question | found 3, 0 and 1 | found 1, 1 and 0 |
| Two real recordings in English, 2 to-dos each | All found | All found |
| 13 Hindi-English meetings | **Refused the to-do question in 10.** The practice meeting got through: wrong owners, and the dropped idea came back as a task | Answered all |
| 4 of those with the Hindi letters turned into English ones | All answered, but with wrong or invented tasks ("Send 4500 tweets to Philadelphia") | Not needed |
| Time on this Mac, English | 4–9 s | 2–5 s |
| App size | Nothing | 2.84 GB |
| Longest text at once | 4,096 tokens, about 15–20 minutes of talk | 5,000 tokens, then it reads in parts |

It needs Apple Intelligence: [iPhone 15 Pro, iPhone 16 or later](https://support.apple.com/en-us/121115), so an iPhone 17 has it, but Hindi is not on its
list and the user can turn it off. Not worth building now: Gemma does both languages. **Later it could do English meetings without the 2.84 GB file**, as a
second `NotesModel` (in [Gemma.swift](../MeetEngine/Sources/MeetEngine/Gemma.swift)). Three things to know then:
- Put a limit on every list it fills. Without one it repeated itself for 67 s and failed.
- Its safety filter blocked our "dropped ideas" question in all 6 tries, even on harmless meetings. It answered when asked for plain text.
- It copied from our worked example: "Lunch was good, and there is still no decision on parking" ended up in a real meeting's summary, and our check let it through.

An earlier test with a simpler prompt made Apple look worse at to-dos. This one replaces it.

**2. Spell-check.** Apple's speech mistakes are mostly real English words ("referral" became "refill"), so a spell checker sees nothing wrong:
0 found in 460 words of practice meetings. It does catch odd names, but guesses badly ("Dakachi" became "Dakota"). So the suggestion must come from the names typed in.
- **Keep it away from Hindi in English letters:** it broke good words ("dega" became "mega").
- It fixed 5 of 5 typing mistakes, so it is also useful while the user edits.
- These numbers come from two small tests on this Mac. Not checked on an iPhone.

The recogniser itself finds more: it says how sure it is of each word, and offers other guesses. The right word was there
for 6 of the 16 clips with a mistake. **Also mark a word when its confidence is below 0.6, and offer Apple's other guesses and the typed names.**
Asking for the guesses did not slow the live words.

**3. Fastest live words.** Seconds after a word was said, on 17 s of the user's voice and 40 s of a practice meeting:

| Setting | Usually | Slowest tenth | Finished text, words wrong |
|---|---|---|---|
| `SpeechTranscriber`, normal | 3.5–4.2 s | 5–11 s | **1.7%** |
| Same, with `volatileResults` | 2.0–2.7 s | 3.5–4.0 s | 1.7% |
| Same, with `fastResults` too | **0.7–0.8 s** | **1.1–1.8 s** | 2.6% |
| `DictationTranscriber` | 0.2–0.4 s | 0.6–0.8 s | 16% |

**Use two: the fast one to show, the normal one to keep.** They must be two separate `SpeechAnalyzer`s. Sharing one slowed the fast words to 2.1 s.
Dictation is quicker but drops whole phrases. `SFSpeechRecognizer` was not run: it needs a permission pop-up, and Apple says dictation uses
[the same on-device models](https://developer.apple.com/documentation/speech/dictationtranscriber).

## Languages

| Language | Apple offline | Use instead |
|---|---|---|
| English (India) | **Yes** | – |
| Hindi | Speech: no. Dictation lists it on the Mac, but the file is not installed and it is missing from [Apple's iOS list of on-device dictation](https://www.apple.com/ios/feature-availability/) | Nemotron (in the app) |
| Malayalam, Tamil, Telugu, Kannada | No | AI4Bharat IndicConformer, one model per language ([Malayalam](https://huggingface.co/ai4bharat/indicconformer_stt_ml_hybrid_ctc_rnnt_large)). MIT licence, 523 MB each before shrinking. Not tried, and no iPhone version found |

NVIDIA's [model card](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b) lists Hindi, but none of those four.

## The one thing that could break this on the phone

**Apple's English is a file the phone must already have, and an app cannot ship it.** If it is missing, the app quietly falls back to Nemotron. The file is
[shared between apps](https://developer.apple.com/documentation/speech/assetinventory), and Apple says [Notes and Voice Memos use the same speech API](https://developer.apple.com/videos/play/wwdc2025/277/).
So try this first on the friend's phone: record something in English in Voice Memos and open its transcript. Whether that fetches
Indian English is a guess. Our app logs `Apple's English on this phone: true` when it is there.

If that fails, the only other way is a button in our app that downloads it once. That bends the "never uses the network" promise, so it is the user's call.

## Two things our code must do around Apple's speech

- **Wait for Apple to be ready.** Apple's text was lost when Stop came too early (a short recording or a busy device). Fixed in the app now, tested on the Mac only.
  Nemotron stays as the backup.
- **Cut the pause off each word.** Apple counts the silence before a word as part of it, so the first word of a turn went to the previous speaker
  in 22 of 32 turns. With a small change it was 0. Backend was sent it; **not in the app yet**.

## New Speech framework or the old one?

| | New: `SpeechAnalyzer` + `SpeechTranscriber` (iOS 26) | `DictationTranscriber` (iOS 26) | Old: `SFSpeechRecognizer` (iOS 10) |
|---|---|---|---|
| Best for | Meetings, distant voices, long recordings | Phones too old for the new one, custom words | iOS 25 and older |
| Limits | No hints, 30 language variants, not on every phone | Less accurate | [Plan for one minute](https://developer.apple.com/documentation/speech/sfspeechrecognizer). May use the network unless told not to |

- `AssetInventory` fetches language files. We only ask what is there. `AnalysisContext` carries name hints, which [only dictation uses](https://developer.apple.com/documentation/speech/analysiscontext/contextualstrings).
- `SpeechDetector` only tells speech from silence, to save battery. It can drop quiet speech, so leave it out.
- **iOS 27** adds [three helpers](https://developer.apple.com/documentation/updates/speech) that feed sound in from the mic or a file. We don't need them: our file on disk comes first. No speech session was found in the WWDC 2026 list.

## Practical limits

| | |
|---|---|
| iOS version | 26 for Apple's English. The app still runs from iOS 17, with Nemotron |
| Phones | Apple gives no list, only [`isAvailable`](https://developer.apple.com/documentation/speech/speechtranscriber/isavailable). [Developers report](https://developer.apple.com/forums/thread/806765) iPhone 12 and later (read in search results only; the page would not open). False in the simulator |
| Several at once | Apple limits it by phone and throws `insufficientResources`. Two worked on the Mac |
| Privacy | `SpeechAnalyzer` works on the phone only. No sound leaves it |
| Permissions | Microphone. On the Mac `SpeechAnalyzer` ran with no speech permission, but [Apple asks for `NSSpeechRecognitionUsageDescription`](https://developer.apple.com/documentation/bundleresources/information-property-list/nsspeechrecognitionusagedescription) in any app that uses Speech. Ours has it now |
| App Store | [Ask before recording and show that it is on (2.5.14). Tell the user the size before any first-launch download (4.2.3)](https://developer.apple.com/app-store/review/guidelines/) |

**Unknown until the iPhone test:** battery, heat, speed, whether two run at once, and whether it goes on with the screen locked.

## A swappable speech layer: we already have it

`SpeechModel` in [Models.swift](../MeetEngine/Sources/MeetEngine/Models.swift) is the `SpeechRecognitionProvider` you asked for. `NemotronSpeech` and
`EnglishSpeech` both fit it, and the rest of the app can't tell which one runs. Keep it; don't add a second layer.

```swift
public protocol SpeechModel: Sendable {
    func load() async throws
    func isHere() async -> Bool                            // is it on this phone?
    func begin() async throws
    func hear(_ samples: [Float]) async throws -> [Word]   // every word so far, with times
    func sure() async -> Double                            // up to which second it won't change
    func end() async throws -> [Word]
}

// Malayalam later is one new type and one line where the model is chosen:
actor MalayalamSpeech: SpeechModel { /* IndicConformer */ }
```

## For later: memory

The 4 GB limit is parked. On the Mac, Apple's speech model sits in Apple's own process (about 100 MB), not in ours. Gemma used about 1.6 GB while working.

## How far to trust the numbers

- The accuracy numbers come from Mac voices reading English with Indian accents. Real rooms will be worse. Compare the rows; don't quote the percentages.
- Only two short real recordings were used, with nobody's notes of what was said.
