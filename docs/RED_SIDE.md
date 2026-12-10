# Red side — what we are fighting

Blue is human players. Red is all AI. The zones are shaped along the direction of the fight. Zone sizes are drawn by hand. `docs/FRAMEWORK.md` is the running behavior.

## The four zone types

| Zone | Size | What sits in it | Does it come back |
| --- | --- | --- | --- |
| Area (`CTD_AO_`) | You draw it. One cluster per 30 km², 16 clusters at most | Clusters of 2 to 6 vehicles, spread through the zone. No Strela | No. A wiped zone stays empty on the next start |
| Roadblock | A few hundred meters across. You draw it | 4 to 10 random vehicles. No SA-15 and no Strela | No. A wiped zone stays empty on the next start |
| Outpost | You draw it | One road-outpost static in the middle, vehicles around it inside the zone | Every other loss inside the zone spawns one random vehicle. Destroying the static sends one column |
| Factory | You draw it | The factory in the middle, denser units, SHORAD and AAA (Tors, Strelas) | A repair helicopter rebuilds it by landing |
| SA-5 (`CTD_SA5`) | You draw it. Bigger spreads the site | One battery. Radars near the middle, 150 m apart when the zone allows. Six launchers on the border. No F10 mark | A dead Square Pair stays down until the next launch. A launch places a full battery again. Other units are not rebuilt |

## How a slice is laid out

Roadblock zones sit on the major MSRs, in the general direction of the fight.

Outposts come in clusters. A cluster is a larger zone, about 25×25 miles, with 3 to 6 outposts spread through it and one factory inside that same zone. The factory feeds those outposts.

The `CTD_AO_` zone is that sparse layer. Draw it over the ground between the road and the outposts.

## Reinforcement

Every other red ground unit killed inside the outpost's editor zone is replaced by one vehicle. The pool is armor, IFV, APC, AAA, artillery, and infantry. The replacement stays in the zone. Odd-numbered losses spawn nothing.

When the outpost statics are destroyed, one column spawns at the nearest living factory and drives to the outpost at 40 km/h. It is 10 to 20 vehicles: armor, soft vehicles, AAA guns, and one Strela (`CTD_TPL_RED_SAM`).

## Rearming

Each red ground unit is handled on its own. When any of its weapons runs out, a hidden red ammo truck is placed beside it 2 minutes later (testing value, `config.redRearm.seconds`). Each SA-5 launcher that fires gets its own. DCS refills the unit where it stands, and the truck leaves once the unit is full, after at least 3 minutes. The unit is not rebuilt. SA-5 launchers are refilled the same way. Blue ground is not refilled by the script. A player flies a rearm truck out to it.

## Capturing an outpost

The circle is 5 statute miles across and is drawn for everyone.

- Red paints the circle when any red ground unit is inside it.
- Blue paints it when no red unit is inside it and at least one blue unit is.
- Yellow paints it when neither side is inside.

The clock starts when the outpost statics are destroyed. It lasts the column's drive from the factory. At the end, a blue circle is captured and a red circle is repaired. A yellow circle stays destroyed. Red arriving later repairs it. Blue arriving later does not take it.

## Roadblocks

Each `CTD_ROADBLOCK_` zone seeds 4 to 10 vehicles once. Nothing replaces a loss. When they are all dead, later mission starts leave that zone empty. A restart while they are still alive seeds a new set, because those vehicles are not kept in the save.

## Hitting a factory

A factory can be struck before its outposts are taken. The strike has to get through the Tors and the other air defense, and it takes fixed wing.

A `CTD_REDFARP_` zone spawns the pad. When a factory is destroyed, the Mi-26 appears on that pad with the engines running, lifts on a hot-takeoff waypoint, and lands on a landing waypoint 150 m beside the factory. On the ground within 400 m, the factory is rebuilt. Killing that helicopter leaves the factory dead until the next one lands. `CTD_REDHELI_` is only the fallback when no red FARP zone exists. The Mi-28 still launches in the air.

## Still open

- A factory zone does not grow its own building. One red static building still has to sit in `CTD_FACTORY_` or the factory never breaks.
- Each template group should be the vehicles you want copied. The script spawns the first vehicle of that group.
