# Championship history and annual alignments

This batch records the NBA, NFL and NHL championships awarded in 2001–2025 and the MLB championships awarded in 2000–2025, with one annual team Campaign per team for each of those seasons: 100 champions, 100 runners-up and 3,056 Campaigns in all. NBA and NHL seasons are labeled 2000_2001 through 2024_2025; there is no NHL 2004_2005, because that season was cancelled and no Stanley Cup was awarded in 2005. NFL seasons are 2000 through 2024 because the Super Bowl follows the regular season. MLB seasons are 2000 through 2025.

Each championship is a Contest with two placed Contestants and a TitleAward. The entries enumerate the finalists, not the whole playoff field. No individual Games, scores, appearances, player rosters, or exact affiliation dates are generated. Only NFL awards have exact dates in this capture. Other awards retain their championship year and season without an invented day. TitleAward is the award record; this batch does not populate the older Season.champion field.

## Sources and capture meaning

Championship winners and runners-up were transcribed from these primary records on November 13, 2026. The NBA titles of 2001–2015 were added from the same NBA page on November 22, 2026, and the NFL, NHL and MLB titles before 2016 from the same pages on December 11, 2026; those rows carry their own `captured_on`:

- [NBA champions](https://www.nba.com/news/history-nba-champions), with original split-year season labels.
- [NHL 2026 Stanley Cup Final media guide](https://media.nhl.com/site/asset/public/ext/2025-26/2026StanleyCupFinal.pdf#page=43), page 43, “Stanley Cup Champions and Runners-Up.”
- [Pro Football Hall of Fame Super Bowl history](https://www.profootballhof.com/football-history/hall-of-famers-in-the-super-bowl), including the game dates.
- [MLB World Series history](https://www.mlb.com/postseason/history/world-series).

`championships.json` preserves the selected facts, source URLs, capture date, championship year, and separate season starting year. It includes one award per year in each league's window: 2001–2025 for the NBA, NFL and NHL (no 2005 for the NHL) and 2000–2025 for MLB (`WINDOWS` in both scripts). A later or earlier award on a source page does not extend the selected window. The NBA page also lists the 2025–26 title; it is outside this batch's window and not yet in the catalog.

The four `*_alignments.json` captures enumerate every team in each selected season and its recorded conference and division. NBA, NFL, and ordinary NHL seasons use ESPN's season-specific standings hierarchy. Returned season years and distinct team counts are checked. Historical NFL names, Vegas and Seattle expansion, and the separate Arizona and Utah teams provide checks against accidentally receiving current standings.

The NHL's own dated standings supply the temporary 2020–21 divisions, observed May 20, 2021. That listing has no conferences. The NHL endpoint returned empty listings for the attempted 2015–16 off-season and in-season dates, so it was not used for the other historical seasons. ESPN's 2020–21 response did not expose the division hierarchy, so it was not used for that exception. MLB's season-specific team API supplies its annual classifications and names. Provider IDs or official NHL abbreviations are retained in the captures and reviewed bindings.

These are complete team classification lists for the selected seasons, not full player rosters or evidence of a classification's exact effective day. The records do not turn today's alignment into an unsupported claim about an earlier season.

### NBA seasons 2000–01 through 2014–15

These fifteen alignment listings come from the same ESPN endpoint, observed November 22, 2026, and carry a per-season `as_of`. The container that built the batch could not reach ESPN, so the listings were fetched in a browser and written in the capture's format; a SHA-256 over the canonical team lines matched the live responses for every season. `capture_championship_alignments.rb` now covers the same window and reproduces them.

- The 2001 and 2002 responses omit `season.year`. The Vancouver Grizzlies (2000–01) and the Memphis Grizzlies with the Charlotte Hornets (2001–02) confirm they are historical listings; the capture script checks those markers (`SEASON_MARKERS`) instead of the echoed year. The other thirteen echo the requested year.
- The 2003–04 response includes an empty Southeast group before the 2004 realignment; every team is under the old divisions. Seasons through 2003–04 have 29 teams, and Charlotte's 2004 expansion makes 30.
- The Midwest Division, used through 2003–04, is a new retired Division identity under the Western Conference. The Atlantic, Central, and Pacific divisions keep their existing codes across the 2004 realignment; only their member lists change.
- New Jersey becomes Brooklyn (2012–13), Seattle becomes Oklahoma City (2008–09), and Vancouver becomes Memphis (2001–02) on continuing team identities with the annual name on each Campaign.
- **Charlotte, 2000–01 and 2001–02.** ESPN's team 3 runs from those Charlotte Hornets to today's Pelicans. The NBA's record, which [Basketball Reference](https://www.basketball-reference.com/teams/CHA/) follows, places the 1988–2002 Hornets with today's Charlotte franchise and starts New Orleans in 2002–03. The project owner chose the NBA's record on November 22, 2026. `identity_overrides.json` binds team 3 to `BKT-NBA-TEAM-CHA` for those two seasons, and the Campaigns cite the override.
- Abbreviation and name corrections from Basketball Reference's franchise pages, in `display_name_corrections.json`: CHH for the 2000–02 Hornets (ESPN reuses CHA), NOH for New Orleans (2002–05, 2007–13), NOK and the full name New Orleans/Oklahoma City Hornets for 2005–07 (ESPN shortens it, with a stray line break in 2005–06), and NJN for New Jersey (ESPN gives NJ).
- ESPN calls the Clippers "Los Angeles Clippers" in 2000–01 and "LA Clippers" afterwards; both are kept as listed.

Known gaps: no Finals MVPs or other person-level honors, no playoff brackets or Finals games, and no home venues or colors on the new Campaigns.

### NFL, NHL and MLB seasons before 2015

The alignments for NFL 2000–2014, NHL 2000–01 to 2014–15 (without 2004–05) and MLB 2000–2015 were captured on December 11, 2026 with the same endpoints, and each season carries its own `as_of`. The capture now keeps a season captured earlier when the source returns the same listing, and stops if a listing changed.

- **Season checks.** Where ESPN's listing echoes no season year, every team's name, conference and division is compared with ESPN's season-specific team record (`sports.core.api.espn.com/.../seasons/{year}/teams/{id}`), and the capture stops on any difference. NFL seasons before 2002 have 31 teams (Houston joined in 2002); NHL seasons before 2017–18 have 30 (Vegas joined), 31 until Seattle joined.
- **Older NHL listings** stop at the conferences. Each team's division then comes from ESPN's season-specific team record, which must name a division under the same conference.
- **Retired divisions.** The AFC Central and NFC Central (used in 2000 and 2001) and the NHL's Northeast, Southeast and Northwest divisions (2000–01 to 2012–13) are new retired Division identities under their conferences, like the NBA's Midwest Division.
- **Atlanta Thrashers, 2000–01 to 2010–11.** ESPN keeps team 28 from the Thrashers through today's Jets, and the NHL's 2026 Stanley Cup Final media guide ([page 197](https://media.nhl.com/site/asset/public/ext/2025-26/2026StanleyCupFinal.pdf#page=197)) lists the Thrashers under the Winnipeg Jets franchise record. `identity_overrides.json` binds them to `HCK-NHL-TEAM-WPG`.
- **Phoenix Coyotes, 2000–01 to 2013–14.** The same guide's abbreviations ([page 372](https://media.nhl.com/site/asset/public/ext/2025-26/2026StanleyCupFinal.pdf#page=372)) list PHX as the Phoenix Coyotes (1996–2014) and ARI as the Arizona Coyotes (2014–24), and ESPN keeps one team through both names. They are reviewed as one franchise renamed for 2014–15 and bound to `HCK-NHL-TEAM-ARI`; the guide has no franchise page for the Coyotes. Utah's team stays a separate identity.
- **Mighty Ducks of Anaheim, 2000–01 to 2005–06.** ESPN calls them the Anaheim Mighty Ducks; the media guide ([page 123](https://media.nhl.com/site/asset/public/ext/2025-26/2026StanleyCupFinal.pdf#page=123)) gives the franchise's name as Mighty Ducks of Anaheim, which `display_name_corrections.json` records.
- MLB names each club as its season-specific team record does, including the Montreal Expos (to 2004), the Tampa Bay Devil Rays (to 2007), the Florida Marlins (to 2011), the Anaheim Angels (to 2004) and the Los Angeles Angels from 2005, the name MLB's record gives for those seasons. The NFL's Rams, Chargers and Raiders keep their continuing identities with the city on each Campaign.

## Inclusive year ranges

`alignment_ranges.yml` compresses the captures into 218 reviewed ranges. `from` and `through` are inclusive season starting years. For example, the Knicks' twenty-five annual classifications use one entry:

```yaml
league: NBA
team: BKT-NBA-TEAM-NYK
from: 2000
through: 2024
conference: BKT-NBA-CONFERENCE-EASTERN_CONFERENCE
division: BKT-NBA-DIVISION-ATLANTIC_DIVISION
display_name: New York Knicks
abbreviation: NYK
```

The builder expands that entry into twenty-five ordinary Campaign definitions. The range file is generator input outside `yaml/`, not a new manifest-envelope syntax. No shared reader or schema extension is required.

Ranges split when a conference, division, annual name, or abbreviation changes. NHL expansion and the temporary 2020–21 divisions remain explicit. Four season-specific, conference-free Division records represent that temporary alignment. Normal divisions resume in 2021–22. Arizona's Coyotes and Utah's team have distinct identities. NFL relocations and renames retain their continuing team identities, with names recorded on annual Campaigns. Cleveland's historical Indians name and the Athletics' annual name are preserved.

The builder rejects reversed ranges, overlapping team/season assignments, missing or substituted teams, and classifications that disagree with the captured season. It reuses existing catalog codes and existing declared Campaign attributes. Existing roster coverage and historical display facts are retained when another manifest already defines that Campaign. Source URLs on generated records identify the corresponding annual listing.

`display_name_corrections.json` retains reviewed exceptions to provider display names. ESPN returns Washington Commanders for 2019 through 2021. The club's [July 2020 announcement](https://www.commanders.com/news/redskins-announce-franchise-will-be-called-washington-football-team-pending-adop) and [February 2022 announcement](https://www.commanders.com/news/the-washington-football-team-is-now-the-washington-commanders) establish Redskins through 2019, Washington Football Team in 2020 and 2021, and Commanders from 2022. The raw listing is retained. Generated Campaign source metadata links the correction evidence, and range validation checks the reviewed name.

## Regenerate and validate

Run these commands from AthleteAce with its pinned Ruby:

```sh
mise exec -- ruby db/seeds/athlete_ace_data/scripts/capture_championship_alignments.rb --as-of YYYY-MM-DD
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_championship_history.rb --prepare-ranges
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_championship_history.rb
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_championship_history.rb --check
mise exec -- bundle exec rails seeds:validate
mise exec -- bundle exec rspec spec/services/seeds/championship_history_spec.rb
```

Use the actual capture date for `--as-of`. Capture makes network requests. Range preparation and generation are offline. `--prepare-ranges` replaces the reviewed ranges, so review its identity bindings and boundaries before generating manifests. To refresh only one provider, pass `--leagues NBA`, `NFL`, `NHL`, or `MLB`. Source or year-window changes require reviewing the capture script first.

`--check` exits nonzero when generated output is missing or differs. `seeds:validate` must report positive file and record counts. The focused spec must report a positive example count and zero failures. Run the structural validator documented in [CONTRIBUTING.md](../../CONTRIBUTING.md) against `yaml/championship_history` too.

## Import into an existing catalog

```sh
mise exec -- bundle exec rails seeds:championship_history
mise exec -- bundle exec rails seeds:championship_history
```

The task requires the core catalog's team, league, conference, and division identities. A fresh database first uses the ordinary `db:seed` import. The generated files are included in that import.

For an existing catalog, the dedicated task imports the batch anchors, fills missing Campaign conference/division fields, then imports the annual Campaigns and championships. It leaves current Team memberships alone. Recorded nonblank assignments are preserved; a disagreement raises and rolls back the task. This explicit fill step is separate from the ordinary importer's preserve-and-report behavior.

The first run reports created records and filled alignments. The same-capture replay must report `created: 0`, `alignments_filled: 0`, and `conflicts: 0`. A nonzero exit or nonzero replay count requires investigation.
