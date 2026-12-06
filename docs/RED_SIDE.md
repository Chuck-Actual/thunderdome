# Red side — what we are fighting

Blue is human players. Red is all AI. The zones are shaped along the direction of the fight. Zone sizes are drawn by hand. `docs/FRAMEWORK.md` is the running behavior.

## The four zone types

| Zone | Size | What sits in it | Does it come back |
| --- | --- | --- | --- |
| Ambient field | One zone, tens of miles wide by tens of miles long, shaped toward the fight | Very sparse clusters, in the woods and in random spots, so a flank is not empty | No. Not built yet |
| Roadblock | A few hundred meters across. You draw it | 4 to 10 random vehicles. No SA-15 and no Strela | No. A wiped zone stays empty on the next start |
| Outpost | You draw it | The outpost statics. Red units in the zone. AAA and flak | Every other loss inside the zone spawns one random vehicle. Destroying the statics sends one column |
| Factory | You draw it | The factory in the middle, denser units, SHORAD and AAA (Tors, Strelas) | A repair helicopter rebuilds it by landing |

## How a slice is laid out

Roadblock zones sit on the major MSRs, in the general direction of the fight.

Outposts come in clusters. A cluster is a larger zone, about 25×25 miles, with 3 to 6 outposts spread through it and one factory inside that same zone. The factory feeds those outposts.

The ambient field is the big sparse layer over the ground between those sites. It is there so Red is not only sitting on the road and on the outpost. That layer is not in the script yet.

## Reinforcement

Every other red ground unit killed inside the outpost's editor zone is replaced by one vehicle. The pool is armor, IFV, APC, AAA, artillery, and infantry. The replacement stays in the zone. Odd-numbered losses spawn nothing.

When the outpost statics are destroyed, one column spawns at the nearest living factory and drives to the outpost at 40 km/h. It is 10 to 20 vehicles: armor, soft vehicles, AAA guns, and one Strela (`CTD_TPL_RED_SAM`).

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

Put a `CTD_REDFARP_` zone on each red FARP. The Mi-26 and the Mi-28 launch from the nearest one. A helicopter on the ground within 400 m of the destroyed factory rebuilds it. Killing that helicopter leaves the factory dead until the next one lands. `CTD_REDHELI_` is only the fallback when no red FARP zone exists.

## Still open

- The ambient field is not built.
- The older `CTD_AO_` garrisons and their factory convoys are still running beside the outpost column.
- Each template group should be the vehicles you want copied. The script spawns the first vehicle of that group.
