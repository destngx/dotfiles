---
name: handover
description: Catch the user up on a freelance job from its handover material. Use when a new job arrives or more material lands - "new job", "handover", "start working with company X", "catch me up on <project>", "new materials for <project>" - to organise the files, transcribe recordings, read images and documents, and write a cited briefing with diagrams. Not for writing a handover document for someone else.
---

# handover

A job lives in `~/projects/<company>/<project>`: `raw/` holds the material as received, `sources/` the text made from it, `out/BRIEFING.md` the briefing, `out/topics.toml` the study topics. The CLI does the mechanical work and you write the briefing and the topics. Design: `~/projects/monorepo/docs/handover-intake/README.md`.

```sh
HI=~/projects/monorepo/apps/handover-intake/scripts/handover-intake
```

## 1. Find or create the job

- Inside a folder with a `job.toml` (or below one), use that job.
- Otherwise ask for the company and project only if the user did not name them. An unknown project is `unnamed` until the material or the user names it; then rename the folder and `project` in `job.toml`.
- Create it with `$HI init --company <company> --project <project>`. Add `--confidential` only when the user says the material is confidential or under NDA.
- Copy (never move) the files the user points at into `raw/`, keeping their names. Leave the originals where they were.

## 2. Ingest

Run `$HI ingest` in the job folder. It converts only new or changed files and prints a report:

- **Converted**: read every file it lists under `sources/`.
- **Read these yourself**: text, code and images Claude reads well; read them in `raw/`.
- **Frames to look at**: video frames at scene changes. Look at the ones that show slides, diagrams or consoles. Copy one frame per distinct slide or screen into `out/figures/<hh-mm-ss>-<topic>.jpg`, cropped to the shared screen with `sips` when the recording films a call on a phone (see section 3). Use what they show in the briefing, cite the recording at the frame's time (`f_hhmmss.jpg`), then run `$HI clean`.
- **Failed** or **Unsupported**: tell the user which files and why. A missing `mac-ocr` or `hi-media` binary means `pnpm exec nx build mac-ocr` or `pnpm exec nx build handover-intake` in `~/projects/monorepo`. Never install anything; tools go through the dotfiles repo with the user's approval.

Transcripts are machine output. Read them whole, work out misheard names and terms from context, and list the corrections in the glossary.

### Confidential jobs

Claude Code is a cloud model, so in a confidential job you read only `sources/` and `out/`.

- Never open `raw/`, `work/` or `.mask/`, and never run `ingest --show-paths`.
- When the report says names wait for review, ask the user to open `.mask/review.toml` in their editor, set each entry to `mask = true` or `false`, and tell you when done. Then run `$HI ingest` again.
- Placeholders such as `[PERSON-2]` or `[HOST-1]` stand for real values. Use them as they are in the briefing; the web page shows the real values to the user.

## 3. Write the briefing

Write `out/BRIEFING.md` in English, whatever the language of the material, with these sections:

1. What the project is
2. People (who does what; mark guessed roles)
3. Current status
4. Your tasks and deadlines
5. Decisions already made
6. Glossary (client terms, abbreviations, transcript corrections)
7. Timeline
8. Questions for the guide

Rules:

- Cite every claim in backticks with the path under `raw/`: `` `kickoff.mp4 @ 00:14:32` `` for a moment in a recording, `` `spec.pdf p.3` `` for a page, `` `notes/plan.md` `` for a whole file. The web page turns these into links that open the file at that page or second.
- Mark anything no source states as inferred. Say plainly when the material does not cover a section.
- Show the pictures from `out/figures/` in a "Slides and screens from the call" subsection, in recording order: a bold title with the recording citation, a blank line, then `![<title>](figures/<file>.jpg "<recording> @ hh:mm:ss")`. The image title is the citation: the app shows a button that plays the recording from that moment. Keep them out of nested lists, where they break the layout. Not in confidential jobs.
- Add Mermaid diagrams where they explain the business: a flowchart of the system or process, a state chart of the main entity's lifecycle, a sequence diagram of the key interaction, a mind map of the project. Draw what the material shows, not a generic picture.
- The user knows AWS and little else in the cloud. When the material uses another cloud (Azure, GCP, Alibaba, ...), add a "<Cloud> for an AWS engineer" section after "Decisions already made": a table of every service the project uses with its closest AWS service and what differs, then the differences that matter for the user's tasks. At the first mention of each service elsewhere in the briefing, add the AWS name in parentheses, for example "Key Vault (≈ Secrets Manager + KMS)". Mark the mapping as general knowledge, not from the material.
- When new material arrives, update the briefing in place: keep what still holds, change what moved, and add the new facts with their citations.

## 4. List the study topics

When the job shows a gap the user has to learn, such as a database or a protocol their tasks need, write it to `out/topics.toml`. With no gap, write no file. Never list what the user already knows, or a tool the material only mentions.

```toml
[[topic]]
title = "Postgres row locking"
docs = "https://www.postgresql.org/docs/current/explicit-locking.html"
```

- `title` and `docs` are the only keys. Any other key makes the app refuse the whole file.
- `title`: one line of plain text, at most 100 characters, in general terms. No dotted names, which read like a host: write "ASP NET".
- `docs`: the https page of the official documentation that teaches the topic, with no user, port, query or double escape. The site must be on the list in section 7 of the design README. When no listed site covers a topic, leave the topic out and tell the user.
- A topic may leave the job, so it holds nothing of the client, on every job: no client, company, project, person, host or number from the material, no internal code name and no `[PERSON-2]` placeholder. For a made-up client Acme with a project Falcon, "Postgres row locking" is fine and "Row locks in Acme's Falcon orders table" is not.

Then run `$HI topics` in the job folder. It exits 1 when it refuses a topic and gives the topic's number and the rule: rewrite that topic in general terms or remove it, and run it again. Look again at every title it flags as a possible person's name. The check misses names it does not know, so read each line yourself too. If the command is not available, tell the user the topics are unchecked.

Never send a topic to the interview coach, and never paste the block the command prints to it or write it into its files. Only the user does that: they tick topics in the app's Topics tab, where all start unticked, and send them.

## 5. Commit and show

- In the job folder: `git add -A && git commit -m "<what arrived>: <what changed in the briefing>"`. The job repo has no remote; never add one.
- Start the app if it is not running: `$HI serve` in the background. Give the user `http://127.0.0.1:8765/ui/job/<company>/<project>` for the Mac, and the `https://<this mac>.ts.net:8765/ui/...` address that `serve` prints for a phone on the tailnet.
- Reply with a short summary of the project, the status, the questions for the guide, and how many study topics wait in the Topics tab, if any.
