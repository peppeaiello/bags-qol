# Changelog

## 1.14.0
- A new look:
  - Small sections share a line, so there is less to scroll ("Small sections side by side" in the options).
  - Empty slots show as one slot with their number. Click the title to see them all.
  - Icons are easier to read: the item level is white, BoE is at the top left, and three small bars tell how fast an item sells (they replace the dot).
  - New items glow in the colour of their quality, pulse three times and then stay softly lit; each section says how many are new.
  - Section titles have the number of items next to the name and only money on the right. All Keep groups are green.
  - A tidier header, with your free slots in white. Titles are easier to read in every theme.
  - Options, Appearance, Overview and the mail panel have the same header. The Overview starts with the total.
  - Borders are one pixel thin at every UI scale.
- The Materials section shows what your materials are worth, in the bags, the bank and your other characters' bags. Hover the title for the list.
- Upgrades count the quality too: a green of a slightly higher item level than the blue you wear is weaker, so it is no longer kept but goes to Auction, Disenchant or Sell by its price.
- Materials a quest in your log asks for are kept also when it is one of WoW Forever's own quests: before, they could go to Sell.
- Green materials and consumables without a known auction price are left out of Sell all, as gear and recipes already were.
- An engineer's bombs, dynamite and target dummies are kept.
- Bags you opened yourself stay open when you close a merchant or the bank.
- The counts of your other characters in the tooltips are now saved at login and logout, together with their bags.
- Sell all, Disenchant next and Make room check that it is the very same item, not another copy of it.
- An item becomes "always Keep" only once the buyback has gone through.
- Mail panel: Prepare now notices a message you already typed.
- A recipe is kept when any of your characters can learn it, not only the first one with that profession. Soulbound recipes and materials no longer say "mail it".
- "Sold or expired" now counts only the time your scans cover.
- Closing the auction house in the middle of a scan no longer replaces good prices with incomplete ones.
- Right-click a character in the character menu to forget it (one you deleted).
- Items whose data arrives late no longer stay "Loading".

## 1.13.0
- Shorter item tooltips: only the main lines (label, prices, whether it sells, the best choice, quests, the total of all your characters). Hold Alt for everything else. It can be turned off in the options ("Short tooltips").

## 1.12.0
- Mail panel: on the Send Mail page, a panel lists what you carry that your other characters can use. Prepare writes the name and attaches the items (12 in one mail); you check it and press Send. It can be turned off in the options.
- Your other characters' bags and bank are now labelled for the character they belong to: its class, level, professions, gear and the labels you chose there. Before, they were judged as if they were yours. Log in once with each character so Bags QoL can save its level and gear.

## 1.11.0
- Scan: the request waits until the auction house can take it, the wait for the first auctions is longer (60 seconds), and when nothing at all arrives the 15-minute countdown doesn't start, so you can try again at once.
- Bags for gathered materials (herbs, ore, leather, enchanting, engineering, gems) show what their contents are worth next to the free slots, also what you keep for a profession. Hover the title for the list, dearest first.

## 1.10.1
- The Bags QoL: Scan tab now goes after every other tab under the auction house window (Auctionator's too) and no longer moves them: with Auctionator, its tabs were pushed to the far side of the screen.
- The Scan tab keeps the same width while it scans (shorter status text): before, "Receiving 60,416 auctions..." made it grow past the edge of the screen.
- With no room left for the Scan tab in the row (more tabs than the window is wide), it becomes a button inside the window, at the bottom next to your gold, clear of other buttons.

## 1.10.0
- Disenchant next: the button now gives the item to Disenchant only once the spell is cast. If the cast fails (a cooldown, another spell, a second click), nothing happens: before, the item could be equipped instead.
- Mail and plate count as upgrades only from level 40, and off-hand weapons only for classes that fight with two: before, a hunter kept mail it couldn't wear yet.
- Spell reagents of other classes go by their price instead of being kept.
- Recipes show the skill they need ("needs 260, you have 143"). One that needs far more than your skill (over 75 points) goes by its price, like materials.
- Grey and white items whose auction price comes from only one or two listings, for little, go to the vendor: that price is often never paid.
- Each scan now follows the price history of the items your other characters carry too, not only yours.
- Before the first scan, the bags window says at the top how to sort items by price.

## 1.9.3
- Scan: the auction house is much smaller in the morning, when many auctions have run out overnight, and that list was taken for a cut one, so your prices weren't updated. Once two scans at about the same hour agree, Bags QoL remembers that length for 3 days and the next morning's first scan counts.
- The Argent Dawn Commission is always kept, with what it is for: wear it in the Plaguelands to loot Scourgestones.
- Cosmetic items, like the Red Winter Hat, are kept for looks: they were offered for disenchanting, which the game doesn't allow.

## 1.9.2
- Materials, reagents and other items you can sell at the auction house now show the price your scans found also outside your bags: in the auction house, in chat links and in other windows.
- Scan: after "Reading 100%" the status now says what it is doing (gear versions still to come, then the prices) instead of staying at 100%. That last part is also about half as long now, so tooltips go back to normal sooner.

## 1.9.1
- Favorites: drag an item onto the star at the bottom of the window, or Alt+click it. It gets a gold star and its own section at the top of Keep, on all your characters, and is never sold, destroyed or put in the bank.
- The Drakefire Amulet (Onyxia's Lair) and the Seal of Ascension (Upper Blackrock Spire) are always kept: they were offered for disenchanting.
- A quest item a chain still needs (like the Amulet of Draconic Subversion for the Onyxia attunement) is no longer called safe to destroy when its first quest is done: it stays until the chain is over.

## 1.9.0
- Overview: quest items are split into quests not taken yet, repeatable quests, rewards of a quest (keys and tools), WoW Forever items and items no quest uses. Hover a line to see its items, each with its quests, their level and where they are.
- Quest item tooltips say where a quest you can still do is, whether it is grey for you, and which quest gave you a key or a tool no quest asks for.
- Overview: the gold of your other characters on this server, as it was when you last played them, and the gold of all of them together.
- Soulbound odd items with no use and a vendor price, like a Gold Nugget, now go to Sell instead of Keep.

## 1.8.1
- Fixed for games in other languages (German, French, Spanish, Russian and others): your professions were not recognised, so their materials went to Sell or Auction and Disenchant was never advised. Healthstones, Soulstones, Spellstones and Firestones are now always kept in every language too.

## 1.8.0
- Bags QoL no longer reads any other addon. Which quest an item is for now comes with it (the classic quests, from CMaNGOS), so Questie is no longer needed. WoW Forever's own new quests are known from your quest log and remembered once seen there; their items are never called safe to destroy.
- The upgrade arrow no longer comes from Forever Leveling BiS: a green arrow now marks gear of a higher item level than what you wear in that slot.
- Scanning keeps asking for the versions of gear while the game still sends them (up to 20 tries), and shows how many are left.
- Crates, pouches and other things you open stay in your bags until opened, even when the closed one has an auction price.
- New: Bags QoL now knows every profession recipe of WoW Forever, read from the game's own files, its new recipes included. A material is kept while one of your professions (or your other characters') still gets skill-ups from it, and its first skill-up is within 75 points of your skill: Runecloth for Tailoring from 210, Kingsblood for an Enchanting glove enchant, pearls, gems, spices and many more. Materials you are past, or whose next skill-up is more than 75 points away, go by price, like Bolt of Linen for a Tailoring of 143.
- Disenchant uses the original game's table: shields and off-hand items give what weapons give, and the best items give 2 essences, not 2.5.
- An item vendors of your faction always sell is never valued above their price (the game's own), wherever the auction house lists it. This counts for a label you set yourself too.
- New: green and blue gear is priced by its own version. "Of the Eagle" and "of the Champion" share one item but not one price: each now has its own, when at least 3 like it are listed. With fewer, the tooltip says that the price is for all its versions, and gear goes to Auction, to check it first, when the few like it cost clearly more. Scan once to get the new prices.
- The best food and drink (level 45) is no longer "too low" from level 56. Potions, elixirs and food that nothing better replaces are kept too, for the classes that use them: Free Action, Invisibility, Swiftness, the protection potions, Arcane Elixir, Nightfin Soup and others.
- Quest items no known quest asks for, like Darkmoon cards, now say "Can sell" with their auction price. They stay in Quest and are never sold for you.
- Green items and recipes without a known auction price say so, and Sell all, auto-sell and Make Room leave them alone.
- The tools of your professions, the reagents of your class, and weapon stones and oils your class uses are now kept.
- Disenchant: items the game does not let you disenchant no longer get the label, and if it refuses one, Bags QoL remembers it. Green weapons of item level 21 to 30 count the cheaper of the two essences they may give.
- "Sell it before you equip it" no longer shows on gear you can't wear.

## 1.7.0
- Disenchant: any Enchanting skill can disenchant any item on WoW Forever, so higher items are no longer left to Sell or Auction. Green items of item level 21 to 40 now count 1 to 2 essences, the auction cut is taken from the materials, and Disenchant is advised only when it pays at least 50 copper more.
- Auction prices: a few pieces listed for next to nothing no longer hide the real price: the cheapest 5% of what is listed is skipped. The price history starts again from your last scan, so the change doesn't look like a jump. Scan once to get the new prices.
- Fixed: the auction house scan could stop at a pause of the server and take a small part of the list for all of it, with prices too high. It now waits longer, and a list much shorter than the last one no longer replaces your prices.
- Quest items whose quests are over now say "Can sell" instead of "Can destroy" when the auction house or a vendor pays for them. They stay in Quest and Make Room never offers to destroy them.
- Recipes you already know, and ammo and quivers your class doesn't use, are no longer always kept: they go to whoever pays more.
- New: after an update with something new, a small window shows what's new, once. "Don't show again" (or Options) turns it off for all your characters, and /qb new opens it at any time.

## 1.6.0
- New: drag an item onto a section to change its label, Quest included. While you hold it, the sections light up and all five labels show at the bottom of the window. The item stays in its slot; only its label changes.
- Alt+click now puts a label you chose back to automatic, or makes an automatic item always Keep.
- The auction price in the tooltip always says how old it is (for example 2h ago), not only after 3 days.
- Options is now a panel beside the bags, in three groups, and no longer covers your items. Overview, Options and Appearance open in the same place, one at a time. Make Room has - and + buttons for its number, and a click on its name turns it off or on.
- Fixed: things you use but never wear, like a warlock's Spellstone, showed an item level and sat in Gear. Now they have no level and are in Consumables.

## 1.5.0
- New: the keyring has its own section in the bags window, with your keys and a slot to drop another one on. The game's keyring button opens it. Keys are always kept and never offered to sell or destroy. Your other characters' keys are shown too.
- New: the backpack button of the game's bag bar shows your free slots out of all of them (for example 5/89), orange at the Make Room limit and red when your bags are full. Options can turn it off.
- Upgrade arrows now come from Forever Leveling BiS, when it is installed and its Bag upgrades setting is on: it knows the stats your spec needs, while the old arrow only looked at the item level. Green: an upgrade now; blue: once you have the level; gold: good at level 60 (blue and gold are turned on in its settings too). Without it there are no arrows.
- An item with an upgrade arrow is always kept, also when its item level is lower than what you wear or its quality is poor (a label you set by hand still wins).
- Fixed: an item that starts a quest already in your log was treated as another character's.

## 1.4.3
- New: themes, your own colors and a see-through background (Options, Appearance, or /qb look). Six themes: Classic gold, Shadow purple, Horde red, Alliance blue, Forest green and Minimal dark. One look for all your characters.
- New: your Tarnished Undermine Reals at the bottom right of the bags, from level 55 or once you have some. The number turns orange when you can't hold more. Works for your other characters too.
- Fixed: the auction house scan stopped after 30 seconds, while auctions were still arriving. Some prices were missing or too high, and the price history (trend, sold or expired, the selling dot) was never saved. It now waits until the whole list is there.
- Your characters on the same server and faction now share auction prices and price history: one scan is enough for all of them. (Bags QoL took a character's surname for its realm.) Prices already saved are joined when each character logs in.
- Materials used by the professions of another character of yours with the same first name are now recognized, once that character has logged in with this version.
- Tooltips and the character menu show the full name, "Name Surname".
- New Overview window beside the bags (the coin button, or /qb overview): what your things are worth, your quest items and which ones you can destroy, and what sells well over its average price right now.
- Average price in the item tooltip, from your auction house scans of the last 14 days (it needs scans on 3 different days), with "Good time to sell" or "wait if you can".
- The new-item glow is only on what you just got: one more Soul Shard no longer lights up all the others.

## 1.4.2
- Make Room offers first the quest items whose quests are over for you (worth nothing), then the cheapest items in Sell.
- Materials some quests still ask for show those quests in the tooltip; one a quest in your log needs is kept (Sell all leaves it alone). Needs QuestieDB.
- Quest items: the tooltip lists the quests each one is for and where you are with them (in your log with progress, done, not taken, another class or race, repeatable; the other faction's quests are never shown), and the label says "Keep: quest in your log", "Can destroy: its quests are done", "Can destroy: no quest for your faction uses it" or "Not for you". Which quest an item is for comes from QuestieDB when it is installed (optional); without it, only the quests an item starts and the quests in your log.
- Item tooltips: all Bags QoL lines are grouped under a gold "Bags QoL" title; the label line no longer repeats "Bags QoL:".
- Soulbound items you can only sell to a vendor no longer repeat the vendor price in a Vendor / Auction / Best comparison.
- Items that start a quest always go to Quest (also in saved banks and other characters' bags).

## 1.4.1
- Item tooltips: soulbound items say so instead of "No auction price"; the vendor price of one and of the whole stack; characters with the same name show their realm; "Total on account"; "Alt+click to change the label" moved to the bottom.
- Buying a bank bag slot no longer shows "BagsQoL has been blocked from an action only available to the Blizzard UI": Buy bag slot now presses the game's own Purchase button for you, so the game just asks you to confirm, with the price (the game's bank window stays out of sight).
- At the banker you can look at your other characters' bags too (the bank window keeps showing your own bank).
- No more "Cannot anchor to a region dependent on it" error at the auction house when another addon puts its tab after the Scan button.
- Disenchant summary says "this item" for one item.

## 1.4.0
- Make Room: when your bags are almost full (3 free slots by default, change it in Options), the cheapest items in Sell get numbers 1, 2, 3, and a Make room button destroys number 1 to free a slot. It always asks first, one item per click, and only takes what Sell all would sell.
- The free-slot count turns orange when your bags are almost full and red when they are full.
- Weapons and armor show their item level, a green arrow when they are better than what you wear, and BoE when they bind on equip and aren't bound yet (Options can turn it off). Works without Pawn.
- Buy back: after Bags QoL sells for you, a Buy back button undoes the whole last sale (it asks first, with the price).
- Bags QoL learns: if you buy back an item it sold, that item is always kept from then on.
- /qb room <number> sets when Make Room starts (0 turns it off).
- Disenchant materials in tooltips show their icon: icon, count, name (chance).
- Your other characters: click your name under the title to see the bags, bank and gold of your other characters (as saved at their last login). Back returns to yours.
- Does it really sell? Items in Auction get a dot from your scans: green sells fast, yellow slowly, red hardly ever. The tooltip says how many go a day and how many are listed.
- The Disenchant section shows what its items are worth in materials; hover its title to see all the materials you'll get, with icons.
- Old prices: when you open the auction house and your last scan is more than 3 days old (or you never scanned), a reminder appears and the Scan tab glows.
- The window header is tidier: Bank, Options, Sort and Sections are now small icons (their name shows on hover), the close button sits inside the header, and nothing overlaps in a narrow window.

## 1.3.2
- Item tooltips show the auction price from your scans on every item, Keep included (materials, dusts...).
- The bank's Sort button stays visible away from the banker, greyed out, and its tooltip says why.

## 1.3.1
- Safer tooltips: if something goes wrong in Bags QoL's tooltip lines, the error is shown once and the tooltip keeps working.
- Deposit materials and Take to sell no longer get stuck if one move fails.
- Disenchant material names in tooltips load correctly on this client.
- Fishing poles are always kept (every class can use them).
- Fixed a Lua error when placing the Disenchant next button ("Cannot anchor protected frames to regions").

## 1.3.0
- New bank window, with its own place and size. At the banker it opens next to your bags; right-click moves items between them.
- Bank button in the bags window: see your bank anywhere (what was there at your last visit).
- Your bank is sorted into the same sections (Keep, Quest, Auction, Disenchant, Sell), with search and sort.
- Bank bag slots row: see the bags in your bank, swap them for bigger ones, buy new bag slots.
- Option to use the game's bank window instead.
- Item tooltips show how many you have in your bags and bank, and on your other characters (Options can turn it off).
- At the banker: Deposit materials puts the trade goods your professions use in the bank; Take to sell takes out what is marked Auction or Sell.
- Price trend in the tooltip: how the lowest price moved in 8, 12 and 24 hours, and how many are listed (from your scans; bank items are followed too).
- Keep is split into Gear, Consumables, Materials and Other (Options can turn it off).
- Disenchant next: a button on the Disenchant section disenchants the least valuable item, one per click.
- Tooltip on green and blue gear: what disenchanting gives, vendor vs auction vs disenchant, and which pays most.
- An X in the search box clears the search.
- /qb bank opens the bank, /qb reset puts both windows back.

## 1.2.0
- New name: Bags QoL (was QoL Bag).
- New items glow until you hover them.
- Option: loot everything at once, with or without Shift.
- "Sold or expired" estimate in the tooltip, from your auction house scans.
- Many fixes to the item rules (soulbound items, weapons, armor types, books and grimoires, item enhancements) and to selling.
