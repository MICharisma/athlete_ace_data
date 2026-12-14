# Jolpica-F1

Jolpica-F1 (`https://api.jolpi.ca/ergast/f1/`) is the Ergast-compatible successor to the Ergast API, which shut down. Worked example: `sources/f1/`, captured by `scripts/capture_f1.rb` and built by `scripts/build_f1.rb`.

## Endpoints

All take `.json` and `?limit=100&offset=N`. 100 is the maximum page size. Check each response's `total`, and that `season` echoes the requested year.

| Path | Gives |
| --- | --- |
| `{year}` | Calendar: round, race name, date and time, circuit, and a `Sprint` block on sprint weekends |
| `{year}/circuits` | Circuit name, locality, country and coordinates |
| `{year}/constructors`, `{year}/drivers` | Season tables |
| `{year}/results`, `{year}/sprint` | One row per classified entrant per session, with car number, position, `positionText`, grid, laps, points and status |
| `{year}/driverstandings`, `{year}/constructorstandings` | Latest standings. `total` counts standing rows, not lists; page by row |
| `drivers`, `constructors`, `constructors/{id}/seasons` | All-time tables, and the seasons an ID was used |

## What the lists mean

- **The season driver table includes practice and reserve drivers.** 2026 lists 36 drivers, but only 25 have race or sprint results. Treat only drivers with results as race entrants.
- **The circuit table can keep a circuit whose race was dropped.** 2026 still listed Jeddah. Seed circuits from the calendar, and record the leftovers.
- **Results tables page by result row, not by race.** A page of 100 ends partway through a race. Count rows against `total`, and expect 22 rows per session on a 22-car grid.
- **`position` is always a number. `positionText` says R (retired), D (disqualified), W (withdrawn) or N (not classified).** Keep both.
- **Points can be fractional** (half points), so store them as numbers.
- **Event names don't imply the venue.** Round 16 of 2026 is the "Bahrain Grand Prix in Malaysia", held at Sepang. The venue comes from the circuit.
- **Constructor IDs are reused across eras.** `alfa` is the Alfa Romeo works team (1950–51, 1979–85) and Sauber's entry (2019–23); `mercedes`, `renault` and `aston_martin` are reused the same way. Check `constructors/{id}/seasons` before treating an ID as one team.
- **Early seasons have shared drives and second cars.** Two drivers sharing a car are both listed with its result; one driver can have results in two cars in one race. Only one driver in one car twice is an error.
- **Standings apply dropped scores.** Before 1991 only a driver's best results counted, so points summed from results can exceed the standings (Hawthorn 1958: 49 scored, 42 counted).
- **Localities are approximate** (Barcelona for Montmeló, Kuala Lumpur for Sepang, Budapest for Mogyoród, Spa for Stavelot, Miami for Miami Gardens). Keep the provider locality, as the geography policy says, and list the gaps for a sourced correction.

## Checks

- **Before capturing:** rounds run 1..N, and every calendar circuit is in the circuit table.
- **While capturing:** every result's driver and constructor is in the season tables, and every sprint result belongs to a round with a `Sprint` block.
- **After building:** each driver's points summed from results match `driverstandings` from 1991 on; earlier differences are reported.
- **Respect the rate limit:** four requests a second and 500 an hour. The capture waits half a second between uncached requests and waits out a 429, honoring `Retry-After`. A whole era takes hours; the cache makes reruns free.
