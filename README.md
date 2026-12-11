# Bags QoL

**All your bags in one window, with every item sorted by what to do with it: Keep, Quest, Auction, Disenchant or Sell.**

Made for **World of Warcraft: Forever**. Light, free, and it needs no other addon.

## Why Bags QoL?
Most bag addons only put your items in order. Bags QoL also tells you **what each item is worth to you**: keep it, post it at the auction house, disenchant it or sell it to a vendor. It reads the auction house by itself, so you don't need Auctionator or TSM.

## Features

### Bags
- **One bag window** that replaces the default bags. Resize it from the corner; items rearrange to fit.
- **Smart sections**: every item gets a label from its vendor price, its auction price, its disenchant value, your level, your gear and the professions of your characters.
- **Keep** is split into **Gear, Consumables, Materials and Other** (optional).
- **Search** with a quick **X** to clear it, **sort**, collapsible sections, and special bags (soul bags and others) in their own sections.
- **New items glow** until you hover them.
- **Item level on weapons and armor**, a **green arrow** when a piece is better than what you wear, and **BoE** on items that bind on equip and are not bound yet (optional).
- **Make Room**: when your bags are almost full, the cheapest items in Sell get the numbers **1, 2, 3**, and the **Make room** button destroys number 1 to free a slot. It always asks first, one item per click. The free-slot count turns orange, then red when your bags are full. Set when it starts in the options or with `/qb room <number>`.
- **Alt+click** an item to set its label by hand.

### Selling and the auction house
- **Built-in auction house scan**: press **Bags QoL: Scan** at the auction house. It reads the whole auction house in a few seconds (the game allows one full scan about every 15 minutes).
- **Auction price** in every item tooltip, each and for the whole stack.
- **Vendor vs auction vs disenchant** in the tooltip of green and blue gear: what disenchanting gives, what each option pays, and which one **pays most**.
- **Price trend**: how the lowest price moved in the last 8, 12 and 24 hours, and how many are listed.
- **Sold or expired**: an estimate of how well an item sells, from one scan to the next.
- **Does it really sell?** Items in the Auction section get a dot from your scans: **green** sells fast, **yellow** slowly, **red** hardly ever.
- **Old prices reminder**: when your last scan is more than 3 days old, the auction house reminds you and the Scan tab glows.
- **Sell all** at merchants, plus optional **auto-sell of grey items**.
- **Buy back** the whole last sale in one click (it asks first, with the price). If you buy back an item Bags QoL sold, it is **always kept** from then on.
- **Disenchant next**: one click disenchants the least valuable item of the Disenchant section.
- **Disenchant summary**: hover the Disenchant title to see all the dusts, essences and shards you will get, with icons and their value.

### Bank
- **Bank window** with its own place and size, sorted the same way as your bags.
- **See your bank anywhere** with the Bank button (what was there at your last visit).
- **Deposit materials**: puts the trade goods your professions use in the bank in one click.
- **Take to sell**: takes out everything marked Auction or Sell.
- Swap and buy bank bag slots.

### All your characters
- **See the bags, bank and gold of your other characters** from anywhere: click your name under the title and pick one.
- Item tooltips show **how many you have** in your bags and bank, and on **your other characters**.

### Other
- **Loot everything at once**, with or without Shift (optional).
- Every extra can be turned off in the options.

## Commands
- `/qb` or `/bagsqol` opens and closes the bags
- `/qb bank` opens the bank
- `/qb room <number>` sets when Make Room starts (0 turns it off)
- `/qb reset` moves the windows back
- `/qb clear` removes the labels you set by hand
- `/qb perf` measures what takes time

## Feedback
Found a bug or have an idea? Leave a comment on the CurseForge page. Please say what you did and copy any Lua error you see.

## License
GPL-3.0. See [LICENSE](LICENSE).
