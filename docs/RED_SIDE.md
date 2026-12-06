# Red side — what we are fighting

Design notes. The server does not run this yet. The running factory and outpost behavior is at the bottom of this file, and in `mission/src/ctd/factories.lua` and `mission/src/ctd/outposts.lua`.

Blue is human players. Red is all AI. The zones are shaped along the direction of the fight.

## The four zone types

| Zone | Size | What sits in it | Does it come back |
| --- | --- | --- | --- |
| Ambient field | One zone, tens of miles wide by tens of miles long, shaped toward the fight | Very sparse clusters, in the woods and in random spots, so a flank is not empty | No. These units do not respawn and are not reinforced |
| Roadblock | A few hundred meters across, the size of the roadblock itself | Red roadblock units | Not decided |
| Outpost | About 5×5 miles, or 10×10 miles | The outpost in the middle. Red units spread thinly around it. AAA and flak in the zone | See reinforcement, below |
| Factory | Its own trigger zone, factory in the middle | Red units around the factory, a bit denser than an outpost. SHORAD and AAA: Tors, Strelas, and the same class of system | The factory can be repaired. See factory attack |

## How a slice is laid out

Roadblock zones sit on the major MSRs, in the general direction of the fight.

Outposts come in clusters. A cluster is a larger zone, about 25×25 miles, with 3 to 6 outposts spread through it and one factory inside that same zone. The factory is what feeds those outposts.

The ambient field is the big sparse layer over the ground between those sites. It is there so Red is not only sitting on the road and on the outpost.

## Reinforcement

Three ways to replace losses at an outpost. One of these gets picked. They are not combined until that choice is made.

1. A Red unit in an outpost zone gets hit. The factory immediately spawns that same type, and it drives to replace the one that was hit.
2. Every other unit that gets hit spawns one replacement. Same drive-to-replace.
3. The outpost is attacked. The factory immediately sends one reinforcement column of random makeup, then keeps sending columns on a random delay until the outpost is captured by Blue or held by Red.

Option 3 grows the unit count fast. If that option is the one used, the column timer starts when the outpost is actually destroyed. It does not start on the first shot.

## Capturing an outpost

All of these have to be true:

- Every Red unit inside a small circle around the outpost is dead.
- One Blue unit is inside that circle.
- That Blue unit holds for a timer.

The timer is the travel time from that outpost's factory to the outpost. A closer factory means a shorter hold. A far factory means a longer hold.

## Hitting a factory

A factory can be struck before its outposts are taken. The strike has to get through the Tors and the other air defense on that site, and it takes fixed wing.

The repair has to be stopped or the factory comes back. Two ways to do that, and one of them gets picked:

- A timer, and the factory stays dead when the timer runs out.
- A Red repair helicopter, the same idea as the old campaign. Kill the helicopter and the factory stays dead.

## Still open

- Which of the three reinforcement rules to build.
- Whether roadblock units come back at all.
- Timer or repair helicopter for the factory.
- The exact outpost-zone size: 5×5 miles or 10×10 miles.
- How small the capture circle is.
- How "the outpost is attacked" is detected, if option 3 is the one used. The note already says the column timer waits until the outpost is destroyed.

## What the scripts do today

This is the baseline the notes replace. It is not the design above.

- A factory is a `CTD_FACTORY_` zone. Life is active, then destroyed, then captured. Destroyed means red smoke, slower convoys, and an Mi-26 from the nearest `CTD_REDHELI_` zone. The Mi-26 is launched every 20 minutes. If it lands within 400 m, the factory is repaired and its statics come back. Capture is 4 Blue ground units inside 500 m. That hold is stored on the save. The factory is removed on the next mission start. A destroyed factory that was not held is active again on the next start.
- While a factory is active it sends a convoy about every 4 minutes, and no more than 2 convoys at once. A damaged factory waits 15 minutes. The convoy drives to the `CTD_AO_` area that factory is closest to, if that area has fewer than 3 garrison groups.
- An outpost is a `CTD_OUTPOST_` zone. The script watches the Red statics in the zone. When those statics are dead, a circle of 1.5 nautical miles opens. Blue only in that circle starts a hold of 10 to 15 minutes, then the outpost is captured and the nearest area within 20 km stops getting convoys. Red only in the circle repairs the outpost. Both sides, or neither, leaves it contested and the hold does not run.
- Areas spawn 3 garrison groups from the Red templates when the mission starts, inside the `CTD_AO_` zone (3000 m if the zone has no radius). Those groups are not saved.
