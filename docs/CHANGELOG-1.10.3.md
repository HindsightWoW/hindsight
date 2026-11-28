# Hindsight 1.10.3

Every tab now opens with one thing to look at, said in one plain sentence. The rest is still there, folded one click away.

The first card on each tab says one thing in a sentence. If one read to you as a grade or an instruction, or you couldn't tell what it compares, tell me which tab and what it said.

## Every tab
- **"Look at this first".** Overview, Build, Execution and Survival each start with one card. It restates a row the tab already shows: what was measured, your figure, and top players' range. It doesn't advise or judge.
- **One way to draw a comparison.** A shaded band is where 8 in 10 top players fall. A thin tick is their typical, the middle top player. Your marker sits on top. The legend says so once per tab.
- **Gold means one thing: outside top players' range,** above or below. Green is gone. A kill reads in bright text, a wipe in muted text.
- **Detail is folded, not removed.** Each fold names what it holds and how many: "Inside their range · 3 · Fire Breath, Dream Breath, Living Flame". Folds remember whether you opened them. Caveats and "I don't know" lines are never folded away.
- **Plain words:** "top players" for the reference, "can't tell", "raid cooldown", "Inside their range".

## Execution
- **"Below" or "above" top players' range means a whole cast or use past it.** A row closer than that, such as a fifth of a cast over, is listed under "Inside their range, or within one cast of it", in white. Its mark still sits where it really is. Gold means a cast or more outside, on every row and on the card.
- **Rates are compared only over 3 minutes or more of your time alive.** If you died at 1:45, the card says "I don't know how your casting compares on this pull. You were alive for 1:45, and top players' figures come from whole kills." Your own figures are still listed, without a range. The early minutes of a pull are mostly opener, and top players' figures come from whole kills.
- **The card names one ability only when one cast wouldn't change the answer.** If one press either way would put you inside the band, the card gives the counts instead.
- **On a pull whose difficulty differs from top players' logs, or wasn't saved,** the card says "I don't know which of these to single out" and why, for example "this pull was Heroic, and top players' figures come from Mythic kills". The rows are still listed.
- **The gap strip ends where its number ends:** at your first death, labelled "died 1:45".
- **Healing done says what it covers.** "Over the whole pull" appears only when the game's meter counted the whole pull; otherwise a line says how much of it the meter counted.
- **The evidence card reads like its row:** "8 in 10 top players 0.48 to 1.02", and it names only an ability a cast or more outside the range.
- **Preservation's gap row stays off.** On 3 pulls, Hindsight's casting-gap figure read lower than the combat log, and the cause isn't known yet. The row comes back once it is.

## Overview
- **The top card is one tab's own card, word for word.**
- **The Execution line matches the tab:** "4 below top players' range, 3 above", or "Not compared on this pull" with the reason. "To review" and "nothing to review" are gone.

## Build
- **Each talent shows its own count:** "21 of 25 players take it". The old footer "take each one" quoted the least-taken talent for all of them.
- **The card counts talents you take that fewer than half of top players take,** not only the ones none of them take. "No talent you don't take that 8 in 10 of the 25 top players take, and none you take that fewer than half of them take" appears only when both are true.
- **Talents top players split on say what you chose:** "19 of 25 players take it · you don't". Only real splits are listed.
- **Ties are listed in the same order every time,** including a 25/25 hero-tree split, which now reads "mixes both hero trees" every time.

## Survival
- **Deaths count the difficulty you're looking at, and say so:** "3 deaths in 12 Mythic pulls on this boss", with "Also 8 pulls on Heroic, not counted here." Pulls saved without a difficulty count together and say "all difficulties".
- **"What hit you most" lists every ability it counts,** and the card's times match the table's.
- **"The last hit before you died",** not "the hit that killed you".
- **"Earliest at 0:07, latest at 6:12",** not "it usually gets you early".
- **Defensives read "ready", "on cooldown", "can't tell" or "raid cooldown",** with "a defensive was ready at 2 of 3 of those deaths".

## Smaller changes
- **An encounter that ends within 2 seconds with no death isn't a pull.** It no longer counts as a pull, a clean pull or a kill. A short pull with a death still counts. Pulls already saved stay in your file and are left out when read.
- **The data date is quiet text,** "data from Oct 24", instead of a red warning.
- **Settings shows "About the data"** in plain words: version, data date, game version and what it covers. The technical details moved to `/hind debug`.
- **A past night is labelled with its date** ("SESSION · NOV 16"), not "TONIGHT".
- **The pull timeline's legend matches its lanes,** and a few crowded cells now fit.
- **`/hind debug` prints which sentence each card used,** so a report can say exactly which one.
