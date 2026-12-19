# Men's FIFA World Cup

| Tournaments | Champions | Squads |
| --- | --- | --- |
| 1930–2026 (23) | All 23 | 2026 (48 teams) |

## Model

- **FIFA** is a Federation (`FEDERATION-FIFA`).
- **National teams** are Teams in the League `SOC-LEAGUE-FIFA_MEN` ("FIFA men's national teams"), one per member association's men's side, coded `SOC-FIFA_MEN-TEAM-{FIFA code}`. That League exists so each national team has a home league; the six confederations are its Conferences, and each team's Membership names its confederation.
- **Each team represents a Country** through the Team's `represented_country`. England and Scotland represent the United Kingdom, where the catalog records them as regions. The app leaves national-team squads out when it assigns players' current teams, so a called-up player keeps their club.
- **The World Cup** is its own League (`SOC-LEAGUE-WORLD_CUP`) with a Season per tournament (`SOC-WORLD_CUP-SEASON_{year}`), as the Champions League is for clubs. A team's tournament is a Campaign in that Season.
- Women's national teams and the Women's World Cup are separate Leagues with separate Teams; see `sources/world_cup_women/`.

## Files

- `fifa.json`: reviewed identities for FIFA, the member-teams League, the confederations and the World Cup.
- `teams.json`: reviewed national teams by ESPN team ID, with the Country each represents, ESPN team IDs that are the same team, and Wikipedia codes that differ from ESPN's.
- `countries.json`: countries the teams needed that the catalog lacked (ISO 3166-1).
- `champions.json`: capture of every tournament's final from ESPN, with Wikipedia's list of finals.
- `{year}/tournament.json`: capture of a tournament's matches and match sheets, ESPN's roster listing for each team, the confederation evidence and the players.
- `{year}/identity_bindings.json`: reviewed player bindings.
- `{year}/listing_differences.json`: reviewed differences between match-sheet squads and ESPN's roster listings.
- `identity_overrides.json`: reviewed bindings of catalog players who had no ESPN ID (Altay Bayındır and Simon Adingra, from Premier League registrations), with the ESPN club evidence. The catalog records gain the ESPN ID as an alias.
- `report.json` and `catalog_codes.json`: build outputs.

The build writes `yaml/world_cup.yaml` and identity records in `yaml/catalog/`.

## Sources

- **ESPN** (`site.api.espn.com/.../soccer/fifa.world`): teams, every match summary, team roster listings, season scoreboards back to 1930, and athlete details from the core API. ESPN's World Cup data needs no key.
- **Wikipedia**, [List of FIFA World Cup finals](https://en.wikipedia.org/wiki/List_of_FIFA_World_Cup_finals), through the MediaWiki API (the revision is recorded): the tournament years and winners, as a second source for champions.
- Confederations: ESPN's team lists for the six confederations' 2026 World Cup qualifying competitions. The hosts (Canada, Mexico and the United States) qualified automatically, so their CONCACAF membership comes from ESPN's CONCACAF Nations League list.

FIFA's own site (fifa.com) wasn't tried; ESPN and Wikipedia covered everything this batch needed.

## What the records mean

- **Champion**: the winner of ESPN's final, which must match Wikipedia's winner. Penalty shoot-outs count, as FIFA counts them. In 1950 there was no final; Uruguay won the final round, and the champion comes from Wikipedia with ESPN's final-round listing as the source URL.
- **Squad roster** (`tournament_squad`, complete): every player on the team's match sheets. A World Cup match sheet lists the whole registered squad, so their union is the squad. Every 2026 team's sheets name exactly 26 players, FIFA's squad size. The build compares them with ESPN's roster listing for each team: six teams differ by one or two players (`2026/listing_differences.json`), each listing-only player being on no match sheet, which fits a change before the first match. The match sheets win, and any new difference stops the build. Roster entries carry the squad number, the positions played, appearances (started or came on) and starts.
- **Campaign details**: matches played, wins, draws, losses and goals from ESPN's match summaries, with the last stage reached. A match settled on penalties counts as a draw, with the shoot-out recorded separately.
- **Season dates** are given for captured tournaments only: the first and last kickoff dates.

## Identity

- **West Germany**: ESPN keeps West Germany ("Germany FR", ESPN team 6655) apart from Germany (481). FIFA counts West Germany's record, including the 1954, 1974 and 1990 titles, as Germany's, since the DFB is the same association before and after reunification. They are one Team here, with both ESPN IDs as aliases, and the three seasons note that the title was won as West Germany.
- **Players** are bound by ESPN athlete ID, which ESPN shares between club and national-team data. A player already in the catalog from a club batch is the same Player, with a new Activation for their national team. In 2026, 451 of the 1,248 squad players were already in the catalog by ESPN ID and 2 by reviewed override; 795 are new. A new player whose name part matches any catalog soccer player's code, under any league prefix, is coded with `_SOURCE_ESPN_{id}` (Brazil's second Ederson, Uruguay's Emiliano Martínez).

## Known gaps

- Squads before 2026, and results and match records for any tournament.
- Photos for new players: ESPN's roster listings carry none.
- West Germany's name for 1954–1990 is in Season comments, not a TeamNaming.
- Group letters are not recorded on 2026 Campaigns.
- Teams that never reached a World Cup final or the 2026 tournament are absent, as are their memberships.

## Regenerate

```bash
ruby scripts/capture_world_cup.rb [--league fifa.world] --champions --as-of YYYY-MM-DD
ruby scripts/capture_world_cup.rb [--league fifa.world] --season 2026 --as-of YYYY-MM-DD
ruby scripts/build_world_cup.rb [--league fifa.world] --bind --season 2026   # once, then review the bindings
ruby scripts/build_world_cup.rb [--league fifa.world] [--check]
```

`--league` defaults to `fifa.world` (men). Use `fifa.wwc` for the women's batch (`sources/world_cup_women/`). The scripts share one implementation parameterized by ESPN league slug and tournament size.

Run Ruby through `mise exec --` from the application checkout. Then validate with `.venv/bin/python tools/validate_seeds.py` and the app's `rails seeds:validate`.

## Adding a tournament

Capture it with `--season {year}`. Any team the capture lists that is not in `teams.json` stops the build until it is added with its represented Country, and a missing Country goes in `countries.json`. Before 2026 a squad had 22 or 23 players and some tournaments had no match sheets with full benches, so check what ESPN's sheets list before relying on them as squads.
