# Team namings

`scripts/build_team_namings.rb` derives each NBA, NFL, NHL, MLB, MLS, Premier League and WNBA team's dated `TeamNaming` records, and the shared `Nickname` records they use, from the per-season display names and abbreviations that Campaigns already record. It writes `yaml/team_namings/team_namings.yml`. Run it with `--check` to verify the committed file.

A run of consecutive seasons under one display name and abbreviation becomes one naming. It starts on the run's first season start date and ends the day before the next naming starts; the latest naming stays open. These bounds are season-level, not announcement or approval dates, and each naming records its first and last season in `details`.

The generator refuses to run while any of those seasons lacks a start date, or while a Campaign's display name is just its abbreviation. Unknown dates are never filled in.

A display name splits into territory and nickname when it ends in a current team mascot or a former nickname listed in `nicknames.yml`. Other names stay whole as the naming's `display_name`, with no nickname.

`spelling_variants.yml` lists display names that Campaigns spell differently for the same name, such as "Los Angeles Clippers" and "LA Clippers". Variants share one naming under the preferred spelling, and `details.campaign_spellings` lists every spelling its Campaigns used.

Season start dates come from `sources/season_dates/`. On 22 November 2026 the generator produced 141 namings for 125 teams and 123 nicknames. Athletics (2025), Utah Hockey Club and Washington Football Team stay whole.

On 11 December 2026 the MLS and Premier League were added, and the generator produced 194 namings for 178 teams and the same 123 nicknames; the 141 earlier namings came back unchanged. Soccer clubs are named as a whole ("Arsenal", "Atlanta United FC"), so their names end in no nickname and every one of the 53 soccer namings keeps its name whole with no territory. Their Campaigns cover MLS 2026 and Premier League 2025-26 and 2026-27, plus Fulham's promoted 2022-23 season, so a soccer naming starts with the first of those seasons, not with the club's first use of the name.

Two soccer spellings were reviewed in `spelling_variants.yml`. Fulham's 2022-23 Campaign spells it Fulham FC and the later ones Fulham, so the club has one naming from 2022-23. ESPN's 2026 roster names LAFC by its abbreviation, which the generator would refuse; MLS's club list names it Los Angeles Football Club, and the abbreviation check now applies to the name a naming would record after a reviewed variant.

Later on 11 December 2026 the NFL, NHL and MLB seasons before 2015 (2015-16 for the NHL) were added, and the generator produced 202 namings and 126 nicknames. Three former nicknames were added to `nicknames.yml`: Devil Rays, Expos and Thrashers. Without "Devil Rays" the name Tampa Bay Devil Rays would split into a territory "Tampa Bay Devil" and the nickname Rays. The Mighty Ducks of Anaheim name stays whole as a `display_name`, as Utah Hockey Club does.

Adding earlier seasons moves the start of 92 existing namings to an earlier season, and a naming's code names its first season, so those codes change (for example `BSB-MLB-TEAM-ATH-NAMING-2016` becomes `BSB-MLB-TEAM-ATH-NAMING-2000`). `earlier_codes.yml` lists each new code with the code it replaces, and the generator writes the old code as an alias, so an existing database matches the same row. The pairs were checked to have the same team, territory, abbreviation, display name, nickname and end date. The generator stops if the file names a naming that no longer exists.

On a database that already holds the earlier namings, the import matches each moved naming by its old code and reports its new start date as a conflict rather than changing it; those conflicts need review there before the earlier start dates are applied. A fresh database imports them with no conflicts.

On 14 December main started 91 of these namings one season earlier (NFL 2014, NHL 2014-15, MLB 2015) under codes such as `BSB-MLB-TEAM-ATH-NAMING-2015`, with the same names and end dates. `earlier_codes.yml` lists those codes as well, so a database seeded from that version also finds the same rows. In the AthleteAce app, `bin/rails seeds:apply_earlier_naming_starts` moves the start dates of such existing namings back once, after the import.

On 15 December the WNBA was added with its 2016–2026 Campaigns, including San Antonio Stars (2016–2017) becoming Las Vegas Aces (2018 on); the generator produced 218 namings for 193 teams and 141 nicknames.
