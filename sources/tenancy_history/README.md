# Home venue moves since 2015, captured 11 December 2026

`home_games.json` records every NBA, NFL, NHL and MLB team's completed regular-season home games from 2015 (2015-16) through 2025 (2025-26), grouped by venue. `venues.json` is the reviewed registry. `scripts/build_tenancy_history.rb` turns them into dated `Tenancy` records in `yaml/tenancies/history_2015_2025.yml`, plus the former and interim venues in `yaml/catalog/places/` and `yaml/catalog/venues/`.

## Sources and meaning

- ESPN team schedules (`/apis/site/v2/sports/{sport}/{league}/teams/{id}/schedule?season={year}&seasontype=2`) for the NBA, NFL and NHL, and MLB's season schedule (`statsapi.mlb.com/api/v1/schedule?sportId=1&season={year}&gameType=R&hydrate=venue(location)`) for MLB. `scripts/capture_tenancy_history.rb` keeps only completed games where the team is the home side and leaves out neutral-site games (it counts them). NBA, NFL and NHL dates are US Eastern dates of ESPN's start times; MLB dates are MLB's official game dates. Venue names stay as each season's source published them.
- The team list for each season comes from the championship alignment capture, so a relocated franchise keeps one team code (the Raiders, Chargers, Rams, Athletics, Coyotes).
- Team and league announcements corroborate every move and interim stint. They are listed under `corroborations` in `venues.json`, with the date each one confirms, and copied into each tenancy's `source.corroboration`.
- ESPN's `team.franchise.venue` is not used, for the reason given in `sources/geography_2026/README.md`.

A season's primary venue is the one with the most home games, leaving out the reviewed interim and shared venues, and it must hold at least half of that season's home games. Consecutive seasons at one primary venue make one `home` tenancy. It starts on the first observed home game there and ends the day before the team's next home tenancy starts. The last one ends the day before the team's current tenancy in `yaml/tenancies/current_2026.yml`, so the two never overlap. A team with no current tenancy (the Arizona Coyotes) ends on its last observed home game. Only teams whose primary venue changed, or differs from their 2026 one, get home records; a team that stayed put keeps only its current tenancy.

The first tenancy of each team starts on its first observed game in the 2015 window, not on the day it moved in. Every later start is an observed game that an announcement confirms. No date is filled in.

Other venues in a season are left out: the 2020 bubbles, one-off and outdoor games, and the odd single listing (ESPN puts one 2020-21 Raptors game at Scotiabank Arena and some 2015-16 NHL games at the wrong rink).

## Result

44 tenancies for 21 teams: 38 home, 5 temporary and 1 shared. It adds 13 former venues and 7 interim or renamed-building venues as stadiums, in 18 cities (5 of them new: Oakland, Auburn Hills, Dunedin, Tempe and Uniondale).

| League | Team | Moves |
| --- | --- | --- |
| NBA | Pistons | The Palace of Auburn Hills, then Little Caesars Arena from 18 Oct 2017 |
| NBA | Warriors | Oracle Arena, then Chase Center from 24 Oct 2019 |
| NBA | Clippers | Crypto.com Arena, then Intuit Dome from 23 Oct 2024 |
| NBA | Bucks | BMO Harris Bradley Center, then Fiserv Forum from 19 Oct 2018 |
| NBA | Kings | Sleep Train Arena, then Golden 1 Center from 27 Oct 2016 |
| MLB | Athletics | Oakland Coliseum, then Sutter Health Park from 31 Mar 2025 |
| MLB | Braves | Turner Field, then Truist Park (SunTrust Park) from 14 Apr 2017 |
| MLB | Rangers | Globe Life Park in Arlington, then Globe Life Field from 24 Jul 2020 |
| NFL | Falcons | Georgia Dome, then Mercedes-Benz Stadium from 17 Sep 2017 |
| NFL | Bills | Highmark Stadium (the old building) until the day before the 2026 home opener at the new one |
| NFL | Chargers | SDCCU Stadium, Dignity Health Sports Park (StubHub Center) from 17 Sep 2017, SoFi Stadium from 20 Sep 2020 |
| NFL | Rams | The Dome at America's Center, Los Angeles Memorial Coliseum from 18 Sep 2016, SoFi Stadium from 13 Sep 2020 |
| NFL | Vikings | Huntington Bank Stadium, then U.S. Bank Stadium from 18 Sep 2016 |
| NFL | Raiders | Oakland Coliseum, then Allegiant Stadium from 21 Sep 2020 |
| NHL | Red Wings | Joe Louis Arena, then Little Caesars Arena from 5 Oct 2017 |
| NHL | Oilers | Rexall Place, then Rogers Place from 12 Oct 2016 |
| NHL | Coyotes | Desert Diamond Arena, then Mullett Arena from 28 Oct 2022, through 17 Apr 2024 |
| NHL | Islanders | Barclays Center, Nassau Coliseum from 1 Dec 2018, UBS Arena from 20 Nov 2021 |

Interim stints (`temporary`): the Raptors at Benchmark International Arena in Tampa (2020-21), the Blue Jays at Sahlen Field in Buffalo (2020, and June to July 2021) and TD Ballpark in Dunedin (April to May 2021), and the Rays at George M. Steinbrenner Field (2025). The Islanders' Barclays Center games after their return to Nassau are one `shared` tenancy, 4 Dec 2018 to 3 Mar 2020.

## Reviewed cases

- **Renamed buildings.** MLB names a park as it was called that season. Earlier names map to the park's existing code when MLB's venue ID matches (U.S. Cellular Field, Minute Maid Park, Marlins Park, Miller Park, Safeco Field, AT&T Park, SunTrust Park, Angel Stadium of Anaheim, Dodger Stadium). Globe Life Park in Arlington and Globe Life Field have different venue IDs and are different buildings.
- **One building, two teams.** The Athletics and Raiders share one Oakland Coliseum stadium.
- **Bills.** ESPN calls the pre-2026 building "Highmark Stadium (Old)". It gets its own code, `STADIUM-US-NY-ORCHARD_PARK-HIGHMARK_STADIUM`, distinct from the 2026 building.
- **Islanders 2020-21.** ESPN's schedule and game summaries put the 2020-21 home games at Barclays Center. The Islanders' own account ([28 June 2021](https://www.nhl.com/islanders/news/islanders-close-coliseum-with-crescendo-325495662)) calls 2020-21 their second final season at the Coliseum, so that season is corrected to Nassau Coliseum. The same article dates their return to the Coliseum to 1 December 2018, the first observed Nassau game. Their first Barclays game after that, 4 December 2018, comes from the same ESPN schedule and is recorded in the registry with its event ID.
- **Rams at the Coliseum and Chargers at StubHub Center** are recorded as `home`, not `temporary`: each was the team's only home for several seasons while SoFi Stadium was built.

## Regeneration

```sh
ruby scripts/capture_tenancy_history.rb --as-of YYYY-MM-DD [--refresh]
ruby scripts/build_tenancy_history.rb
ruby scripts/build_tenancy_history.rb --check
```

The capture makes network requests; the build is offline. The build refuses an unreviewed primary venue, a tie, a season with no majority venue that has no interim venue, an MLB rename whose venue ID differs, a move without a matching announcement, a reviewed entry that matches nothing, and any overlap between home tenancies or with the current ones.
