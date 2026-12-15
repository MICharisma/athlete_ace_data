# Season dates, captured 22 November and 11 December 2026

`season_dates.json` records the first and last regular-season game dates for the 119 NBA, NFL, NHL, MLB, MLS and Premier League seasons in the library: NBA 2000-01 to 2026-27, NFL 2000 to 2026, NHL 2000-01 to 2026-27 (there was no 2004-05 season), MLB 2000 to 2026, MLS 2026 and Premier League 2016-17 to 2026-27. The first 11 December recapture added the soccer seasons; a second one the same day added the 45 earlier NFL, NHL and MLB seasons. Every earlier entry came back unchanged both times. `scripts/build_season_dates.rb` adds them to the Season definitions in `yaml/catalog/` as `start_date` and `end_date`. The team namings generator (`scripts/build_team_namings.rb`) dates each naming from these start dates.

## Source and meaning

- A date is a US Eastern scoreboard day, as ESPN's `scoreboard?dates=YYYYMMDD` parameter reads it, on which at least one **completed** regular-season game (season type 2) is listed. The capture keeps each first and last day's URL and game IDs.
- ESPN's core API season-type window (`/seasons/{year}/types/2`) only starts the search. Its start is usually the day before the first game, so the window itself is not recorded as a season date. The search continues past the window while completed regular-season games appear within 21 days.
- Seasons in progress on the capture date (NBA 2026-27, NHL 2026-27, NFL 2026 and Premier League 2026-27) have no end date.
- NBA and NHL seasons are requested by ending year, NFL and MLB by calendar year. Every response's season year is checked.

## MLS and the Premier League

- ESPN files a soccer season under its starting year (`/seasons/2016` is the 2016-17 Premier League). The Premier League has one season type covering the whole league season (`types/1`, named for example "2016/2017 English Premier League"); MLS has a "Regular Season" type (`types/1`) separate from its All-Star game and playoff rounds. These windows carry no `year`, so the capture checks the window's name and then keeps only events whose `season.year` is the requested year and whose `season.type` is the window's own type id (recorded as `window.type`).
- As for the other leagues, a day counts only when a completed league match is listed on it. Every recorded last day lists a full round: ten Premier League matches, and fifteen MLS matches on 7 November 2026.
- The 2019-20 Premier League's ESPN window runs to 1 August 2020, so the season's resumed end on 26 July 2020 is found without extension.
- Official league sources: the Premier League's site renders its fixture lists in the browser from a data service on another host, so ESPN is the capture source for both leagues, and each league's own announcements are the spot checks. Spot check: the Premier League's 6 July 2016 article "Champions Leicester to kick off new season" (https://www.premierleague.com/en/news/63617) lists Hull City v Leicester City at 12.30pm on Saturday 13 August 2016 as the season's first match, and its report (https://www.premierleague.com/en/news/69629) confirms it was played; the capture's 2016-17 start is 13 August 2016 with that match. MLS spot check: the league's 20 November 2025 schedule announcement (https://www.mlssoccer.com/news/mls-announces-2026-regular-season-schedule) says the regular season kicks off on Saturday 21 February with 15 matches (St. Louis CITY SC hosting Charlotte FC) and ends with Decision Day on Saturday 7 November; the capture's MLS 2026 dates are 21 February to 7 November 2026, with 15 matches on the last day.

## Reviewed cases

- ESPN keeps postponed and cancelled games in the season, so only completed games count. Without that rule the NHL 2019-20 season appeared to end on 4 April 2020; play stopped on 11 March.
- MLB's 2025 Tokyo Series (18 and 19 March) falls before ESPN's season window, which starts on 27 March. The look-back finds it.
- In the earlier seasons the look-back also finds MLB's openers abroad (Tokyo on 29 March 2000 and 25 March 2008, Sydney on 22 March 2014), and the NFL's 2001 season ends on 7 January 2002, after the week postponed in September 2001 was played at the end.
- The capture matches the 2011-12 NBA lockout opener (25 December 2011), the 2012-13 NHL lockout opener (19 January 2013), the 2020-21 NBA and NHL starts (22 December 2020 and 13 January 2021) and the 14 August 2020 end of the NBA's bubble regular season.

## Regeneration

```sh
ruby scripts/capture_season_dates.rb --as-of YYYY-MM-DD [--refresh]
ruby scripts/build_season_dates.rb
ruby scripts/build_season_dates.rb --check
```

The application fills missing dates on existing seasons before the library import compares values, and reports any recorded date that differs.
