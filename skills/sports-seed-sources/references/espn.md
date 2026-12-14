# ESPN site API

Base: `https://site.api.espn.com/apis/site/v2/sports/{SPORT}/{LEAGUE}`.

## Endpoints

- Teams: `/teams?limit=100&season={YEAR}`
- Roster: `/teams/{ID}/roster?season={YEAR}`
- Schedule: `/teams/{ID}/schedule?season={YEAR}&seasontype=2` — season-specific home venues.
- Team feeds expose logo URLs.

## Season labels

NBA and NHL use the **ending** year (2026/27 → `2027`). NFL uses the calendar year. Current soccer competitions use the **starting** year. Confirm the season in every response.

## Shape quirks

- NFL athletes are grouped by position under `items`.
- Soccer players can have a single name. Keep it; don't fabricate a surname.
- ESPN soccer club and player IDs are shared across competitions. Reuse EPL and Champions League clubs by ESPN club ID, not abbreviation.

## Meaning

- NBA, MLS: complete source-listed season roster snapshot.
- NFL: complete listing including reserve categories where supplied.
- EPL: club roster snapshot, not a certified senior/U21 registration list.
- Champions League: listed league-phase clubs and rosters, not UEFA List A/B certification.

## Rejected endpoints

- The site roster endpoint requested with an old season returned an empty list.
- The old-season core team-athlete collection returned **current** athletes.
- `team.franchise.venue` is stale (Warriors → Oracle Arena, Clippers → Crypto.com Arena, Nets → Newark, Winnipeg → Atlanta). Use season schedules for venues; never fall back to the franchise field.

For historical NBA participation use Basketball Reference instead.

## WNBA

- Sports path `basketball/wnba`; seasons are calendar years. The `teams` endpoint ignores `season` and lists current teams; take a season's clubs from `/apis/v2/sports/basketball/wnba/standings?season={YEAR}`.
- A completed season's appearance union comes from box scores: `/summary?event={id}` for every game in the clubs' schedules (`seasontype=2` and `3`). Count a line only if it has minutes: ESPN marks some inactive players `didNotPlay: false` with `--` for minutes.
- The Commissioner's Cup final is a season-type-2 game (`gameNote` "WNBA Commissioner's Cup Championship") that doesn't count in the standings.
- Names and birthdates: the core athlete record (`sports.core.api.espn.com/v2/sports/basketball/leagues/wnba/athletes/{id}`); the common v3 athlete record has no ISO birthdate.
- Worked example: `sources/wnba/README.md`.

## Domestic soccer leagues

- Sports paths `soccer/esp.1`, `ger.1`, `ita.1`, `fra.1`, `usa.nwsl`; `season` is the starting year (the calendar year for the NWSL). Standings for a season give its clubs and final table.
- A club's `/teams/{id}/schedule?season={YEAR}` lists only that league's matches. A completed season's appearance union comes from `/summary?event={id}`: each side's `rosters[].roster` marks `starter` and `subbedIn`; unused substitutes have neither.
- `/teams/{id}/roster?season={YEAR}` is a snapshot listing, not the players who appeared, but its `general` statistics carry league-wide season `appearances` and `subIns` (a player who moved between clubs carries his combined total). Use them as a check, not a source.
- NWSL: a team schedule mixes regular-season and playoff events; each event's `seasonType.id` is `1` for the regular season (`2` quarterfinals, `3` semifinals; the final's `season.slug` is `playoffs---championship`). Its roster `general` totals differ from LaLiga's: they leave out the last regular-season matchday and count only the listing club's matches. Between seasons, `/standings?season={next}` has no table; `/teams` lists the current clubs.
- ESPN keeps two venue IDs for most grounds, sometimes under old and new names, and its venue city is often wrong (Mestalla in "Manises"). Map grounds by venue ID and review localities.
- Worked example: `sources/soccer_leagues/README.md`.

## FIFA World Cup

- `soccer/fifa.world`. Scoreboard date ranges return 400; use a single day (`dates=20260611`) or a whole year (`dates=1954`, capped at 100 events). The year form reaches back to 1930, and the event whose `season.slug` is `final` is the final (1950 has none: its last stage is `final-stage`).
- A World Cup match summary's `rosters` list the whole registered squad for each side (26 in 2026), so their union is the tournament squad. The team roster listing (`/teams/{id}/roster?season=2026`) can name a player replaced before the first match instead; trust the match sheets.
- The roster listing carries names and birthdates. The core athlete endpoint takes seconds a request, so use it only for players no listing has.
- ESPN keeps West Germany (`Germany FR`, team 6655) apart from Germany (481), and abbreviates it `GFR` where FIFA writes `FRG`.
- Confederation membership: the team lists of `fifa.worldq.{uefa,conmebol,concacaf,caf,afc,ofc}`. Hosts that skipped qualifying appear in `concacaf.nations.league` and similar confederation competitions.
- Team and athlete IDs are shared with club data, so a club player's `SOC-ESPN-PLAYER` alias binds their national-team appearances.

## College basketball

- Sports paths are `basketball/mens-college-basketball` and `basketball/womens-college-basketball`. Team IDs are shared across the two (Harvard is `108` in both).
- Seasons use the **ending** year (2026-27 → `2027`).
- Select a conference with `/groups`: find `NCAA Division I`, then the conference child, and read its `teams`. The Ivy League's group ID is `12`.
- **The `teams?groups=…` filter is ignored**: it returned 100 unrelated teams, and Brown and Penn were missing. Never build a conference list from that endpoint.
- `shortDisplayName` gives the name schools use ("Penn"); `location` can give the formal name ("Pennsylvania").
- Check each roster against the school's official page. See `club-pages.md` and the worked example in `sources/ncaa_ivy_2026/README.md`.
