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

Open the skill tree. The **EbonSkill** menu shows up on its right:

1. Click one of the endless nodes in the list (it shows each node's rank, the next rank's
   cost and how many more ranks you can afford). The list has Endless Vitality, Endless
   Growth, Endless Bastion and Endless Harvest, then the endless class nodes of the class
   picked in the **Class nodes** drop-down (your own class by default).
2. Type how many ranks you want (or press **Max**).
3. Press **Go**. It fills that many ranks, or stops when you run out of currency.
   Press **Stop** to stop early.
4. When it's done, the menu tells you to press **Apply Changes** on the tree. Until you do,
   nothing is saved.

The **-** button folds the menu down to its title bar.

Chat commands:

- `/inf <name> <count>` - e.g. `/inf endless harvest 500`
- `/inf list` - the infinite nodes on your tree
- `/inf stop` - stop a run
- `/inf help`

Locked nodes say why in the list: **locked** (every Soul Ash milestone isn't earned yet, or
the node needs one click by hand first), **class 90** (that class tree isn't level 90) or
**needs 50** (a linked node isn't at rank 50). Select one to see the game's full reason.
