# Women's FIFA World Cup

| Tournaments | Champions | Squads |
| --- | --- | --- |
| 1991–2023 (9) | All 9 | 2023 (32 teams) |

## Model

- **FIFA** is a Federation (`FEDERATION-FIFA`), shared with the men's batch.
- **Women's national teams** are separate Teams in the League `SOC-LEAGUE-FIFA_WOMEN` ("FIFA women's national teams"), one per member association's women's side, coded `SOC-FIFA_WOMEN-TEAM-{FIFA code}`. That League exists so each national team has a home league; the six confederations are its Conferences, and each team's Membership names its confederation. Men's and women's sides are separate Teams under the identity skill's levels-and-genders rule.
- **Each team represents a Country** through the Team's `represented_country`. England represents the United Kingdom; the Republic of Ireland represents Ireland.
- **The Women's World Cup** is its own League (`SOC-LEAGUE-WORLD_CUP_WOMEN`) under `FEDERATION-FIFA`, with a Season per tournament (`SOC-WORLD_CUP_WOMEN-SEASON_{year}`). A team's tournament is a Campaign in that Season.

## Files

- `fifa.json`: reviewed identities for the women's member-teams League, the confederations and the Women's World Cup.
- `teams.json`: reviewed national teams by ESPN team ID, with the Country each represents and its confederation (ESPN publishes women's World Cup qualifying team lists only for UEFA).
- `countries.json`: countries the teams needed that the catalog lacked (ISO 3166-1).
- `champions.json`: capture of every tournament's final from ESPN where available, with Wikipedia's list of Women's World Cup finals.
- `{year}/tournament.json`: capture of a tournament's matches and match sheets, ESPN's roster listing for each team, and the players.
- `{year}/identity_bindings.json`: reviewed player bindings.
- `{year}/listing_differences.json`: reviewed differences between match-sheet squads and ESPN's roster listings.
- `identity_overrides.json`: reviewed bindings of catalog players who had no ESPN ID (none for 2023).
- `report.json` and `catalog_codes.json`: build outputs.

The build writes `yaml/world_cup_women.yaml` and identity records in `yaml/catalog/`.

## Sources

- **ESPN** (`site.api.espn.com/.../soccer/fifa.wwc`): confirmed slug for the Women's World Cup. Teams for a past tournament come from match competitors (the live `/teams` list is incomplete), every match summary, team roster listings, season scoreboards from 2003, and athlete details from the core API. ESPN's Women's World Cup data needs no key.
- **Wikipedia**, [List of FIFA Women's World Cup finals](https://en.wikipedia.org/wiki/List_of_FIFA_Women%27s_World_Cup_finals), through the MediaWiki API (the revision is recorded): the tournament years and winners, as a second source for champions.
- Confederations: reviewed on each team in `teams.json`. ESPN's `fifa.wworldq.uefa` list covers UEFA only.

## What the records mean

- **Champion**: the winner of ESPN's final where ESPN has one (2003–2023), which must match Wikipedia's winner. For 1991, 1995 and 1999 ESPN has no final; the champion comes from Wikipedia alone, as for the men's 1950 tournament.
- **Squad roster** (`tournament_squad`, complete): every player on the team's match sheets. Every 2023 team's sheets name exactly 23 players, FIFA's squad size, and equal ESPN's roster listing (`2023/listing_differences.json` is empty). Roster entries carry the squad number, the positions played, appearances (started or came on) and starts.
- **Campaign details**: matches played, wins, draws, losses and goals from ESPN's match summaries, with the last stage reached. A match settled on penalties counts as a draw, with the shoot-out recorded separately.
- **Season dates** are given for captured tournaments only: the first and last kickoff dates.

## Identity

- **Players** are bound by ESPN athlete ID only. A player already in the catalog from NWSL or WSL is the same Player, with a new Activation for their national team. In 2023, 174 of the 736 squad players were already in the catalog by ESPN ID (103 WSL, 71 NWSL) and 562 are new. Names are never matched, and no binding pointed at a men's player.

## Known gaps

- Squads before 2023, and results and match records for any tournament other than 2023.
- Photos for new players: ESPN's roster listings carry none.
- Group letters are not recorded on 2023 Campaigns.
- Teams that never reached a Women's World Cup final or the 2023 tournament are absent, as are their memberships.
- Confederation membership is reviewed rather than taken from ESPN qualifying lists outside UEFA.

## Regenerate

```bash
ruby scripts/capture_world_cup.rb --league fifa.wwc --champions --as-of YYYY-MM-DD
ruby scripts/capture_world_cup.rb --league fifa.wwc --season 2023 --as-of YYYY-MM-DD
ruby scripts/build_world_cup.rb --league fifa.wwc --bind --season 2023   # once, then review the bindings
ruby scripts/build_world_cup.rb --league fifa.wwc [--check]
```

The capture and build scripts are shared with the men's batch and parameterized by `--league` (ESPN slug) and tournament size. Run Ruby through `mise exec --` from the application checkout. Then validate with `.venv/bin/python tools/validate_seeds.py` and the app's `rails seeds:validate`.
