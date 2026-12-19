# Run MeetWatcher on the iPhone 13

The app records a meeting, shows the text live, then shows who spoke, the to-dos, the decisions and a summary. Everything runs on the phone, and everything it needs is in this folder.

**The big question: can this iPhone run Gemma?** Gemma is the model that writes the summary and finds the to-dos. It works on our Mac. Nobody has tried it on a phone with 4 GB of memory, and it may close the app. Either answer helps us.

**Space you need:** about 15 GB free on the Mac and 8 GB on the iPhone. The app itself is 3.8 GB. You also need Xcode.

To get help, open Claude Code in this folder and paste:

```text
Read START-HERE.md. Help me install this app on my iPhone 13, then do the tests with me and write RESULTS.md. One step at a time. Don't change the app's code.
```

## 1. Install

1. Open `App/MeetWatcher.xcodeproj`. Click the blue MeetWatcher icon, then **Signing & Capabilities**, and pick your **Team**.
   If Xcode refuses the bundle ID, change `app.meetwatcher` to something of your own.
2. Connect the iPhone with a cable, pick it at the top and press **Run**. Copying 3.8 GB takes a while. Leave it on Release: Debug is much slower.
3. Allow the microphone, and speech recognition if it asks.

## 2. First, one normal recording

1. Open the app and wait for **Ready**. The first time is slow.
2. If it asks **What will you speak?**, pick **English**. Type your name and press Start.
3. Talk for 1 minute. Say one task with a day: "I will send the report by Friday". Press Stop.
4. The transcript comes first, then **Reading the conversation**, **Finding to-dos** and **Writing the summary**. Keep the app open until the summary is there.

**Does the summary appear, or does the app close?** Write down which one, and how many seconds it took. Tell us now, before you go on.

**If the app closes by itself while writing the notes:** delete `gemma-4-E2B-it-Q4_0.gguf` from `models/gemma/`, keep the folder, and press **Run** again. The app then works without the written summary, and simpler rules find the to-dos.
Your recording is still there: tap **Last** on the first screen, then **Try again**. Save the crash report, or what Xcode said ("Terminated due to memory issue").

## 3. The 5-minute check

| Do this | Write down |
|---|---|
| Record 1 minute in **Hindi + English**, with a task and a day in it | Did the text appear while you talked? Are the task and the day right? |
| Turn on airplane mode, close the app completely, open it and record 1 more minute | Does the top say **Offline**? Does everything still work? |

If the app never asked what you will speak, Apple's English isn't on this phone. The app still works.
With internet on, record some English in Voice Memos, open its transcript, and open our app again. Tell us if the question appears now.

## 4. If Gemma works

| Do this | Write down |
|---|---|
| In Xcode, open the Debug navigator and click **Memory**. Record 1 minute again | The highest number while the summary is being written |
| Read the to-dos and the summary | Is there anything in them that nobody said? |
| Press Stop, lock the phone while it writes the summary, wait 10 seconds and unlock it | Is the app still open? Is the summary there? |
| Press Stop, then start a new recording while it still writes the summary | Does the text appear as usual? Do both meetings get their notes? |

## 5. Longer tests, if you have time

| Do this | Write down |
|---|---|
| Record 10 minutes, with the **screen locked** for the last 5 | Is all the text there? Does the summary still come? Is the phone hot? |
| While recording, connect and disconnect headphones, and take a phone call **with the screen locked** | Did it crash? Did the recording go on afterwards? |
| **A real meeting:** 3 people, 5 minutes, phone in a shirt pocket. Everyone says their name first. Write down the right tasks, dates and decisions before you look at the app | What was wrong or missing, and who said what |

## RESULTS.md

For each step: pass or fail, the numbers, and the exact text of anything wrong. Say what you didn't test, and don't guess.
Add the lines with `MEASURE` from Xcode's console: they show seconds and memory, never what was said.
Recordings are private: don't upload or send them.
