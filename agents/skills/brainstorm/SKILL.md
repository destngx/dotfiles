---
name: brainstorm
skill_id: brainstorm
description: "Find the root cause before changing anything: 5 Whys, then first principles. Use when the owner asks to brainstorm, to find why a failure keeps happening, to re-architect or redesign, or gives a vague request that spans several layers. Change no file until the analysis is shown. Not for a sous session (SOUS_TASK_ID or SOUS_AGENT is set), which follows its brief, charter and runbook, and not for an ordinary command or test failure you can read and fix."
---

# SKILL: First Principles & 5 Whys Brainstorming

Use this skill to find the root cause of a failure that keeps coming back or that you cannot explain, and to analyze vague or structural requests.

## When to Use

Use it for:
1. **Runtime & Execution Errors**: A failure that keeps coming back or that you cannot explain: a terminal command crash, test failure, API `400`/`500` bad request, JSON parsing error, or traceback (e.g., `MissingStatePathError`).
2. **Ambiguous or Structural Requests**: Whenever the user asks to "re-architect", "integrate", "redesign", or requests features that span multiple system layers.
3. **Prompt & Logic Mismatches**: Any alignment issues between GraphWeave workflows, catalog node validation rules, or preprocessor steps.

## Step-by-Step Problem Solving Process

### Step 1 — Decompose the Surface Problem (5 Whys)
- Do not accept surface explanations (e.g. "it crashed because the parameter was missing").
- Ask **"Why?" five times** in a logical progression.
- Pivot from **symptoms** (e.g. "State path not found") to **systemic/foundational causes** (e.g. "LLM system prompt forbids standard environment variables, causing them to convert to dynamic placeholders").

### Step 2 — Isolate the Core Issue (First Principles)
- Separate the **running environment** from the **orchestration logic**.
- Strip away assumptions about how the code currently behaves and identify the **simplest, most elegant truth** (e.g. "OS variables belong to the terminal shell execution runtime, not the GraphWeave JSON compiler").

### Step 3 — Formulate the Upstream Solution
- Always prioritize **upstream changes** (like clarifying LLM system prompts or intent schemas) over **low-level structural code additions**.
- Keep the actual code simple, clean, and decoupled from the dynamic AI planning outputs.

## Output Format

Whenever you execute a brainstorming cycle, present your findings to the user using this exact structure:

```markdown
# 🏛️ First-Principles & 5-Whys Analysis

## 1. Problem Statement
- **Observed Behavior**: [Detailed description of error, traceback, or requirement]
- **Environment**: [Monorepo / Obsidian / CLI Node / GraphWeave]

## 2. The 5-Whys Chain
1. **Why?** → [Answer 1]
2. **Why?** → [Answer 2]
3. **Why?** → [Answer 3]
4. **Why?** → [Answer 4]
5. **Why?** → [Root Systemic Cause]

## 3. First-Principles Breakdown
- **Surface Symptom**: [What went wrong on the surface]
- **The Core Truth**: [Why the current architecture/prompt has a conceptual clash]
- **Decoupled Strategy**: [How to resolve the clash by separating responsibilities]

## 4. Proved Solution & Changes
- [ ] **Upstream Prompt Update**: [Changes in system prompts]
- [ ] **Workflow/Script Simplification**: [Reverting workarounds or cleaning up code]

## 5. Verification Plan
- [ ] [Restart / Regen / Ingestion Check]
```

## What NOT To Do
- ❌ Never write quick, ad-hoc bug patches or hardcode fallback parameters without conducting a 5-Whys check first.
- ❌ Never blame a specific variable or command before examining the system prompt that generated it.
- ❌ Never mix OS environmental variables with compile-time dynamic state variables.
