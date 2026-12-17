---
name: seed-identity
description: Assign and reconcile stable entity codes, aliases, and Figure identities for AthleteAce seeds; bind provider IDs to catalog codes; resolve homonyms, renamed teams, and abbreviation collisions. Use whenever a batch introduces or matches people, teams, venues, or places. Not for manifest syntax (see manifest-authoring).
---

# Seed identity

Identity is the hardest part of curation and the easiest to get silently wrong. A code is issued once and stays bound to the same real-world thing while its display facts change.

## Code conventions

Codes are uppercase, local to the `MIC-ALA` catalog (supplied by the envelope), and use `-` between components and `_` inside a component. Follow the patterns already in `yaml/`:

| Type | Pattern | Example |
| --- | --- | --- |
| Sport / League | `SPORT-{SPT}`, `{SPT}-LEAGUE-{LG}` | `SPORT-BKT`, `BKT-LEAGUE-NBA` |
| Team | `{SPT}-{LG}-TEAM-{ABBR}` | `BKT-NBA-TEAM-NYK` |
| Player | `{SPT}-{LG}-PLAYER-{LAST}_{FIRST}` | `BKT-NBA-PLAYER-ACUFF_JR_DARIUS` |
| Figure | `FIGURE-{LAST}_{FIRST}` (provisional) | `FIGURE-KERR_STEVE` |
| Year / Season | `YEAR-{YYYY}`, `{SPT}-{LG}-SEASON_{LABEL}` | `BKT-NBA-SEASON_2022_2023` |
| Campaign | `{SEASON}-TEAM-{ABBR}` | `BKT-NBA-SEASON_2022_2023-TEAM-NYK` |
| Country / State / City | ISO-based | `COUNTRY-US`, `STATE-CA-AB`, `CITY-CA-AB-CALGARY` |
| Stadium | `STADIUM-{CC}-{ST}-{CITY}-{NAME}` | `STADIUM-CA-AB-EDMONTON-ROGERS_PLACE` |

A team code's league component is catalog qualification only. Fulham's `SOC-EPL-TEAM-FUL` stays one club when its Campaign is in the Championship. Never create a second Team because a club changed league or city.

Never put database IDs in codes or references. File and directory names never determine identity.

## Aliases

When an entity gains another valid spelling or a canonical code is adopted, keep the old code as an alias rather than re-issuing. The Raiders are `FTB-NFL-TEAM-RAIDERS` with `FTB-NFL-TEAM-OAK` and `FTB-NFL-TEAM-LV` aliases; annual display names live on Campaigns. Conflicting aliases abort the import, which is the desired failure.

## Figures and players

- A `Figure` is one human across athletic profiles and staff roles; every Player belongs to exactly one Figure. Deion Sanders has several Players, one Figure.
- Names live on the Figure by purpose: `name`, `short_name`, `sort_name`, `name_segments`, `alternate_names` (other scripts, legal names), `nicknames`. Don't force single-name or non-Western names into first + last; set the purpose fields explicitly.
- Use `FIGURE-` for provisional codes. Rizz assigns canonical `MIC-RZZ-…` codes later through `rizz:sync_figures`; the provisional code stays as an alias. Seeding never calls Rizz.
- Reference the Figure from the Player (`references.figure` or `scope.figure`). Never write `Person` records or reverse `Figure → Player` links.
- A player's debut-team code (e.g. `BKT-NBA-LAL-2017-HART_JOSH`) is an identity anchor, not a current-team claim.

Places adopt Rizz codes the same way via `rizz:sync_places` (ISO 3166-1 / 3166-2 matching). Keep using `COUNTRY-`/`STATE-`/`CITY-` codes in manifests; they stay bound as aliases.

## Binding provider IDs

Generators keep a bindings record mapping `(provider, source_id) → code` with a reconciliation basis. The 2026 capture uses three bases, recorded in `sources/coverage_2026/report.json`:

- `existing_official_provider_id` — the provider ID already bound in the catalog (strongest).
- `existing_unambiguous_catalog_name` — exactly one existing catalog record has this name in this sport.
- `new_provider_identity` — no existing record; issue a new code.

Name matching happens only in generators, and only when unambiguous. The database importer never matches by name or abbreviation. Ambiguous matches fail generation and need a human decision recorded in the registry.

### Reused provider team IDs

When a provider reuses a team ID across separate Teams in different eras, resolve `(provider, league, source_id, season)` before emitting records through the shared `TeamIdentity::Resolver` (`scripts/lib/team_identity.rb`, backed by `sources/team_identity_overrides.json` or a league's reviewed era map such as `sources/wnba/teams.json` or `sources/f1/constructor_teams.json`). Never emit a bounded or reused provider ID as a global `Team` alias, since `EntityCode` maps each alias to a single record without date bounds.

### Past-season roster batches

When a generator binds and builds several completed seasons (e.g. NHL appearance rosters), do one season at a time in chronological order. Build writes each season's new players into the catalog with their provider-ID alias; the next season then binds those players by ID instead of creating them again. `--bind` refuses to overwrite a reviewed bindings file — delete it only to rebind on purpose. New NHL players land in `yaml/catalog/HCK/NHL/players/{letter}.yml` (the letter of the last name token).

## Levels and genders

- Men's and women's competitions are separate Leagues with separate Teams (NBA/WNBA; `BKT-LEAGUE-NCAA_D1_MEN`/`_WOMEN`). One school's two programs are two Teams.
- Don't match college players to professional players by name. Link them only through a shared provider ID. ESPN athlete IDs carry over to the pros, so `BKT-ESPN-PLAYER_{id}` aliases make that link.
- In a league with conferences but no divisions (most of NCAA), the Membership references `league` and `conference` only.
- National teams are Teams in a League of FIFA's member sides (`SOC-LEAGUE-FIFA_MEN`, teams `SOC-FIFA_MEN-TEAM-{FIFA code}`), with the confederation as the Membership's Conference and the country in `represented_country` (England and Scotland represent `COUNTRY-GB`). Tournaments are their own Leagues (`SOC-LEAGUE-WORLD_CUP`). A called-up player stays one Player with an Activation for the national team; ESPN athlete IDs are shared between club and national data. An association that changed name keeps one Team: West Germany (ESPN `6655`) is Germany (`481`), as FIFA counts it.
- Motorsport is one Sport (`SPORT-MOT`) with each series as a League (`MOT-LEAGUE-F1`). A driver who moves series stays one Player. Constructors are Teams, and a rename (Sauber to Audi, AlphaTauri to Racing Bulls) is a new Campaign display name on the same Team, reviewed in `sources/f1/constructor_teams.json`. Jolpica reuses some constructor IDs for different teams in different eras (`alfa`), so a rename mapping can be limited to seasons. Motorcycle racing should be its own sport when it arrives.

## Homonyms and collisions

- Two different people with one name keep distinct codes, disambiguated by provider ID: `HCK-NHL-PLAYER-PETTERSSON_ELIAS_SOURCE_8480012` and `…_SOURCE_8483678`.
- Abbreviations are not global: Bayern Munich and Manchester United can both be `MUN`. Identify clubs by provider club ID (ESPN club IDs are shared across EPL and Champions League).
- The same club in several competitions is one Team with several Campaigns, not several Teams.
- Distinct places with one name stay distinct by parent: Kansas City, Kansas vs Kansas City, Missouri.
- A new building with an old name gets a new code (Buffalo's `…HIGHMARK_STADIUM_2026`).

## When unsure

Surface it rather than settle it: list the candidates, their evidence, and the proposed binding in the batch README or report, and leave generation failing until reviewed. Don't merge two people because they share a name, and don't split one person because sources spell them differently — record the spellings as aliases or alternate names.

## Mistakes we've made

- Soccer club abbreviation collisions (`MUN`) nearly merged two clubs.
- Index shorthand ("OKC Thunder", "Philadelphia Sixers", "Portland Trailblazers") had to be normalized to established team names before matching.

## References

The application's `docs/yaml-seed-library.md` (Figures and names, Optional lookup sequences) and `docs/entity-code-decisions.md`. Examples: `yaml/figures/steve_kerr.yaml` (its Figure and Player are in `yaml/catalog/figures/K.yml` and `yaml/catalog/players/K.yml`) and the Raiders' aliases in `yaml/catalog/FTB/NFL/teams.yml`.
