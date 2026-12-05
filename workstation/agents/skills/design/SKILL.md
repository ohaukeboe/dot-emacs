---
name: design
description: Start a new system design document from a brief, through the design-document skill. Use when the user runs /design.
argument-hint: "[brief, or a path to a file holding it]"
disable-model-invocation: true
---

# Start a design document

The user wants a new **design document**: an Org file at
`docs/design/<slug>/design.org` that the `design-document` skill writes from
a brief and opens in Emacs. This skill only collects the brief and hands it
over. It adds no rules of its own.

## Arguments

`/design [BRIEF]`. `BRIEF` is what to design, in the user's words, or the path
of a file that holds it.

## Steps

1. **Brief.**
   - If the arguments name a readable file, its content is the brief.
   - If the arguments are text, that text is the brief, verbatim.
   - If there are no arguments, ask one question and stop until the user
     answers: what should be designed, for whom, and what is out of scope.
     Mention that constraints they already know (language, platform,
     existing parts to reuse) help. The answer is the brief, verbatim.
   - If the arguments name an existing `design.org`, this is not a new
     document. Say so, and offer to continue it with the `design-document`
     skill.
2. **Hand over.** Load the `design-document` skill with the Skill tool and
   follow its **Write** section with this brief. Its size check, the check for
   an existing document on the same subject and its limit of three questions
   all apply. The brief goes verbatim into the document's "Brief" section.
3. **Report** as that skill's **Write** section says, then stop.
