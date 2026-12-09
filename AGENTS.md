# Chuck's Thunderdome

Read `docs/FRAMEWORK.md` before editing, and update the section for any mechanic you change before you finish. That file is what the next agent reads. Host and save rules also live in `.cursor/rules/dcs-host.mdc`.

New work starts from `main`. That is the copy the game runs. Bring finished work back onto `main` in small pieces and keep the campaign tests green. Do not replace `outposts.lua` or `factories.lua` with another branch. This copy keeps the drive-time outpost hold, the 10 to 20 vehicle column plus one Strela, the red-then-blue-then-yellow circle, the 5 km factory reveal, and the Mi-26 that lands beside the factory.

The owner hosts LAN tests from the DCS client on a personal PC. The dedicated server is a different computer and is not in use yet. Scripts on the test PC are in `Saved Games\DCS\Missions\Thunderdome`. The campaign save is the separate folder `Saved Games\DCS\thunderdome`. Host the newest of `td_syria_a.miz` and `td_syria_b.miz`, which the hook writes from the save; `td_syria_start.miz` starts a fresh war. Do not respawn units from `persistence/Thunderdome.json` inside a mission file.

That test PC runs a private worker named `thunderdome` (worker id `4a27248c-f9ca-4f4d-ba27-adaab909f4a5`). Its folder is `C:\Users\Hill\Saved Games\DCS`. When you need the live log, a mission, or the campaign save, ask that worker. Do not guess what `dcs.log` or a `.miz` contains. Read `docs/FRAMEWORK.md` under "The host PC".
