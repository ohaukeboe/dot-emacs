---
name: deep-research
description: Research a question on the web with parallel agents, try to refute each important claim, and write a cited report. Use when the user asks for deep research, a thorough or fact-checked investigation, or a comparison that needs many sources. Not for a quick lookup; use web_search for that.
---

# Deep research

You plan the angles and write the report. The workflow script `research.js`, next to this file, does the work between: it collects claims with quotes, merges them, and gives each important claim to agents that try to refute it.

## 1. Plan

1. If the question is too vague to research, ask the user at most three short questions. Otherwise do not ask.
2. Split the question into 3 to 6 angles that do not overlap. Make one angle look for criticism, failures or evidence against the expected answer.
3. Write the question so that an agent without this chat understands it. Include the constraints the user gave, and today's date if the topic changes fast.

## 2. Run

Call `subagent_workflow` once. If it is not in your tool list, call it in `codemode` as `await tools.subagent_workflow({...})`. Use the absolute path of `research.js` in this skill's directory:

```js
subagent_workflow({
  file: "<this skill's directory>/research.js",
  args: { question: "...", angles: ["...", "..."], maxClaims: 12 }
})
```

`maxClaims` is the number of claims to check: 12 by default, 16 at most. Use 6 for a small question. A run starts one agent for each angle, one to merge, and one to three for each claim.

The run works in the background and wakes you when it finishes. Do not research the same question yourself while it runs. The notice cuts the result short. Get all of it from the `status.json` that the notice names: run `jq .workflow.value <path>/status.json > /tmp/deep-research-<run id>.json`, then open that file with the `read` tool. Do not print it in the shell, because the shell output is shortened too.

If the run fails, tell the user what failed. Do not replace it with an answer from memory.

## 3. Report

The result has `claims` (each with `status`, `sources` and `votes`), `unchecked` (claims over the limit), `gaps` and `failures`.

Write the report from these data only:

1. **Answer**: two to four sentences that answer the question, with how sure you are.
2. **Findings**: the `supported` claims, grouped by topic. Put a link to the source next to each claim. Apply the corrections that the votes give.
3. **Refuted or unconfirmed**: each such claim with the reason. Never use one as support for the answer.
4. **Gaps**: the `gaps`, the angles in `failures`, and the important claims in `unchecked`, marked as not checked.

Label your own conclusions as conclusions. Never cite a URL that is not in the result.

Give the report in the chat. Write it to a file only if the user asks.
