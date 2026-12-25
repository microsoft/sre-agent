---
name: memory-curation-audit
description: Audit memories/synthesizedKnowledge/ for duplicated, stale or unsupported notes and propose merges, removals and index changes.
---

# Memory curation audit

Audit the agent's synthesized memory in `memories/synthesizedKnowledge/`. Change nothing.

1. Read the overview and the topic indexes first. Open only the topics you need; don't read the
   whole corpus at once.
2. Find duplicates: notes that state the same fact in different topics or files.
3. Find stale notes: check dated claims, names, commands and links against current
   documentation and code. A note that can't be checked is unverified, not wrong.
4. Find notes without a source or with a source that no longer supports them.
5. Report proposed changes, grouped as merges, removals and index changes. For each give:
   - the files involved,
   - the evidence,
   - the exact proposed change,
   - the sources and useful context to keep.

Preserve sources and conditions when you propose a merge. Don't propose removing a note only
because it's old. Say which parts of the memory you didn't review.
