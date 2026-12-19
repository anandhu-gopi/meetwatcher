# What Gemma is asked

The text of the meeting is sent once, with numbered lines. Then five questions follow, one after another. The code is in `Gemma.swift`.

## Rules it always gets

```text
You help someone who missed a meeting. You get a transcript, then questions about it.
People talk in Hindi, English or both. Speech recognition wrote the transcript, so some words are misspelled by sound. Every line has a number and a speaker.
- Use only what was said. Never add a name, number, date or reason that was not said.
- Write in simple English.
- If something changed during the meeting, give only the last version.
- Skip greetings, and words that make no sense. Never guess what they meant.
```

## 1. What did they talk about? (first half of the summary)

```text
What did they talk about? Tell somebody who was not there, in 1 to 3 short sentences, from the beginning of the talk: who told, showed, suggested or asked what. No heading, no list.
```

## 2. To-dos

```text
Which tasks are left after this meeting? A task is work that somebody promised, was asked to do and accepted, is doing now, or that "we" or "someone" must or should do.
Not a task: a date, an amount or a target that they fixed, an idea they dropped, a question, what somebody's job is, and advice or stories about life.
task: starts with a verb and names the thing itself, never "it" or "that". who: the one person who will do it, or null if they only said "we" or nobody took it. when: the day or date that was said for it, copied, or null. line: the line that proves it.
One row for each piece of work, each one once. If it moved to another person or day, give only the last one. If there are none, answer [].
```

## 3. Decisions

```text
What did they fix in the end? Every date, amount, target or choice that was suggested and accepted, or announced. Give the exact date or amount, and only the last version. Leave out the tasks. If there is nothing, answer [].
```

## 4. Dropped ideas and open questions

```text
Which ideas were suggested and then rejected or postponed ("dropped")? Which questions about the work were left without an answer ("open")? If there is nothing, answer [].
```

## 5. What came out of it? (second half of the summary)

```text
And what came out of it? 1 to 3 short sentences: what was agreed, and what is left to do and by whom. If a day, date or time was said for it, write it. Do not repeat the first answer. If nothing came out of it, answer "Nothing."
```

## Only for long meetings, which are read in parts

```text
Write one summary of the whole meeting in 3 to 7 short sentences: first what they talked about, then what was agreed, and what is left to do. No heading, no list.
```

## The worked examples

Gemma copies an example better than it follows a rule, so three made-up meetings with their right answers come first: planning an office painting, a visit to a shop, and small talk about lunch, where the right answer is that there is nothing to do.

## What the code does with the answers

- A date, amount or name that nobody said is removed.
- A to-do that moved to another person goes to the last one.
- A row copied from the examples is thrown away, unless somebody really said it.
- "Speaker 1 mentioned…" is corrected if Speaker 2 said those words.
- A sentence that only repeats an earlier one is left out.
