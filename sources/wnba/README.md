# WNBA

The WNBA is its own League, `BKT-LEAGUE-WNBA`, separate from the NBA, with Eastern and Western conferences. This batch gives it its Teams, their arenas and home tenancies, and complete seasons: a Season, a Campaign per club, and each club's appearance roster. The pilot is the 2026 season, captured on 2026-12-13.

| Season | Clubs | Regular-season games | Playoff games | Roster entries | Players |
| --- | --- | --- | --- | --- | --- |
| 2026 | 15 | 331 (330 plus the Commissioner's Cup final) | 23 | 260 | 238 |

## Layout

- `teams.json` (reviewed): ESPN team ID → WNBA team code, territory and mascot, with the club's Basketball Reference abbreviation for the appearance check.
- `venues.json` (reviewed): ESPN schedule venue names → Stadium codes, with the places and stadiums new to the catalog.
- `{season}/season.json`: the capture. `{season}/identity_bindings.json` (reviewed), `{season}/reference_check.json` (reviewed), `{season}/report.json` and `{season}/catalog_codes.json`.
- Output: `yaml/wnba/{season}/season.yaml` (memberships, tenancies, rosters, entries, activations) and `yaml/catalog/BKT/WNBA/` (league, conferences, season, teams, campaigns, players), plus new places and arenas in `yaml/catalog/places/` and `yaml/catalog/venues/`.

## Sources

- **Clubs and conferences:** ESPN standings, `https://site.api.espn.com/apis/v2/sports/basketball/wnba/standings?season=2026`. The `teams` endpoint ignores its `season` parameter and lists current teams, so the 2026 clubs come from the standings, which must report the requested season.
- **Team codes and names:** the WNBA's own team details on `https://www.wnba.com/teams` (each team's `ABBREVIATION`, `CITY` and `NICKNAME`), so codes follow the league (GSV, LVA, LAS, NYL, WAS), as NBA codes do.
- **Games:** every club's ESPN schedule for the regular season (`seasontype=2`) and playoffs (`seasontype=3`). Copies of a game in two clubs' schedules must agree. Dates are US Eastern days.
- **Appearances:** each completed game's ESPN box score (`summary?event={id}`). A player with minutes in a box score appeared for the club. ESPN marks some inactive players as having played with `--` for minutes (31 lines in 2026); those are not appearances.
- **Players:** ESPN's core athlete records give first and last name, birthdate and headshot.
- **Check:** Basketball Reference's regular-season per-game table (`/wnba/years/2026_per_game.html`), fetched once and cached. Every club's players and games played match ESPN's, by name, once the Commissioner's Cup final is set aside. Four players are spelled differently, reviewed in `2026/reference_check.json` (Alex/Ally Wilson, Michelle/Ugonne Onyiah, Quionche/Sha Carter, Anastasiia Olairi Kosu/Anastasiia Kosu). The check has to pass for the build to run.

Rejected: ESPN's season statistics (`statistics/byathlete`), which list only 125 qualifying players under their last club. ESPN's past-season rosters, which come back empty. ESPN's core team-athlete lists, which are empty for 2026. And `cdn.wnba.com` schedule paths, which return a placeholder page.

## What a roster means

Each club gets a Roster of kind `season_appearance_union`, `coverage: complete`: every player who got into at least one 2026 regular-season or playoff game for the club. Traded players are on each club they played for (Lexi Held: Toronto, then Phoenix). Players who never got into a game are absent. Each RosterEntry's details keep the ESPN ID, the positions and jersey numbers shown in her box scores, and her regular-season, Commissioner's Cup final and playoff games. Like the NBA and NHL history rosters, these don't establish membership dates or jersey-number periods.

The Commissioner's Cup final (New York at Las Vegas, 30 June 2026, ESPN event 401857321) is a regular-season game at ESPN but doesn't count in the standings, so New York and Las Vegas show 45 regular-season games. Entries count it separately. The in-season Cup games themselves count normally.

## Teams, arenas and tenancies

Each Team has an active Membership in its conference, with no start date. A club's home arena is the venue of most of its non-neutral 2026 regular-season home games. It becomes the Team's and the Campaign's stadium and an open-ended `home` Tenancy that starts at the first such game (the first observation, not a move-in date). Alternate arenas are seeded as stadiums. These include State Farm Arena for Atlanta, United Center for Chicago, PeoplesBank Arena and TD Garden for Connecticut, T-Mobile Arena for Las Vegas, Capital One Arena for Washington, and Scotiabank Arena, Bell Centre and Rogers Arena for Toronto. They aren't tenancies. The Los Angeles–Phoenix game at the Galen Center was neutral and is left out.

Review notes, also in `venues.json`:
- ESPN says "Gateway Center"; the WNBA calls it Gateway Center Arena.
- The WNBA's team details still call Washington's arena Entertainment & Sports Arena; ESPN's 2026 schedule says CareFirst Arena.
- ESPN lists Montreal in province PQ, which is now QC.

New to the catalog: Connecticut (state), Uncasville, Hartford, College Park (Georgia), and the Gateway Center, Wintrust, Mohegan Sun, PeoplesBank, College Park Center, Michelob Ultra, Coca-Cola Coliseum and CareFirst arenas.

## Identity

Players bind by ESPN athlete ID only, through the `BKT-ESPN-PLAYER_{id}` alias, as in the Ivy League batch. ESPN keeps a player's ID from college, so former Ivy players would bind; none played in 2026. `--bind` writes `{season}/identity_bindings.json` once per season and refuses to overwrite it. A new player whose code is taken gets `_SOURCE_ESPN_{id}`. All 238 players in 2026 are new, with no collisions.

Two franchise questions are recorded in `teams.json` for the history batches, not decided here:

- **Connecticut Sun → Houston.** The [WNBA and NBA boards approved the Sun's sale and move to Houston for 2027](https://www.wnba.com/news/wnba-nba-approve-connecticut-sun-sale). ESPN now marks the Sun inactive. wnba.com lists the Houston Comets with team ID 1611661316, not a continuation of the Sun. The 2026 Team is the Connecticut Sun, with its current membership and tenancy.
- **Portland Fire.** The 2026 expansion team carries the WNBA team ID and founding year (2000) of the original Fire (2000–2002).

The WNBA's founding years also show relocations to settle when history arrives. Las Vegas (1997) were the Utah Starzz and San Antonio Silver Stars, and Dallas (1998) were the Detroit Shock and Tulsa Shock.

## Known gaps

- No games, box-score statistics or game venues as records; the capture holds them.
- No champion or playoff series.
- No jersey-number periods or PositionAssignments; numbers and positions are in RosterEntry details only.
- No team colors, logos or uniforms.
- Seasons before 2026.

## Regenerate

From the AthleteAce application root, with a UTF-8 locale:

```sh
mise exec -- ruby db/seeds/athlete_ace_data/scripts/capture_wnba.rb --as-of YYYY-MM-DD --season 2026   # network, cached in sources/.http-cache/wnba
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_wnba.rb --bind --seasons 2026                # new seasons only; review the bindings
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_wnba.rb
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_wnba.rb --check
mise exec -- bundle exec rails seeds:validate
mise exec -- bundle exec rails db:seed   # twice: the replay must create 0 records and report 0 conflicts
```

The capture makes about 650 requests to ESPN and one to Basketball Reference. A new season needs its clubs in `teams.json` and any new arena in `venues.json`; the build stops on anything unmapped. Only the latest captured season writes Team stadiums, memberships and tenancies, which describe the present; earlier seasons add Campaigns (with that season's arena and conference) and rosters. The build also stops when a club's name in that season's standings differs from its name in `teams.json` (San Antonio for Las Vegas, for instance), so earlier names and codes get a reviewed per-season entry.
