# NHL web API

Base: `https://api-web.nhle.com/v1`. Season identifiers are the full pair, e.g. `20262027`.

## Endpoints

- Season roster: `/roster/{CLUB}/{YYYYYYYY}`. For the current season, a roster snapshot. For a completed season, every player who appeared for the club in the regular season or playoffs, traded players with each club (checked for 2015–16 against `club-stats`; worked example `sources/nhl_rosters/`).
- Club statistics: `/club-stats/{CLUB}/{YYYYYYYY}/{2|3}`, regular season or playoffs, with games played.
- Club schedule: `/club-schedule-season/{CLUB}/{YYYYYYYY}` — every game for that club.
- Archived gamecenter boxscores supply single-game facts (see `sources/leddy_game_20220322.json` for a reviewed example).

## Schedule capture rules

Fetch all 32 club schedules. Select regular-season game type `2` (exclude preseason and playoffs). Deduplicate by NHL game ID. For 2026/27 require 84 games per club, 1,344 distinct games, and two agreeing copies of each game (home and away club schedules). Do not carry those counts to another season without checking its format.

Scheduled games carry no fabricated scores, lineups, or appearances. Venue names stay in `details`.

## Identity

Official NHL player IDs are the strongest binding. Preserve the two players named Elias Pettersson by their IDs (`…_SOURCE_8480012`, `…_SOURCE_8483678`).

## Rescheduling

After recapturing, regenerating, and reviewing the diff, apply date/venue/time/state changes with `rails seeds:refresh_nhl_schedule`. Ordinary `db:seed` preserves existing values. Game identity stays the provider game ID when a date changes. A rerun on the same capture prints `changed: 0`.

## Older captures

Archived club statistics list every skater and goalie with appearances, including departed players. A completed season's roster equals the union of its regular-season and playoff statistics (a playoff-only call-up is on it), so `scripts/capture_nhl_rosters.rb` seeds it as a `season_appearance_union` Roster. Bind players by NHL ID; most catalog players from before the 2026 coverage carry their ID only in `sources/coverage_2025.json` source keys or `sources/coverage_2026/report.json`, not as an alias.
