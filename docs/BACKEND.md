# Backend design

"Backend" here means everything behind the screens. It all runs on the iPhone: there is no server.
The UI talks to one object, `MeetingEngine`, and never touches a model.

Status, 19 Dec 2026: **the app works end to end in the simulator** with the real models: recording file, live text, speakers,
notes. The engine is `MeetEngine/` (`LocalEngine`). Not built: marking doubtful words. Not tested: the mic, a real iPhone.
To feed the app a recording instead of the mic, launch it with `-play /path/file.wav`; `-sample YES` brings back the sample meeting.
Numbers marked **target** have not been measured on a phone.

**The test iPhone has 4 GB of memory** (an iPhone 13 on iOS 27.2.1, measured by the friend: 3.58 GB usable). iOS usually lets one app use about half of
that, so plan for **2 GB at most**, and have the test app print the real limit with `os_proc_available_memory()`. Everything below
is built to fit, except Gemma 4 E2B (2.84 GB), which finds the notes: nobody has measured it on that phone yet.

## 1. One line of speech, start to finish

At 02:17 Priya says: *"launch 22 March kar dete hain"*. Earlier, everyone had agreed on 15 March.

| Step | What happens | Result |
|---|---|---|
| 1 | Mic audio is saved to disk | 02:17–02:24 |
| 2 | Nemotron writes the words about a second behind | `लॉन्च बाईस मार्च` (grey, still growing) |
| 3 | At the pause the line is final | `लॉन्च बाईस मार्च कर देते हैं` (black) |
| 4 | After Stop: whose voice is it? | Priya |
| 5 | Gemma finds the decision and names the line it came from | decision · "launch 22 March कर देते हैं" · quote · 02:17 |
| 6 | Code checks the item against the transcript | `बाईस` = 22, `march` = March: both really said, so keep it |
| 7 | Code spots the older "Launch on 15 March" | one decision: **22 March** (changed from 15 March) |

Steps 1–3 run during the meeting. Steps 4–7 run after Stop.

## 2. What the tests showed

**Real speech decides.** 125 clips, 30 minutes, human-checked Hindi-English conversation (`testset/`, from Sarvam's Indic
DiarBench, CC BY 4.0). No hints were used. Run `bench/.venv/bin/python testset/score.py` to repeat it.

| Model | Words wrong | Numbers and dates right (133) | Numbers and dates nobody said |
|---|---|---|---|
| Nemotron 3.5, Hindi fine-tune | **19%** | 86% | **5** |
| Nemotron 3.5, original | 22% | 86% | 8 |
| Nemotron 3.5, original, live (1.12 s behind) | 21% | **87%** | 9 |
| **Nemotron 3.5, original, live, iPhone build (`NemotronKit`)** | **22%** | **87%** | 9 |
| **Same, as the app now runs it** (picks the language itself, hears English twice) | **21%** | **88%** | 11 |
| AksharSTT v4 | 31% | 74% | 23 |
| Shruti | 31% | 73% | 28 |

Speakers, 8 conversations of 4 minutes with 3-4 people: NVIDIA's Nemotron-3-Diarization gave 97% of talk time to the right
person and found the right number of people in 7 of 8. Its iPhone build (`NemotronKit`) gave 95%, also 7 of 8.

1. **Nemotron replaces both speech models.** Its live text is as good as its final text, so no second pass is needed.
2. **Everything here ran on the Mac, the iPhone build included.** Nothing has run on an iPhone yet. AksharSTT v4 stays as the
   fallback until it has.
3. **Name hints are untested on Nemotron.** On the earlier robot-voice test they lifted AksharSTT from 81% to 93%, but only
   with names **in Devanagari**. Never hint months: they made models hear "january" in "engineering".
4. **Qwen3-ASR is out.** It needs 1.5 GB against about 0.6 GB and did not beat AksharSTT on the robot voice. It was never scored
   on real speech. The robot-voice scores did not predict real speech for AksharSTT, so they are no longer used to choose.
5. **Never tell Nemotron "this is Hindi".** It then writes English as `आई विल फिनिश`. Left to choose, it writes full English sentences in
   English, but keeps the script it started with. So a second listener, set to English, hears again every phrase that came out as English
   in Hindi letters (`Lines.isEnglishInHindiLetters`). English inside a Hindi sentence still comes out in Devanagari. Starting it afresh
   after every gap was tried first and dropped: it swallowed words.
6. **Apple's recogniser is in for English, out for Hindi.** It knows no Hindi offline and takes one language at a time. On the user's own
   English recordings it gets dates and times right where Nemotron does not ("December 19th", "at 530"). So the user picks English or
   Hindi + English before recording. English uses both, see section 4.
7. **Nemotron writes English in Devanagari** (`फ्राइडे`, `फाइव हंड्रेड`). The checks in section 6 now read both. Before that
   change they found only 59 of 87 spoken numbers in its text; now 80 (AksharSTT's text: 77).

**To solve, if hints help:** the user types "Priya", but the hint must be `प्रिया`. Apple's built-in conversion gets it wrong
(`प्रिय`, `नॆह`, `रहुल्`). Use a table of common Indian names plus simple rules, and show the result so it can be corrected.

## 3. The two halves

```
DURING THE MEETING  (no graphics chip, so it should work with the screen locked)

 mic ─► 16 kHz mono ─┬─► audio.pcm on disk (the source of truth)
                     └─► speech model ─► live text, 1-3 s behind

AFTER STOP  (one model at a time)

 1 finish text      the last second or two, then free the speech model if it can be freed
 2 label speakers   on the whole file ─► who spoke when
 3 split lines      two voices in one line ─► cut it at the change, using the word times (no second transcription)
 4 find notes       code finds tasks, decisions and dropped ideas, checks them, and shows them at once
```

**If the phone falls behind or gets hot**, the audio is already on disk. Text catches up from there after Stop. Nothing is lost.

**Why the notes model never runs during the meeting.** iOS blocks graphics-chip work while the screen is locked, and there is no
memory for it next to the speech model. After Stop the app keeps the screen awake.

**Gemma finds the notes, after Stop only.** Code then checks every one of them. Section 5 says how.

### Time budget after Stop (5-minute meeting, all targets)

| Step | Target |
|---|---|
| Finish text, free the speech model | 3 s |
| Label speakers | 12 s |
| Split lines, find and check notes | under 1 s |
| **Notes on screen** | **about 16 s** |

On the Mac, notes came 0.4 to 3.3 s after Stop for meetings of 1.5 to 4 minutes.

## 4. Models

| Job | Model | Memory | Runs through | When in memory |
|---|---|---|---|---|
| Speech, live and final | Nemotron 3.5 ASR 0.6B, 636 MB of files | on the Mac: 75 MB counted against the app, 610 MB with the model files it maps in. 50x faster than speech there | `NemotronKit` | meeting |
| Fallback speech | AksharSTT v4, 29.5 MB | about 80 MB, **never freed** (Cactus has no unload) | Cactus C library | only if Nemotron fails on the phone |
| Speech, English meetings | Apple `SpeechTranscriber` en-IN, part of iOS 26, plus Nemotron | outside the app | `Speech` | meeting |
| Speakers | Nemotron-3-Diarization "fast", 199 MB of files | about 110 MB on the Mac | `NemotronKit` | step 2 |
| Find the notes, write the summary | Gemma 4 E2B, 2.84 GB file | **not measured on a phone yet** | `llama.xcframework` (no network functions in it) | after the speakers, then freed |
| Check the notes | none, plain Swift | none | `MeetCore` | always |

**Notes and summary (`GemmaNotes`).** Gemma reads the finished transcript once and answers four questions: tasks, decisions, dropped or open
ideas, summary. Each answer names the line it came from. `ModelNotes` looks that line up, and `NoteChecker` and `SummaryChecker` remove
every name, number or date nobody said. The transcript is on screen meanwhile. Pressing Start stops Gemma, and it reads that meeting again
after the recording. Without the Gemma file, or when it fails, the phrase rules (`NoteFinder`) find the notes and there is no summary. On
the Mac it took about 3.5 s for recordings of 15 to 45 s. **Open:** on a 4 GB phone the speech and speaker models probably have to be
freed first.

**Mac test build.** It needs the entitlements `device.audio-input` (else macOS refuses the mic without asking) and
`cs.disable-library-validation` (else it crashes at launch, because `llama.framework` has no Apple team signature). macOS asks for the
microphone again after every new build. Always launch the exact signed app before handing it over.

**Choosing the models: `Parts.swift`.** It is the only place that names them. To try another model, write a type for one of the four
protocols in `Models.swift` and put it there.

**English meetings (`EnglishSpeech`).** Nemotron shows each word within about a second. Apple's text comes at the end of a sentence, 4 to 17
seconds later, and replaces it. A line turns black only when Apple's part is in. On a first opening Nemotron takes up to half a minute to
load, so until then Apple's quick guesses are shown: the first words came 2.4 s after Start on a fresh copy on the Mac.

- **Only one Apple listener may run at a time.** With two, the main one lost what was said while both ran, in about one of three tries.
  So the quick one stops first, and the main one then hears everything from the beginning.
- After Stop, Apple gets more time for as long as its text keeps growing, and 5 s after that.
- If its text has under 70% of Nemotron's words, Nemotron's text is used.
- Apple counts the pause before a word as part of it. `AppleSpeech.words` cuts it off, or the first word of a turn goes to the wrong person.

**The language button can be wrong.** When the English listener hears 12 or more Hindi words and they are at least 30%, the recording is
heard again from the start with both languages. When nobody spoke Hindi, the English text replaces the other one after Stop. Five of the
user's six recordings gave the same text with either button; the sixth mixes both languages.

The app never downloads Apple's English: when it is not on the phone, `languages()` leaves English out and Nemotron does everything.

**`NemotronKit/`** is model-research's trimmed copy of FluidAudio (Apache-2.0): only these two models, loaded from local files. A
search of its source and of the built Mac program found no network calls. It runs on the phone's AI chip, so it should be cooler than
the processor.

**To check on the phone, in this order:**
1. Does Nemotron load on a 4 GB iPhone, and keep up for 10 minutes?
2. Does it keep working with the screen locked?
3. How long is the first load? On the Mac it was 14 s for speech and 34 s for speakers, then under 1 s for speakers. **The app loads
   both once, before the first meeting**, behind a "Getting ready" screen.
4. Do typed-name hints help? The code has `setCustomVocabulary`, but nobody has run it.

If it fails, use AksharSTT v4. A second way to run Nemotron is sherpa-onnx 2.0.4, on the processor only: it supports this exact model
and ships iPhone libraries. Each model sits behind a small protocol
(`SpeechModel`, `SpeakerModel` in `MeetEngine`), so either can be swapped.

## 5. Notes: one list, three views

**Gemma finds the notes and code checks them; the phrase rules below are the backup.** No new phrases are added to them: they miss
whatever nobody thought of. The smaller LFM3 cannot pick out what matters: it turned 33 lines into 33 notes,
"thanks everyone, bye" included. Every correct owner and date in its output came from our own code. So `NoteFinder` looks for how
people say things, one sentence at a time:

| Kind | What it listens for |
|---|---|
| Task, owner known | a promise (`कर दूंगा`, `कर लेती हूं`, "I'll"), or a request by name ("Rahul tum kar loge?") |
| Task, **Open** | `कोई बना देगा`, `किसी को`, `भी चाहिए`, unless the next speaker takes it in a short answer |
| Decision | a number or date with `final`, `done`, `कर देते हैं`, or a proposal someone agrees to |
| Dropped | a proposal followed by `छोड़ो`, `रहने दो`, `अभी नहीं करते` |
| Question | a proposal followed by `पता नहीं`, `सोचना पड़ेगा` |

| Tried on | Result, code alone |
|---|---|
| Practice meeting | every task, owner, date and decision right, plus the dropped idea |
| Same, with speech-to-text mistakes | every task found, but misheard days are lost ("friday" → "थ्राई दे") and app testing is listed twice (Rahul, then Priya) |
| Two other written meetings | tasks, owners and decisions right; one open question missed |
| 32 minutes of everyday talk (`testset/`) | 7 false notes |

**Be careful with these numbers.** The cue words were tuned on these same conversations, and the meetings were written by us. The
friend's recording is the first fair test. Tasks said in an unusual way will be missed.

Every item carries a quote and a time:

```json
{"t":"action","about":"app testing","text":"Test the app","owner":"Priya","due":"thursday तक",
 "q":"testing मैं कर लेती हूं thursday तक","ts":"02:37"}
```

**Why LFM3 is out (19 Dec, tested by model-research, `bench/onenote/`).** It was asked about one note at a time and failed both jobs:

- **Keep or reject:** one prompt kept 31 of 32 real notes but rejected none of the 7 false ones. The other threw away 19 real notes.
- **Short titles:** 18 of 32 clearly right at best. One said "cancel launch on 22 March" when the launch was moved to 22 March. No
  number or name check would catch that.

It would also add 1.1 GB to the app. Try another model only if the user asks for shorter titles.

`t` is one of `decision · action · dropped · question · point`.

| View | Built from |
|---|---|
| **TODO** | `action` items |
| **Summary** | decisions, then points, then "Considered but dropped: …" |
| **Timeline** | every item, sorted by `ts` |

The brief had a second model call for the summary. It is gone: it costs time, and it is one more chance to turn a dropped idea back
into a decision.

`about` is a short label that stays the same when a detail changes ("launch"). Code uses it to find the older version.

## 6. The checks (plain Swift, no model)

First, every number, date and name is turned into one standard form, so different spellings can be compared:

| Heard or written | Standard form |
|---|---|
| `पंद्रह march`, `15 March`, `March 15th` | `15`, `MAR` |
| `दो लाख पचास हज़ार`, `2.5 lakh`, `₹2,50,000` | `250000` |
| `शुक्रवार`, `shukravaar`, `Friday` | `FRI` |
| `नेहा`, `बिक्रम` (sounds like a typed name) | `Neha`, `Vikram` |
| `हज़ार` / `हजार`, `लूँगी` / `लूंगी` | same word, dots ignored |

Then, in this order:

1. **Was it said?** The quote must match the transcript (≥ 0.85) within 60 s of `ts`. The model often gets the time wrong,
   so a longer quote is also looked up in the whole meeting, and the item takes the real line's time. No match: drop the item.
2. **Are the details exact?** Every number, date and name in `text` and `due` must appear in the quoted line or the two
   lines either side. "15 March" and "16 March" are 96% alike, so a loose match is not enough. If a detail is missing,
   keep the item and mark it **Check**. A detail nobody said anywhere is not shown at all: the sentence is replaced by the
   item's label, and an invented due date is removed (Gemma once wrote "January" for a meeting that never mentions it).
3. **Who owns it?** Accept the owner only if one of these is true. Otherwise it is **Open**.
   - They are named in the quoted line or the line either side ("Rahul tum kar loge?").
   - They answer within two lines with a short "main kar dunga", or with a promise about the same thing.
   - They said the line themselves in the first person ("main kar leti hoon"). Detect this from the verb ending
     (`-ूंगा`, `-ूंगी`, `-ती हूं`, "I'll"), not from `मैं`: in the test both small models wrote `मैं` as `में`.
     This beats the model: if it names someone else, the speaker gets the task and it is marked **Check**.

   Someone who is not in the meeting can be an owner only with **Check**. "Priya will make the deck" in any other kind of
   note needs the same proof.
4. **Latest wins.** Same `about` with a similar sentence, or a later `dropped`: keep the later one and store the older as
   "changed from". The label alone is not enough, because two tasks can both be labelled "launch" and merging them would
   lose one. Two exceptions: two decisions with one label and different days always become one, and a later task under a shorter
   name ("app testing", then "testing") is the same task even if the model relabels it. A later note replaces every older version. The owner is ignored here, so "Rahul will test" → "Priya will test" becomes one TODO.
5. **Due date** (actions only). Turn the phrase into a date, and keep the spoken words beside it.

| Phrase | Rule | If the meeting is Mon 21 Dec 2026 |
|---|---|---|
| `Friday`, `is shukravaar` | next one to come | 25 Dec |
| `next Friday`, `agle shukravaar` | that day in the following Mon–Sun week | 1 Jan |
| `kal` | tomorrow (never yesterday, for a due date) | 22 Dec |
| `parso` | day after tomorrow | 23 Dec |
| `next week`, `Friday se pehle` | nearest day, marked **Check** | 1 Jan, 25 Dec |
| anything else (`2-3 din mein`, `jaldi`, `launch ke baad`) | no guess: show the words and mark **Check** | – |

**Names:** a typed name of up to 5 sounds must match exactly by sound; a longer one may have one wrong sound (`बिक्रम` →
Vikram). Looser matching read करें as Karan, सही as Sahil and मोहन as Rohan. So a badly misheard short name (`निहार` for
Neha) is not repaired: it stays as heard and gives nobody a task.

**What these checks cannot catch:** a real quote filed under the wrong type (Gemma called "500 users ka target" an action),
and anything the model left out. They only judge what it wrote.

Code: `Normalizer`, `DateParser`, `NameFixer` and `NoteChecker` in `MeetCore`. An hour-long meeting takes 0.3 s on the Mac.

**Doubtful words (not built yet):** use the speech model's own confidence per word, if sherpa-onnx returns it for Nemotron.
Otherwise only the checks above set **Check**. Tapping any item or line plays the audio from that second, so the user can settle it by ear.

## 7. Speakers

1. Names typed before the meeting set the expected number of voices. The notes screen can change the number and relabel.
2. The loudest voice is "You", because the wearer is closest to the mic.
3. "Hi, I'm Priya" / "मैं राहुल" links a voice to a name. Anyone unmatched stays "Speaker 3".
4. Someone who is only mentioned ("Vikram bol raha tha") never becomes a speaker.

Items point to a speaker's ID, not their name. Renaming "Speaker 3" to "Neha" updates every line and TODO at once.

**Live, for the dots.** `LocalEngine.follow` runs the speaker model ("fast" version) while recording and sends `.voice(number, late:)`.
The labels are normally 0.7 s late, 1.04 s at worst. A new voice counts after 0.8 s of speech, and its number never changes. Stop uses
the same labels. The text comes first: no voices while it is more than 2.5 s behind, or while the phone is hot.

**Measure delay on a phone or with the Mac build, never in the simulator.** The simulator cannot use the Neural Engine. On a busy Mac its
text was 40 s late after 70 s, while the same code outside the simulator was 0 s late.

## 8. What the UI sees

This is the whole contract. The UI can be built now against a fake engine that replays `bench/meeting.json`.

```swift
import Foundation

public typealias MeetingID = UUID
public typealias SpeakerID = Int

public struct Speaker: Codable, Sendable, Identifiable {
    public let id: SpeakerID
    public var name: String
    public var isWearer: Bool
}

public struct TranscriptLine: Codable, Sendable, Identifiable {
    public let id: UUID
    public var start: TimeInterval
    public var end: TimeInterval
    public var speaker: SpeakerID?   // nil until speakers are labelled
    public var text: String          // as transcribed; the checks use this
    public var display: String       // digits where safe: "15 March"; the screens show this
    public var isFinal: Bool         // false = grey live text
    public var doubtful: [String]    // words to mark "Check", as written in `display` ("500", not "पांच सौ")
}

public enum Owner: Codable, Sendable, Equatable {
    case speaker(SpeakerID)
    case person(String)              // named, but not in the meeting
    case open
}

public struct DueDate: Codable, Sendable, Equatable {
    public var spoken: String
    public var date: Date?           // nil = could not be worked out
}

public struct NoteItem: Codable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case decision, action, dropped, question, point }
    public let id: UUID
    public var kind: Kind
    public var about: String         // "launch date"; same label when a detail changes
    public var text: String
    public var owner: Owner
    public var ownerSetByUser: Bool
    public var due: DueDate?
    public var quote: String
    public var line: TranscriptLine.ID
    public var time: TimeInterval
    public var changedFrom: String?
    public var needsCheck: Bool
    public var isDone: Bool
}

public struct Meeting: Codable, Sendable, Identifiable {
    public let id: MeetingID
    public var title: String
    public var startedAt: Date
    public var speakers: [Speaker]
    public var lines: [TranscriptLine]
    public var items: [NoteItem]
    public var stage: Stage
}

public enum Stage: String, Codable, Sendable, CaseIterable {
    case recording, finishingText, labellingSpeakers, writingNotes, checkingNotes, done
}

public enum MeetingEvent: Sendable {
    case level(Float)                        // 0...1; above 0.55 the app shows "Close voice"
    case line(TranscriptLine)                // add, or replace the line with the same id
    case lineRemoved(TranscriptLine.ID)      // a mixed chunk was split
    case speakers([Speaker])
    case stage(Stage)
    case item(NoteItem)                      // add, or replace the item with the same id
    case itemRemoved(NoteItem.ID)            // failed a check, or replaced by a later one
    case failed(Stage, message: String)      // saved work is kept; offer retry
}

public protocol MeetingEngine: Sendable {
    func start(title: String, names: [String]) async throws -> MeetingID
    func stop() async
    /// First replays the meeting so far, then continues live. Reopening an old meeting uses the same call.
    func events(_ id: MeetingID) async -> AsyncStream<MeetingEvent>
    func retry(_ id: MeetingID) async        // continues from the last finished stage; also when the notes file can't be read but the sound can

    func list() async throws -> [Meeting]
    func delete(_ id: MeetingID) async throws
    /// Raw 16 kHz, 16-bit, mono PCM with no header, the same as audio.pcm.
    func audio(_ id: MeetingID, from: TimeInterval, to: TimeInterval) async throws -> Data
    func markdown(_ id: MeetingID) async throws -> String

    func rename(_ speaker: SpeakerID, to name: String, in id: MeetingID) async throws
    func relabel(people: Int, in id: MeetingID) async throws
    func edit(_ line: TranscriptLine.ID, text: String, in id: MeetingID) async throws
    func setDone(_ item: NoteItem.ID, _ done: Bool, in id: MeetingID) async throws
    func setOwner(_ item: NoteItem.ID, _ owner: Owner, in id: MeetingID) async throws
    func setDue(_ item: NoteItem.ID, _ date: Date?, in id: MeetingID) async throws
    func confirm(item: NoteItem.ID, in id: MeetingID) async throws          // "this is right": clears Check, and the quote's doubtful words
    func confirm(line: TranscriptLine.ID, in id: MeetingID) async throws    // clears its doubtful words
    func rewriteNotes(_ id: MeetingID) async // after the user edits the transcript
}
```

**The user's edits always win.** When `rewriteNotes` runs, each new item is matched to an old one by `kind` and `about`:

| The user had… | After a rewrite |
|---|---|
| Ticked it, or chosen an owner | Kept, even if the rewrite says something else |
| Set a date, or confirmed a Check | Kept if `text` and the spoken date are unchanged; otherwise marked **Check** again |
| Edited an item that the rewrite no longer contains | Kept and marked **Check**, never silently deleted |

**`relabel` keeps edits too.** Relabelling gives voices new numbers, so a chosen owner could silently point at someone else.
Match each new voice to the old one it overlaps with most in time, and carry its name and tasks over. If a voice has no
clear match, its tasks keep the old name as plain text and are marked **Check**.

**Voice level.** `level` compares the current sound with the loudest speech of the last 30 seconds: equal = 1.0, 10 dB
quieter = 0.55, 22 dB or more quieter = 0. The wearer should land above 0.55 and people across the table below it. Until
the wearer has spoken, the first person to talk looks "close". The 10 dB is a guess to tune on the real recording.

**When notes appear.** Items count as notes only once the stage is `.done`; before that the screens just count them. In version 1
nothing changes after `.done` unless the user edits it.

**When a step fails.** The engine sends `.failed(stage, message)`. `events(id)` sends it again after `.stage` each time that meeting is
opened, also if iOS closed the app mid-step, so it never shows "Writing notes" forever.

**iOS 17 is the minimum.** The friend has an iPhone 13 on iOS 27 (reported).

**Confirming a note.** The quote is raw text and `doubtful` is display text, so the engine compares `doubtful` with
`NameFixer.display(quote)`. The app needs only `confirm(item:)`; also calling `confirm(line:)` does no harm.

**Numbers on screen.** The small models write `पंद्रह march`, with no digits or punctuation. Our code fills in `display`:

- Digits only when the next word makes it clearly a number: a month, `लाख`/`हज़ार`, `रुपये`, `users`, `बजे`, `%`.
  So `पंद्रह march` → `15 March`, but `कर दो` ("do it") never becomes `कर 2`.
- A capital for months, weekdays and known names. **No commas, full stops or question marks:** nothing in the app adds
  them, so the screens should look right without them.
- Live grey text is shown exactly as it arrives.

Inside, each model sits behind a small protocol, so a fallback replaces it in one place:

```swift
public protocol SpeechModel: Sendable {
    func load() async throws
    func begin() async throws                              // forgets the previous meeting
    func hear(_ samples: [Float]) async throws -> [Word]   // every word so far, with times
    func sure() async -> Double                            // up to when the words will not change any more; word times are when they were said
    func end() async throws -> [Word]
}
public protocol SpeakerModel: Sendable {
    func load() async throws
    func begin() async throws
    func hear(_ samples: [Float]) async throws -> Voices   // how likely each voice is, every 80 ms
    func end() async throws -> Voices
}
```

## 9. Saving and recovering

```
Meetings/<id>/audio.pcm      raw 16 kHz, 16-bit; second N starts at byte N × 32000
Meetings/<id>/meeting.json   everything else, rewritten after each chunk and each stage
```

- Raw audio has no header to finish, so a crash mid-meeting still leaves a usable recording.
- `stage` is saved, so a crash or a locked screen resumes where it stopped.
- **The folder is excluded from iCloud backup.** Otherwise iOS itself could upload the recordings.
- Files use `completeUnlessOpen` protection, so recording keeps working with the screen locked.

## 10. Keeping the offline promise

- No download code. Models ship in the app or are copied over by cable.
- Desert Ant's Who (speakers) is a **test candidate**, against sherpa-onnx. Testing is allowed without a key. Before it ships in
  the demo app, the organisers must OK its licence request: on model load it can call `events.desertant.com`, retrying every
  5 minutes when it fails (v7.0.2, `Sources/Usage/Licensing.swift`). It carries an install ID, app ID, model and version, not
  audio. The check may not be removed. It would also trip the build step below.
- Cactus's usage reporting lives in its Python package. The app links only the C library.
- A build step lists the system functions the finished app uses, and fails on `URLSession`, `CFNetwork`, `getaddrinfo`
  or sockets. If a library brings one in, it is found on day one and not by a judge.
- The badge shows two facts: connected or not (`NWPathMonitor`), and bytes sent since Record was pressed (the phone's own
  network counters). The counter covers the whole phone, so it only reads zero in airplane mode.

## 11. Code layout and build order

```
MeetCore/      plain Swift, tested on the Mac: types, Normalizer, DateParser, NoteFinder, NoteChecker, NameFixer, FakeEngine
MeetEngine/    Models (NemotronSpeech, NemotronSpeakers), AppleSpeech (English), Audio (mic, or a recording), Lines (who said what), LocalEngine
               `tryit` runs a recording through all of it on the Mac: swift run -c release tryit ../models/fluid file.wav 8 Priya Rahul
```

| # | Build | Needs the iPhone? | Done when |
|---|---|---|---|
| 1 | Types + `FakeEngine` | No | UI shows the fake meeting, start to finish |
| 2 | Normalizer, dates, finder, checks | No | **Done.** All traps in `bench/answer_key.md` pass |
| 3 | Audio capture + live text | Yes | Built. Words on screen within 3 s, screen locked too |
| 4 | Nemotron on the phone | Yes | Keeps up for 10 minutes with the screen locked; same score as on the Mac |
| 5 | Speakers | Yes | Built: 98% of words right on 8 real conversations (Mac) |
| 6 | LFM3 wording | - | Dropped, see section 5 |
| 7 | Full run in airplane mode | Yes | Notes in under 60 s, no crash |

**Who owns what** (19 Dec 2026)

| Session | Owns |
|---|---|
| designer | `App/`, the `MeetCore/` package, types and `FakeEngine` (step 1) |
| backend (this page) | `docs/BACKEND.md`, step 2 inside `MeetCore/Sources/MeetCore/` once the package builds, then 3 and 7 |
| model-research | speech and speaker models, `NemotronKit/` and its download script |
| friend | runs this app on the iPhone 13: does it load, keep up and fit in memory; records one real meeting |

## 12. Open questions

1. Does `NemotronKit` load and keep up on the 4 GB iPhone, screen locked, without overheating? This decides the speech model.
2. How much memory does the iPhone 13 give the app?
3. How noisy is a phone in a shirt pocket, and what does `NoteFinder` miss in a real meeting? Needs the real recording.
