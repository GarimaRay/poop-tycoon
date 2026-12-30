# Poop Tycoon 💩

![Poop Tycoon](images/thumbnail-1920x1080.png)

A Roblox tycoon game. Claim a plot, buy toilets and conveyors, sell poop for cash, find rare poops and climb the leaderboards.

## How it plays

- **Your plot:** claim a plot, then buy toilets, conveyors, upgrades and more land with the cash your poop earns. Workers and animals (cows, bears and more) on your Animal Farm earn for you too.
- **Rare poops:** every drop rolls a rarity, from Common up to Secret. When a rare one drops, a Keep or Sell popup appears. Kept poops go to your Poop Inventory and give a collection bonus.
- **Auction House:** list poops at a fixed price, or enter them in a live auction that runs every 10 minutes.
- **Arcade:** vending machines and free mini games (Toilet Toss, Plunger Whack, Claw Machine, Flush Race) that win luck boosts.
- **Poop Obby:** 5 stages with checkpoints, vanishing tiles, bobbing poop balls and spinning plunger bars. Your time goes on the FASTEST OBBY board.
- **VIP Lounge:** VIP players get a lounge with its own poop machine, a Wall of Fame, a custom sign over their plot and wall paint.
- **Leaderboards:** most poop sold, most rebirths, rarest poop, obby wins and fastest obby time.
- **Extras:** rebirths, a daily spin, codes, server events, toilets you can sit on and a landscape layout for phones and tablets.

## Files

Scripts are exported from the Roblox place. `.server.lua` = Script, `.client.lua` = LocalScript, plain `.lua` = ModuleScript.

| Path | What it is |
|---|---|
| `src/ReplicatedStorage/PoopTycoonConfig.lua` | Prices, poop rarities and odds, game pass and product ids, codes, colors |
| `src/ServerScriptService/PoopTycoonServer.server.lua` | All server logic: plots, droppers, selling, rebirths, workers, farm, auctions, arcade, obby, VIP, purchases, saving and leaderboards |
| `src/StarterPlayerScripts/PoopTycoonHUD.client.lua` | The on-screen UI: cash bar, shop, inventory, auction screens, rare poop popup, obby timer, VIP sign editor |
| `src/StarterPlayerScripts/VIPDoorClient.client.lua` | Lets VIP players walk through the VIP Lounge door |
| `images/` | Game icon and thumbnail |

The map itself (plots, hub, Auction House, Arcade, obby and VIP Lounge) lives in the Roblox place, not in this repository.
