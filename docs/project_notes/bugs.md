# Bug Log

Recurring bugs, root causes, and solutions. Focus on what was learned.

Entry format: `### YYYY-MM-DD - <what went wrong> (#issue)`, then **Issue**, **Root Cause**, **Solution**, and **Prevention** bullets.

## Entries

### 2026-12-11 - Spaces before punctuation in the translation (#16)

- **Issue**: "In 2022 , Torghatten", "Ancona , Italy", "20 %.", "timber- framed"
- **Root Cause**: `content.js` gave each node back the space its Norwegian text had at its edges. English punctuation and word order put the space elsewhere, and a unit translated as a whole comes back with its spacing already right. The rule was only needed for runs translated on their own, which lose their edge space
- **Solution**: `Batch` restores a run's edge space where it translates runs on their own, and `content.js` restores only the whitespace around the whole unit, which it trimmed itself
- **Prevention**: Tests on both sides: `content.spec.js` ("the space between nodes is the translation's"), `runByRunKeepsTheSpaceAtEachRunsEdges` and `aWholeUnitKeepsTheModelsSpacing`. Correct the model's output where it goes wrong, not for every unit at the end

### 2026-12-11 - A stray "; " after a link and a period (#14)

- **Issue**: References on Wikipedia that end in a link and a period showed "Wayback Machine.; "
- **Root Cause**: `Packer.assemble` stripped the pack separator from the unit's last run. The model folds a final "." into the link before it and attaches the separator there, so the last run came back empty and the separator stayed on the run before it
- **Solution**: The separator comes off the unit's last words in the order the English reads, whichever run they are in. Found and fixed with #12, whose moved words can also end a unit in an earlier run
- **Prevention**: Regression test `stripsASeparatorLeftBeforeAnEmptyLastRun`. Don't assume the last run holds the end of the English: the model merges and moves runs
