# EbonSkill

A World of Warcraft 3.3.5 addon for **Project Ebonhold** that bulk-buys ranks in the
infinite skill-tree nodes (the golden "wells", like Endless Harvest).

It clicks the node for you through the game's own click handler, so the game checks the
cost of every rank. Nothing is sent to the server: the ranks stay **pending** until you press
**Apply Changes** yourself (or Revert to drop them). It stops on its own when you can't afford
the next rank.

## Install

Put the folder in `Interface\AddOns\` and make sure it is named **`EbonSkill`**.
(GitHub's "Download ZIP" unpacks as `EbonSkill-main`; rename it to `EbonSkill`.)

## Use

- Open the skill tree, then use the chat commands:
  - `/inf <name> <count>` - e.g. `/inf endless harvest 500`
  - `/inf list` - the infinite nodes on your tree
  - `/inf help`

A node that is still locked must be clicked once by hand first.
