# Chuck's Thunderdome

Read `docs/FRAMEWORK.md` before editing, and update the section for any mechanic you change before you finish. That file is what the next agent reads. Host and save rules also live in `.cursor/rules/dcs-host.mdc`.

New work starts from `main`. That is the copy the game runs. Every agent's build was merged into `main` on 2026-12-09. Work on `main`, or on a short branch merged back the same day, and keep `lua5.1 tests/run.lua` green there. An old branch is an old copy: do not fix it, and do not merge it over `main`.

The owner hosts LAN tests from the DCS client on a personal PC. The live war runs on the dedicated server in the QEMU VM `Chucks_Win_VM` (Windows user `chuck`). Its profile is `C:\Users\chuck\Saved Games\DCS.dcs_serverrelease`. Scripts on the test PC are in `Saved Games\DCS\Missions\Thunderdome`. The campaign save is the separate folder `thunderdome` under whichever profile is running. Host the newest of `td_syria_a.miz` and `td_syria_b.miz`, which the hook writes from the save; `td_syria_start.miz` starts a fresh war. Do not respawn units from `persistence/Thunderdome.json` inside a mission file.

That test PC runs a private worker named `thunderdome` (worker id `4a27248c-f9ca-4f4d-ba27-adaab909f4a5`). Its folder is `C:\Users\Hill\Saved Games\DCS`. When you need the live log, a mission, or the campaign save, ask that worker. Do not guess what `dcs.log` or a `.miz` contains. Read `docs/FRAMEWORK.md` under "The host PC".
