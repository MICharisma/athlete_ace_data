# Past NHL season rosters

This batch gives completed NHL seasons their rosters: every player who appeared for each club, from the NHL web API, one season per directory. The pilot is 2015–16 (captured 2026-12-13); 2016–17 through 2020–21 were captured 2026-12-14; 2021–22 through 2025–26 were captured 2026-12-15. Seasons, Campaigns and alignments already came from the championship history batch.

| Season | Clubs | Roster entries | Players | With playoff games | Bound to catalog players | New players |
| --- | --- | --- | --- | --- | --- | --- |
| 2015–16 | 30 | 1,067 | 992 | 368 | 253 | 739 |
| 2016–17 | 30 | 1,053 | 986 | 366 | 868 | 118 |
| 2017–18 | 31 | 1,067 | 985 | 362 | 892 | 93 |
| 2018–19 | 31 | 1,099 | 1,003 | 355 | 928 | 75 |
| 2019–20 | 31 | 1,053 | 979 | 558 | 906 | 73 |
| 2020–21 | 31 | 1,078 | 1,015 | 361 | 952 | 63 |
| 2021–22 | 32 | 1,212 | 1,125 | 365 | 1,051 | 74 |
| 2022–23 | 32 | 1,161 | 1,060 | 362 | 1,006 | 54 |
| 2023–24 | 32 | 1,097 | 1,023 | 366 | 992 | 31 |
| 2024–25 | 32 | 1,143 | 1,027 | 359 | 1,001 | 26 |
| 2025–26 | 32 | 1,123 | 1,038 | 372 | 1,038 | 0 |

## What a roster means

For a completed season, the appearance union is every player in the club's regular-season (`club-stats/{CLUB}/{SEASON}/2`) or playoff (`…/3`) statistics. Through 2022–23, `/roster/{CLUB}/{SEASON}` still matched that union and is the capture's player source. From 2023–24 on the roster endpoint returns a partial snapshot, so the capture builds from club-stats and fills birthdates from the roster or `/player/{id}/landing`. Traded players are listed by each club they played for.

- James Reimer, traded from Toronto to San Jose in February 2016, is on both rosters.
- Pontus Åberg (the NHL spells him "Aberg"), who played only two playoff games for Nashville, is on Nashville's. So the listing is the season's appearance union, not the regular-season list alone.

Each club gets a Roster of kind `season_appearance_union` with `coverage: complete`. Each player gets an Activation and a RosterEntry, whose details keep the NHL ID, the listed position, and regular-season and playoff games played. When another batch already defines that Activation code, this batch reuses it and emits only the RosterEntry; observation codes are defined in one file only. Players who never appeared, such as scratches and call-ups who didn't play, are absent. Like the NBA history rosters, these don't establish membership dates.

## Identity

Players are bound once per season by `build_nhl_rosters.rb --bind`, which writes `{season}/identity_bindings.json`. The build reads only that file, so its output doesn't depend on the catalog it writes to. Binding order:

1. **The catalog player already carrying the NHL ID:** a `HCK-NHL-PLAYER_{ID}` alias, the 2026 coverage bindings (`sources/coverage_2026/report.json`), or the 2025 capture's source keys (`sources/coverage_2025.json`). 252 players in 2015–16.
2. **A reviewed override** in `identity_overrides.json`. One in 2015–16: Nick Leddy, whose catalog code is the legacy `HCK-NHL-CHI-2010-LEDDY_NICK`. The reviewed gamecenter capture `sources/leddy_game_20220322.json` gives his NHL ID.
3. **The one unbound catalog player with the same name and birthdate.** None in 2015–16.
4. **Otherwise a new Player**, `HCK-NHL-PLAYER-{LAST}_{FIRST}`, with name, birthdate and the season's headshot. A new player whose name another player already holds gets `_SOURCE_{NHL ID}`. None in 2015–16.

A same-named catalog player with no NHL ID and no birthdate, or two such players, stops binding until an override decides it. Every bound player gains its `HCK-NHL-PLAYER_{ID}` alias, so later seasons bind by ID.

## Season notes

- **2017–18:** Vegas joins; 31 clubs.
- **2019–20:** COVID-shortened regular season; playoffs in the bubble. Stats game type `3` still returns playoff appearances (checked in the capture).
- **2020–21:** Division realignment is already in the Campaigns; the capture reads clubs from those files.
- **2021–22:** Seattle joins; 32 clubs. Nick Leddy's DET and STL Activations are already defined by `yaml/nhl_leddy_2021_2022.yaml` with code `…-PLAYER-LEDDY_NICK`, so these rosters reuse them.
- **2022–23:** Leddy's STL Activation is already defined by `yaml/participation/nhl_leddy_history.yaml`, so these rosters reuse it.
- **2023–24 onward:** `/roster/{CLUB}/{SEASON}` no longer equals club-stats; capture builds from club-stats (see above).
- **2024–25:** Utah Hockey Club (`UTA`) replaces Arizona in the Campaigns; the API uses `UTA`, not `ARI`.
- **2025–26:** Completed season (captured after it ended). Utah's Campaign display name is Utah Mammoth; same `HCK-NHL-TEAM-UTA` team. All 1,123 Activations are already defined by `yaml/coverage_2025/nhl.yaml` and `yaml/play_roster_expansion/nhl.yaml`, so these rosters reuse them and add the 32 Rosters and 1,123 RosterEntries.
- If a club abbreviation 404s at the API, check the Campaign's abbreviation rather than hard-coding a substitute.

## Known gaps

- **No sweater-number periods.** The roster gives one number per player and club, with no dates, and players changed numbers mid-season. The number is kept in the capture only.
- **No positions as PositionAssignments.** The listed position is in each RosterEntry's details.
- **No games, appearances or statistics** beyond games-played counts.
- **Seasons before 2015–16** need their Seasons and Campaigns first (the "Earlier NFL, NHL and MLB seasons" batch). The capture reads each season's clubs from its catalog Campaigns.

## Regenerate

From the AthleteAce application root, with a UTF-8 locale:

```sh
mise exec -- ruby db/seeds/athlete_ace_data/scripts/capture_nhl_rosters.rb --as-of YYYY-MM-DD --seasons 2015   # network; season starting years, ranges allowed
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_nhl_rosters.rb --bind --seasons 2015                  # new seasons only; review the bindings file
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_nhl_rosters.rb
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_nhl_rosters.rb --check
mise exec -- bundle exec rails seeds:validate
mise exec -- bundle exec rails db:seed   # twice: the replay must create 0 records and report 0 conflicts
```

Bind and build one season before binding the next: a season's new players reach the catalog when it's built, and the next season then binds them by ID instead of creating them again. `--bind` refuses to overwrite a reviewed bindings file.
