# WNBA

The WNBA is its own League, `BKT-LEAGUE-WNBA`, separate from the NBA, with Eastern and Western conferences. This batch gives it its Teams, their arenas and home tenancies, and complete seasons: a Season, a Campaign per club, and each club's appearance roster. Coverage is every completed season from 2016 through 2026 (captured on 2026-12-15 for the history years; the 2026 pilot was first captured on 2026-12-13 and rebuilt with the same as-of).

| Season | Clubs | Roster entries | Players | Players with playoff games | Bound | New |
| --- | --- | --- | --- | --- | --- | --- |
| 2016 | 12 | 166 | 158 | 82 | 55 | 103 |
| 2017 | 12 | 168 | 157 | 86 | 70 | 87 |
| 2018 | 12 | 165 | 157 | 81 | 86 | 71 |
| 2019 | 12 | 163 | 157 | 87 | 100 | 57 |
| 2020 | 12 | 154 | 145 | 81 | 104 | 41 |
| 2021 | 12 | 170 | 155 | 81 | 120 | 35 |
| 2022 | 12 | 183 | 166 | 83 | 166 | 0 |
| 2023 | 12 | 166 | 156 | 79 | 133 | 23 |
| 2024 | 12 | 171 | 157 | 89 | 137 | 20 |
| 2025 | 13 | 208 | 182 | 91 | 182 | 0 |
| 2026 | 15 | 260 | 238 | 91 | 0 | 238 |

Bound/New are from that season's `identity_bindings.json` when it was bound (newest first for 2025→2016; 2026 was the pilot). Later seasons reuse ESPN aliases, so a player counted as New in 2018 is Bound in 2017.

## Layout

- `teams.json` (reviewed): ESPN team ID → WNBA team code, territory and mascot, with the club's Basketball Reference abbreviation for the appearance check. Per-season overrides under `seasons` (or inclusive `from`/`through` ranges under `eras`, validated by `TeamIdentity::Resolver`) cover former names (San Antonio Stars for ESPN id 17 in 2016–2017); the Team code stays `LVA`. If a provider reuses an ID across different Teams, resolve it by source (ESPN), ID and season before assigning records (either via `teams.json` `seasons`/`eras` or `sources/team_identity_overrides.json`), and set the override's `team_code` to the full Team code for that era; historical/defunct Teams that are absent from the latest season still emit their `Team` record in their final captured season without an active `Membership` or open `Tenancy`.
- `venues.json` (reviewed): ESPN schedule venue names → Stadium codes, with the places and stadiums new to the catalog.
- `{season}/season.json`: the capture. `{season}/identity_bindings.json` (reviewed), `{season}/reference_check.json` (reviewed name variants), optional `{season}/appearance_patches.json` (reviewed ESPN box-score fixes), `{season}/report.json` and `{season}/catalog_codes.json`.
- Output: `yaml/wnba/{season}/season.yaml` (memberships, tenancies, rosters, entries, activations) and `yaml/catalog/BKT/WNBA/` (league, conferences, seasons, teams, campaigns, players), plus new places and arenas in `yaml/catalog/places/` and `yaml/catalog/venues/`.

## Sources

- **Clubs and conferences:** ESPN standings, `https://site.api.espn.com/apis/v2/sports/basketball/wnba/standings?season={YEAR}`. The `teams` endpoint ignores its `season` parameter and lists current teams, so each season's clubs come from the standings, which must report the requested season.
- **Team codes and names:** the WNBA's own team details on `https://www.wnba.com/teams` (each team's `ABBREVIATION`, `CITY` and `NICKNAME`), so codes follow the league (GSV, LVA, LAS, NYL, WAS), as NBA codes do. Historical Campaigns use the season override in `teams.json` when the standings name differs (SAS for San Antonio Stars).
- **Games:** every club's ESPN schedule for the regular season (`seasontype=2`) and playoffs (`seasontype=3`). Copies of a game in two clubs' schedules must agree. Dates are US Eastern days. Forfeits (e.g. Mystics–Aces, 2018-08-04) are completed with empty box scores and are left out of the capture.
- **Appearances:** each completed game's ESPN box score (`summary?event={id}`). A player with numeric minutes in a box score appeared for the club, including `0` (ESPN rounds sub-minute stints down; Basketball Reference still counts those games). ESPN marks some inactive players as having played with `--` for minutes; those are not appearances unless a reviewed `appearance_patches.json` include restores them. Optional excludes drop phantom 0-minute lines BR omits.
- **Players:** ESPN's core athlete records give first and last name, birthdate and headshot.
- **Check:** Basketball Reference's regular-season per-game table (`/wnba/years/{YEAR}_per_game.html`), fetched once and cached. Every club's players and games played match ESPN's, by name, once the Commissioner's Cup final is set aside (2021's final is tagged only as `WNBA Commissioner's Cup` and matched by event id `401353913`). Spelling differences go in `{season}/reference_check.json`.

Rejected: ESPN's season statistics (`statistics/byathlete`), which list only qualifying players under their last club. ESPN's past-season rosters, which come back empty. ESPN's core team-athlete lists, which are empty for recent seasons. And `cdn.wnba.com` schedule paths, which return a placeholder page.

## What a roster means

Each club gets a Roster of kind `season_appearance_union`, `coverage: complete`: every player who got into at least one regular-season or playoff game for the club that season. Traded players are on each club they played for. Players who never got into a game are absent. Each RosterEntry's details keep the ESPN ID, the positions and jersey numbers shown in her box scores, and her regular-season, Commissioner's Cup final and playoff games. Like the NBA and NHL history rosters, these don't establish membership dates or jersey-number periods.

The Commissioner's Cup final is a regular-season game at ESPN but doesn't count in the standings. Entries count it separately. In-season Cup games count normally.

## Teams, arenas and tenancies

Each Team has an active Membership in its conference, with no start date. A club's home arena is the venue of most of its non-neutral regular-season home games **in the latest captured season** (2026). It becomes the Team's and that Campaign's stadium and an open-ended `home` Tenancy that starts at the first such game (the first observation, not a move-in date). Earlier seasons set the Campaign's stadium and city from that season's primary home venue without rewriting Team records.

Dated WNBA names such as San Antonio Stars and Las Vegas Aces come from the Campaigns through `scripts/build_team_namings.rb`, which includes the WNBA alongside the other leagues.

**Relocations and expansions in this range:**

- **San Antonio Stars → Las Vegas Aces (2018).** Same ESPN team id `17` and Team `BKT-WNBA-TEAM-LVA`. 2016–2017 Campaigns use abbreviation `SAS` and display name San Antonio Stars; 2018 on use `LVA` / Las Vegas Aces.
- **Golden State Valkyries (2025).** Expansion Team `BKT-WNBA-TEAM-GSV` (ESPN id `129689`); first Campaign in 2025.
- **Toronto Tempo and Portland Fire (2026).** Expansion Clubs in the pilot; not in 2016–2025.
- **2020 bubble.** Every club's non-neutral home games are at IMG Academy in Bradenton, Florida; Campaign stadiums for 2020 all point there. Team stadiums stay on the 2026 homes.

Review notes, also in `venues.json`:

- ESPN says "Gateway Center"; the WNBA calls it Gateway Center Arena.
- The WNBA's team details still call Washington's arena Entertainment & Sports Arena; ESPN's recent schedules say CareFirst Arena.
- ESPN lists Montreal in province PQ, which is now QC.
- KeyArena maps to Climate Pledge Arena (same site after the rebuild).
- Frost Bank Center is ESPN's current name for the San Antonio Stars' arena (AT&T Center during 2016–2017).

## Identity

Players bind by ESPN athlete ID only, through the `BKT-ESPN-PLAYER_{id}` alias, as in the Ivy League batch. `--bind` writes `{season}/identity_bindings.json` once per season and refuses to overwrite it. A new player whose code is taken gets `_SOURCE_ESPN_{id}`. Bind and build newest first (2025→2016) so aliases carry backward. No `_SOURCE_` namesakes were required in 2016–2025.

Two franchise questions remain recorded in `teams.json` for later batches:

- **Connecticut Sun → Houston.** The WNBA and NBA boards approved the Sun's sale and move to Houston for 2027. The 2026 Team is still the Connecticut Sun.
- **Portland Fire.** The 2026 expansion team carries the WNBA team ID and founding year (2000) of the original Fire (2000–2002).

## Known gaps

- No games, box-score statistics or game venues as records; the capture holds them.
- No champion or playoff series.
- No jersey-number periods or PositionAssignments; numbers and positions are in RosterEntry details only.
- No team colors, logos or uniforms.
- Seasons before 2016.

## Regenerate

From the AthleteAce application root, with a UTF-8 locale:

```sh
mise exec -- ruby db/seeds/athlete_ace_data/scripts/capture_wnba.rb --as-of YYYY-MM-DD --season 2025   # network, cached in sources/.http-cache/wnba
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_wnba.rb --bind --seasons 2025                # new seasons only; review the bindings
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_wnba.rb --seasons 2025
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_wnba.rb --check
.venv/bin/python tools/validate_seeds.py   # from athlete_ace_data
mise exec -- bundle exec rails seeds:validate
mise exec -- bundle exec rails db:seed   # twice: the replay must create 0 records and report 0 conflicts
```

A new season needs its clubs in `teams.json` and any new arena in `venues.json`; the build stops on anything unmapped. Only the latest captured season writes Team stadiums, memberships and tenancies. Earlier seasons add Campaigns (with that season's name, arena and conference) and rosters. Former names need a reviewed per-season entry under `teams.json` `seasons`.
