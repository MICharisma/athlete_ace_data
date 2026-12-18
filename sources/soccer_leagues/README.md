# Domestic soccer leagues

Completed league seasons from ESPN: the league, its clubs with their league membership and home ground, the grounds they played at, and for each season a Campaign per club with its final table line and each club's appearance roster. A league with playoffs (the NWSL) also gets its playoff dates and champion. One capture and one builder serve every league; each league has its own directory of reviewed files.

| League | Season | Clubs | Matches | Players | Roster entries | New players | Captured |
| --- | --- | --- | --- | --- | --- | --- | --- |
| LaLiga | 2025–26 | 20 | 380 | 600 | 611 | 459 | 2026-12-13 |
| Bundesliga | 2025–26 | 18 | 306 | 499 | 507 | 317 | 2026-12-16 |
| Ligue 1 | 2025–26 | 18 | 306 | 551 | 561 | 375 | 2026-12-17 |
| Serie A | 2025–26 | 20 | 380 | 586 | 609 | 427 | 2026-12-16 |
| Women's Super League | 2025–26 | 12 | 132 | 305 | 314 | 297 | 2026-12-17 |
| NWSL | 2026 | 16 | 240 | 404 | 420 | 404 | 2026-12-14 |

## Layout

```
sources/soccer_leagues/{league}/
  league.json            reviewed League identity (code, name, jurisdiction)
  clubs.json             reviewed clubs: ESPN club ID → name and abbreviation
  venues.json            reviewed grounds by ESPN venue ID, and new states and cities
  {season}/season.json   the capture
  {season}/identity_bindings.json   ESPN athlete ID → player code, written once by --bind
  {season}/totals_exceptions.json   reviewed differences from ESPN's season totals
  {season}/report.json, catalog_codes.json   generated
yaml/soccer_leagues/{league}/{season}.yaml   the batch
yaml/catalog/SOC/{SEGMENT}/                  League, Seasons, Campaigns, new Players
yaml/catalog/SOC/clubs.yml                   clubs, shared with the Champions League batch
```

## Sources

- **Clubs and final table:** ESPN standings, `https://site.api.espn.com/apis/v2/sports/soccer/{espn league}/standings?season={start year}`. The response's season must match; the club count is fixed per league.
- **Matches:** each club's ESPN season schedule, `…/teams/{id}/schedule?season={start year}`. For a domestic league it lists that league's matches only. Every match must appear in both clubs' schedules and agree; the season must have `clubs × (clubs − 1)` matches, all at full time.
- **Appearances:** each match's ESPN summary, `…/summary?event={id}`. Each side's lineup must list eleven starters. A player who started or came on as a substitute appeared; unused substitutes did not.
- **Players:** ESPN's core athlete record, `https://sports.core.api.espn.com/v2/sports/soccer/leagues/{espn league}/athletes/{id}`, for name and birthdate.
- **Membership evidence:** the following season's ESPN standings. A club's membership is active when it is in that table. Where that table doesn't exist yet (the NWSL between seasons), ESPN's current list of the league's clubs, `…/teams`, captured as `current_clubs`.
- **Playoffs and champion** (leagues with `wikipedia_final` in the capture's `LEAGUES`): the clubs' schedules' postseason matches give the playoff dates, and ESPN's final names the champion. Wikipedia's list of finals (MediaWiki API, revision recorded) must name the same club, or the build stops. Playoff matches are not counted in the appearance rosters.
- **Check:** each club's ESPN season roster, `…/teams/{id}/roster?season={start year}`, carries ESPN's season appearance and substitute-appearance totals. For LaLiga these are league-wide, so a player who moved between clubs carries his combined total. The build requires them to equal the lineup counts summed across clubs, apart from reviewed exceptions. This is the same provider's separately aggregated figure, not an independent source. A league whose totals follow other rules records them, with the evidence, in `totals_exceptions.json`: `omit_dates` (matchdays the totals leave out) and `listing_club_only` (totals count only the listing club's matches). The NWSL uses both.

Dates are the league's local calendar days (Europe/Madrid for LaLiga; Europe/Berlin for the Bundesliga; Europe/Paris for Ligue 1; Europe/Rome for Serie A; Europe/London for the Women's Super League; America/Los_Angeles for the NWSL, which gives every US kickoff its local date). The NWSL's seasons are calendar years, labelled `2026`.

### Rejected

- **FBref, worldfootball.net, Transfermarkt:** each answered an automated request with a bot challenge (Cloudflare "Just a moment", or an empty 202). Not used, and not worked around. They would be the independent check on appearances if a sanctioned route appears.
- **laliga.com:** the league's site doesn't serve the season's tables at a stable public URL; its data API needs a subscription key.
- **ESPN's season roster as the roster:** it is a snapshot listing (33 players for Barcelona), not the players who appeared. It is used only for the totals check.
- **ESPN's venue city fields:** wrong for several grounds (Mestalla and Ciutat de València given as Manises, RCDE Stadium as Barcelona, Son Moix as "Palma de Mallorca", Butarque as "Leganés, Madrid"; Signal Iduna Park as Aue, Volksparkstadion and Millerntor as "Hamburg Norderstedt", RheinEnergieStadion as Cologne; Groupama Stadium as Lyon, Decathlon Arena as Lille, Stade Saint-Symphorien as Metz). Cities are reviewed in `venues.json`.

## What a roster means

`season_appearance_union`, coverage complete: every player who started or came on in at least one league match for the club that season. Cup and European matches are not included. A player who moved between league clubs is on each club's roster. Each RosterEntry's details give ESPN's athlete ID, the lineup positions he played (substitutes' "SUB" left out), his shirt numbers, and his appearances and starts for that club.

## Clubs

Clubs are `SOC-CLUB-ESPN_{ESPN club ID}`, shared with the Champions League batch, whose club IDs are the same. A club's `league` is its domestic league where the catalog covers one: `scripts/build_2026.rb` reads every `clubs.json` here, so Barcelona, Real Madrid, Atlético Madrid, Villarreal and Real Betis changed from UEFA Champions League to LaLiga; Bayern Munich, Borussia Dortmund, RB Leipzig and VfB Stuttgart to the Bundesliga; Internazionale, Napoli, AS Roma and Como to Serie A; and Paris Saint-Germain, Lille and Lens to Ligue 1. Their Champions League campaigns are unchanged. A database seeded before this change keeps its existing value and reports a conflict on replay; rebuild instead.

Only the latest captured season writes club-level records: the club's league and ground, its membership, and its home tenancy. Relegated clubs keep their domestic league because the catalog has no second division; their membership is inactive. For LaLiga 2025–26, Mallorca, Girona and Real Oviedo were relegated (ESPN IDs 87, 90 and 99 promoted for 2026–27 aren't seeded). For the Bundesliga 2025–26, VfL Wolfsburg, 1. FC Heidenheim 1846 and St. Pauli were relegated; Schalke 04, SV Elversberg and SC Paderborn 07 (ESPN IDs 133, 10388 and 3307) aren't seeded. For Ligue 1 2025–26, Nantes and Metz were relegated; Le Mans and Troyes (ESPN IDs 2697 and 170) aren't seeded. For Serie A 2025–26, Cremonese, Hellas Verona and Pisa were relegated (ESPN IDs 4007, 4057 and 17530 promoted for 2026–27 aren't seeded). For the Women's Super League 2025–26, Leicester City was relegated as the league expanded to fourteen clubs; Crystal Palace, Birmingham City and Charlton Athletic (ESPN IDs 21037, 19968 and 21035) aren't seeded.

## Grounds and tenancies

Grounds are mapped by ESPN venue ID, since ESPN keeps two IDs for most grounds, sometimes under different names (Anoeta and Reale Arena). A club's ground is the one where it played most league home matches; a tie stops the build. The tenancy starts at the first such match in the capture (`bounds: observed`), not at the date the club moved in.

2025–26 alternates, seeded as stadiums and kept in the capture: Barcelona played two home matches at Estadi Johan Cruyff and three at Estadi Olímpic Lluís Companys before returning to Spotify Camp Nou on 22 November 2025. Rayo Vallecano played one at Leganés's Butarque. Real Betis played the whole season at Estadio de La Cartuja while the Benito Villamarín is rebuilt, so La Cartuja is its recorded ground.

Serie A shared grounds: Internazionale and AC Milan both home at San Siro (one Stadium, two tenancies); AS Roma and Lazio both home at Stadio Olimpico. Sassuolo's Mapei Stadium is in Reggio Emilia. ESPN's 2025–26 Serie A lineups used one venue ID per ground.

## Identity

`--bind` writes `{season}/identity_bindings.json` once. An ESPN athlete ID binds to the catalog player already carrying its `SOC-ESPN-PLAYER_{id}` alias. Otherwise the player is new, coded `SOC-{SEGMENT}-PLAYER-{LAST}_{FIRST}`, with `_SOURCE_ESPN_{id}` when the code is taken. Names are never matched. Binding stops when a new player's name matches a catalog soccer player with no ESPN ID, until a decision with a reason is added to `{league}/identity_overrides.json`. LaLiga 2025–26 bound 141 players by ESPN ID (from the Champions League and Premier League batches) and added 459; one namesake was coded `SOC-LALIGA-PLAYER-LOPEZ_DAVID_SOURCE_ESPN_371688`. Bundesliga 2025–26 bound 182 players by ESPN ID and added 317; no namesake overrides were needed. Ligue 1 2025–26 bound 175 players by ESPN ID (nine of them first defined by the Serie A batch) and added 375; one namesake (Naouirou Ahamada) was bound to the existing Crystal Palace registration `SOC-EPL-PLAYER-AHAMADA_NAOUIROU`. Serie A 2025–26 bound 159 by ESPN ID and added 427, with no namesake overrides; two Serie A players (Albert Grønbaek and Loïs Openda) had first been defined by the Bundesliga batch. Women's Super League 2025–26 bound 8 players by ESPN ID (all first defined by the NWSL batch) and added 297; no namesake overrides were needed.

ESPN gives some players one name, sometimes a two-word name in the first-name field ("Moi Gómez", "Vinícius Júnior"). They are recorded as given, with an empty last name, as in the Champions League batch.

## Known gaps and exceptions

- Four LaLiga players' ESPN season totals are one start higher than its lineups show (Marc Pubill, Pau López, Jon Aramburu, David Carmo). Every lineup of their club's matches was checked and none shows the missing appearance. The lineups are the record; see `laliga/2025_2026/totals_exceptions.json`.
- Two Bundesliga players' ESPN season totals are one start higher than its lineups show (Ezequiel Fernández at Bayer Leverkusen, Tom Krauss at FC Cologne). Every lineup of their club's 34 matches was checked; see `bundesliga/2025_2026/totals_exceptions.json`.
- Ligue 1 2025–26: Toulouse at Nantes on 17 May 2026 (event 746714) was abandoned after crowd trouble and later awarded 0–0 by the LFP. ESPN's site schedules omit it; the capture merges it from ESPN's core events list. Its lineups (eleven starters a side) are in the appearance rosters and in ESPN's season totals. Seven other players' totals still differ from the lineups (six by one appearance; Stephan Zagadou by one appearance and one substitute appearance; Guy Zohouri listed with one appearance but in no lineup). See `ligue_1/2025_2026/totals_exceptions.json`. AS Monaco's ground, Stade Louis II, is recorded in Fontvieille, Monaco (`COUNTRY-MC`). Dual ESPN venue IDs were merged for Lens, Marseille, Toulouse and Nantes.
- Serie A 2025–26: three players' ESPN season totals are one start higher than its lineups show (Mario Hermoso, Charles De Ketelaere, Matteo Bianchetti). Same review as LaLiga; see `serie_a/2025_2026/totals_exceptions.json`.
- NWSL 2026: ESPN's season totals leave out the last regular-season matchday (1 November, eight matches) and count only the listing club's matches. With those two rules, 400 of the 403 listed players match exactly. The three exceptions: Elizabeth Ball has one more start in the totals than in any lineup; Maddie Dimaria is credited with one substitute appearance but appears in no lineup, so she isn't on Angel City's roster; Racheal Kundananji is listed by Chicago with her Bay FC totals and no Chicago appearance. See `nwsl/2026/totals_exceptions.json`.
- NWSL home grounds split in 2026: Boston Legacy FC played eight home matches at Gillette Stadium and seven at Centreville Bank Stadium, so Gillette is its recorded ground. Denver Summit FC played ten at Centennial Stadium, four at Dick's Sporting Goods Park and one at Empower Field. Gotham played single matches at Citi Field and Icahn Stadium, Seattle three at ONE Spokane Stadium, and Angel City one at Dignity Health Sports Park.
- Women's Super League 2025–26: two players' ESPN season totals are one appearance higher than its lineups show (Lucy Bronze at Chelsea, Wassa Sangaré at London City Lionesses). Every lineup of their club's 22 matches was checked; see `wsl/2025_2026/totals_exceptions.json`. Several clubs split home matches between a women's ground and the men's stadium (Chelsea at Kingsmeadow and Stamford Bridge; Manchester City at Joie Stadium and the Etihad; Manchester United at Leigh Sports Village and Old Trafford; Tottenham at Gaughan Group Stadium and Tottenham Hotspur Stadium; Liverpool at St Helens Stadium and Anfield; Brighton at Broadfield Stadium and the American Express Stadium; London City Lionesses at Hayes Lane and The Den; Everton at Goodison Park and Hill Dickinson Stadium). Leigh Sports Village is recorded in Leigh; ESPN gives Manchester.
- Not recorded: matches, scores and venues as Contests; appearances per match; shirt-number periods; club colors and crests; coaches; LaLiga honors (the champion is first in the table but no title is recorded); NWSL playoff results beyond the champion, and the regular-season Shield; earlier seasons; LaLiga's promoted clubs.

## Regenerate

From the app root, with a UTF-8 locale:

```sh
mise exec -- ruby db/seeds/athlete_ace_data/scripts/capture_espn_soccer.rb --league laliga --season 2025 --as-of YYYY-MM-DD
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_espn_soccer.rb --league laliga --bind --seasons 2025_2026   # once; review the bindings
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_espn_soccer.rb --league laliga
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_espn_soccer.rb --league laliga --check
mise exec -- ruby db/seeds/athlete_ace_data/scripts/build_2026.rb --check   # Champions League clubs take their domestic league from clubs.json
mise exec -- bin/rails seeds:validate
mise exec -- bundle exec rspec spec/services/seeds/laliga_spec.rb --tag seed_library
```

For the Bundesliga, use `--league bundesliga --season 2025`, `--seasons 2025_2026` and `spec/services/seeds/bundesliga_spec.rb`. For Ligue 1, use `--league ligue_1 --season 2025`, `--seasons 2025_2026` and `spec/services/seeds/ligue_1_spec.rb`. For Serie A, use `--league serie_a --season 2025`, `--seasons 2025_2026` and `spec/services/seeds/serie_a_spec.rb`. For the Women's Super League, use `--league wsl --season 2025`, `--seasons 2025_2026` and `spec/services/seeds/wsl_spec.rb`. For the NWSL, use `--league nwsl --season 2026`, `--seasons 2026` and `spec/services/seeds/nwsl_spec.rb`.

### Adding a league

Add it to `LEAGUES` in the capture (ESPN slug, club count, time zone), capture, then write `league.json`, `clubs.json` and `venues.json` from the capture before binding. ESPN slugs: `ger.1` (Bundesliga, 18 clubs; already added), `fra.1` (Ligue 1, 18 from 2023–24; already added), `ita.1` (Serie A, 20 clubs; already added), `eng.w.1` (Women's Super League, 12 clubs in 2025–26; already added). Their Champions League clubs move to the new league as LaLiga's, the Bundesliga's, Ligue 1's and Serie A's did; edit those records' `league` in `yaml/catalog/SOC/clubs.yml` once, since the catalog keeps the first value and reports a conflict otherwise. Women's clubs are never merged into men's clubs that share their names.

### Earlier seasons

Capture them with `--season`; bind newest first. Only the latest season writes club-level records. A club under another name in an earlier season stops the build until `clubs.json` gives a reviewed per-season name. A club absent from the latest season (relegated before it) still needs a Team record: extend the builder to write a Team for clubs that only appear in earlier seasons, with no ground, membership or tenancy.
