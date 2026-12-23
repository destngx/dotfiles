---
name: memory-cleanup
description: Propose the cross-machine memory cleanup on every Mac, for the common memory and each Mac's own memory, as the machine mate (helper) after its Mac's daily sous memory routine reports. Sort every memory into COMMON, MACHINE, STALE or DUPLICATE, merge into topic files, settle conflicts by the owner's newest words, shrink MEMORY.md, and write one sous memory apply-list per Mac, home Mac first, as a proposal the owner approves. Never applies a change, and never hands the read to a worker. Use when a machine mate's memory routine has reported, or for prompts like "clean up the memory on every machine", "optimize the memory" or "combine the memory cleanup reports". Not for the routine's nightly recheck of due memories (sous memory plan and apply), not for applying a list the owner approved (the sous mate's sous memory apply-list), and not for saving one new memory.
---

# memory-cleanup

Each Mac keeps its own memory folder, and the nightly routine only rechecks due project and reference memories on its own Mac. Over weeks the folders fill with copies of the same rule, finished project notes and rules that hold on every Mac but live on one. This skill turns the cleanup the owner did by hand on 2026-12-15 into a proposal each Mac's machine mate writes every night: one apply-list per Mac, which the owner approves and the sous mate applies.

## Who runs it

- **The machine mate (helper) on each Mac.** After its Mac's memory routine reports and the nightly rechecks are done, the helper runs the cleanup read itself, as a task it does in its own session, and writes that Mac's report (steps 1 to 6). It never starts a worker for it: a worker's sandbox cannot read the memory folder, and a worker gets memory only through its brief.
- **The sous mate.** It gets one cleanup report from each Mac's helper, filed or skipped, and joins the filed ones into one morning card for the owner (steps 7 and 8). A machine mate cannot read another Mac's task records, so nobody else can.

The home Mac is the mini. Common memory lives there.

How much the helper does depends on the size limit: this Mac's MEMORY.md is over 150 lines or 20,000 bytes, or the routine's recheck made 10 or more changes.

- **Over the limit, on any Mac:** the full cleanup, steps 1 to 6.
- **Below the limit, on a non-home Mac:** the common-rules check. Whatever the size of its memory, the helper still reads the folder and looks for COMMON memories. When it finds any, it files a list with only those. It does not need to know whether the home Mac already holds the rule: step 8 checks that.
- **Below the limit, on the home Mac:** nothing to do, because its common rules are already home.

The helper skips only when this Mac is below the limit and, on a non-home Mac, the check found no common rule. It still ends its nightly cleanup task with its usual report to the sous mate: skipped, with the index size and the change count.

## Rules

1. **Proposal only.** The helper never applies a cleanup change. It does not run `sous memory apply-list`, does not send cleanup changes to `sous memory apply`, and does not edit, move or delete a file in a memory folder. The result is a proposal for the owner. After the owner approves, the sous mate applies each list with `sous memory apply-list --words "<the owner's words>"`.
2. **Keep the owner's own words.** Never drop a rule the owner gave in their own words unless a newer rule from the owner replaced it. Name the newer rule and its date next to the drop. When in doubt, keep the rule and list it as a question.
3. **Home Mac first.** The home Mac's list is applied before any other Mac's list. A non-home Mac never deletes a common rule until the home Mac's list holds it, either in a file the home Mac already has or in a rewrite or merge on the home Mac's list.
4. **Only the changes the engine allows.** A list holds rewrite, merge, delete and index changes, and nothing else. `sous memory apply-list -h` gives its form.
5. **The index links every remaining file.** After the list, MEMORY.md links every file left in the folder, and no file that the list deletes or merges away.

## The four classes

| Class | Test | What the list does |
|---|---|---|
| COMMON | True on every Mac: the owner's preferences, how to work, commit and PR rules, repo layout that does not change by machine. | Keeps it on the home Mac, in a topic file. Deletes the copy on a non-home Mac once the home Mac's list holds it (rule 3). |
| MACHINE | True on one Mac only: its hostname, paths, installed tools, its sous role, its own projects. | Keeps it on that Mac, in a topic file. |
| STALE | Finished, superseded or acting on nothing: a project that shipped, a bug that was fixed, a plan the owner dropped, a pointer to something gone. | Deletes it. The reason names what finished it or what replaced it. A rule in the owner's own words follows rule 2. |
| DUPLICATE | Says what another memory says, on this Mac or on the home Mac. | Merges it into the topic file that keeps the rule. |

Every memory gets exactly one class. A memory that is half COMMON and half MACHINE is split by a rewrite.

## Steps

1. **Read this Mac's memory, as the helper.** Once the routine has reported, and unless this is the home Mac below the size limit, the helper reads MEMORY.md and every file in the memory folder itself. Note the Mac's name and whether it is the home Mac. Do not hand this read to a worker, and do not paste memory into a brief for it.
2. **Sort.** Put each file into one of the four classes. Write the class, the file and a one-line reason. For the common-rules check, keep only the COMMON files, then do steps 4 and 6 for those and leave out steps 3 and 5. When there are none, report skipped.
3. **Merge into topic files.** Group what stays by topic, such as commits and PRs, sous, the owner's preferences, or one project. Each topic becomes one file that holds every rule on it. The merges and rewrites that build it go on the list.
4. **Settle conflicts.** When two memories disagree, the one with the owner's newest words wins. List every conflict: both rules, their dates, the one kept and why. A conflict with no owner words on either side stays open as a question for the owner.
5. **Shrink MEMORY.md.** The index has a short COMMON section and a THIS MACHINE section, one line per file. Aim near 1,000 tokens on the home Mac. On another Mac it stays tiny, because its common rules live on the home Mac. The index change goes on the list (rule 5).
6. **Write this Mac's report.** It holds the apply-list for this Mac as JSON, the sort table from step 2, the conflicts from step 4, the common rules this Mac wants the home Mac to hold, and the token count of MEMORY.md before and after. The helper files the list as this Mac's proposal with the machine-mate filing command that the sous change on branch fix/sous-memory-cleanup-by-helper adds; the machine mate charter from that change gives its exact form. The helper then ends its nightly cleanup task with its usual report to the sous mate: filed, with the proposal. Apply nothing.
   For the common-rules check, the list names each common rule for the home Mac to hold, and its only changes are the deletes of those copies, a rewrite that takes the common half out of a mixed file, and the index change that goes with them. Everything else in the folder stays as it is.
   The engine may still hold a list, such as within 7 days of this Mac's last filed proposal. The report then says skipped, with the engine's reason.
7. **Collect every Mac's report.** The sous mate waits for the helper's cleanup report, filed or skipped, from every Mac whose engine answers. A skipped Mac sends nothing on to the owner.
8. **Combine, home Mac first.** The sous mate checks the filed lists against each other:
   - every common rule a non-home Mac deletes is held on the home Mac's list or already in its folder, or the delete comes off that Mac's list
   - a common rule found on two Macs becomes one file on the home Mac
   - a conflict between Macs is settled as in step 4
   - when the home Mac skipped but another Mac filed common rules, the home Mac still gets a list, which holds the rules it lacks
   Write the final lists in apply order: the home Mac's first, then each other Mac's. Put them on one morning card for the owner, with the conflicts and open questions at the top. On the owner's yes, the sous mate applies each list with `sous memory apply-list`.

## Apply-list limits

- One list per Mac. The home Mac's list comes first.
- Only rewrite, merge, delete and index changes.
- MEMORY.md links every remaining file and nothing else.
- A delete names where its rule now lives, or why it is stale.
- No delete drops a rule in the owner's own words unless a newer owner rule replaced it.
- A non-home Mac's list deletes no common rule that the home Mac's list does not hold.

## Done when

- Each filed report holds its apply-list, sort table, conflicts and MEMORY.md token count before and after. A list from the common-rules check holds only common rules. Each skipped report holds the index size and the change count.
- The sous mate has a cleanup report, filed or skipped, from every Mac whose engine answers.
- The morning card lists one apply-list per filed Mac, home Mac first, and every list passes the limits above.
- No memory folder changed: `git status --short` in each memory folder prints nothing, and its `git log` shows no commit from the cleanup.

## Known pitfalls

- **Applying instead of proposing.** The routine may change memory on its own for its nightly recheck, but the helper never does for the cleanup. Every cleanup change waits for the owner.
- **Handing the read to a worker.** It fails: a worker's sandbox cannot read the memory folder or its index, and on 2026-12-16 the cleanup failed on the mini and the Air this way. The helper runs steps 1 to 6 itself. A worker gets memory only through its brief.
- **A non-home Mac deleting first.** A common rule deleted on the Air before the home Mac holds it is gone from every Mac. Rule 3 and step 8 exist for this.
- **Skipping a small non-home Mac by its size.** The size limit is for the full cleanup only. The Air skipped every night from 2026-12-17 because its memory was small, and its common rules never reached the mini.
- **Reading another Mac's tasks from a machine mate.** It fails. Each helper files its own Mac's proposal, and the sous mate joins them.
- **A change kind the engine refuses.** Moving or creating a file is not a change kind. Build a new topic file with a merge or a rewrite.
- **An index that misses a file.** The engine refuses the list. Check the index against the folder after every merge and delete.
