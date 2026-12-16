require "forwardable"
require "json"
require_relative "../../../../lib/micharisma_seeders/lib/micharisma_seeders"
require_relative "lib/seed_catalog"
require_relative "lib/team_identity"

# Builds Formula One manifests offline from sources/f1, one batch per captured season:
#   registry.json           Jolpica-F1 all-time drivers and constructors (codes, name collisions)
#   circuits.json           reviewed circuit countries, ISO 3166-2 subdivisions, city bindings and sourced city corrections
#   constructor_teams.json  reviewed constructor renames that continue one Team
#   {season}/season.json    Jolpica-F1 season capture
# Motorsport is one sport with each series as a League; F1 is the first. Every
# Grand Prix and sprint is a Game at its circuit inside the season's
# championship. A complete season adds the Drivers' and Constructors' titles.
#
#   ruby scripts/build_f1.rb [--seasons 2026,1950-1959] [--check]
class F1Builder
  ROOT = File.expand_path("..", __dir__)
  SOURCES = File.join(ROOT, "sources/f1")
  OUTPUT = File.join(ROOT, "yaml/f1")
  SPORT = "SPORT-MOT".freeze
  LEAGUE = "MOT-LEAGUE-F1".freeze
  FEDERATION = "FEDERATION-FIA".freeze
  PERSONAL_NUMBERS = 2014 # Drivers have carried their own numbers since 2014; earlier numbers belonged to the car or the entry.
  FULL_POINTS = 1991 # Every result has counted toward the championship since 1991.
  CONSTRUCTORS_TITLE = 1958

  def initialize(seasons: nil, check: false)
    @check = check
    @registry = read("registry.json")
    @circuits = read("circuits.json")
    @constructor_teams = read("constructor_teams.json")
    @team_identity = TeamIdentity::Resolver.from_constructor_teams(@constructor_teams, league: LEAGUE, provider: "jolpica")
      .merge(TeamIdentity::Resolver.load_overrides)
    captured = Dir.glob(File.join(SOURCES, "*/season.json")).map { File.basename(File.dirname(it)) }.sort
    @seasons = seasons || captured
    missing = @seasons - captured
    raise "Seasons not captured: #{missing.join(', ')}" if missing.any?
    registry = MICharismaSeeders::SequenceRegistry.read(File.join(ROOT, "yaml/entity_sequences.yaml"))
    reader = MICharismaSeeders::Reader.new(registry: registry)
    @known = {}
    Dir.glob(File.join(ROOT, "yaml/**/*.{yaml,yml,json}")).reject { it.include?("/yaml/f1/") || it.end_with?("entity_sequences.yaml") }
      .flat_map { reader.read(it) }.each { |row| ([ row.code ] + row.aliases).each { |code| @known[code] = row.type } }
    @players = player_codes
  end

  def read(name)
    JSON.parse(File.read(File.join(SOURCES, name), encoding: "UTF-8"))
  end

  def token(value)
    value.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").upcase.gsub(/[^A-Z0-9]+/, "_").gsub(/\A_|_\z/, "")
  end

  def record(type, code, attributes = {}, references = {}, source: nil, aliases: nil)
    row = { "type" => type, "code" => code, "attributes" => attributes, "references" => references }
    row["aliases"] = aliases if aliases
    row["source"] = source if source
    row
  end

  # Family and given name, decided against every driver in the registry, so a
  # season's codes don't depend on which other seasons are captured. Namesakes
  # are told apart by Jolpica driver ID.
  def player_codes
    names = @registry.fetch("drivers").to_h { |driver| [ driver.fetch("driver_id"), "#{token(driver.fetch('family_name'))}_#{token(driver.fetch('given_name'))}" ] }
    namesakes = names.values.tally.select { |_, count| count > 1 }.keys
    names.to_h do |driver_id, name|
      [ driver_id, "MOT-F1-PLAYER-#{name}#{"_SOURCE_#{token(driver_id)}" if namesakes.include?(name)}" ]
    end
  end

  def player(driver_id) = @players.fetch(driver_id) { raise "Driver #{driver_id} is not in the registry; recapture it with --registry" }
  def player_suffix(driver_id) = player(driver_id).delete_prefix("MOT-F1-PLAYER-")

  # The Team a constructor ID belongs to in a season: its own, unless a
  # reviewed rename continues an earlier or later Team.
  def team_code(constructor_id, season)
    @team_identity.team_code(constructor_id, season: season, provider: "jolpica", league: LEAGUE) || "MOT-F1-TEAM-#{token(constructor_id)}"
  end

  def team_record(code)
    reviewed = @constructor_teams.fetch("teams")[code]
    if reviewed
      # Only constructor IDs that never meant another team become aliases.
      aliases = @team_identity.permanent_source_ids_for(code, provider: "jolpica", league: LEAGUE).map { "MOT-JOLPICA-CONSTRUCTOR_#{token(it)}" }
      return record("Team", code, { "mascot" => reviewed.fetch("name") }, { "league" => LEAGUE }, source: { "url" => reviewed.fetch("source") }, aliases: aliases)
    end
    id = code.delete_prefix("MOT-F1-TEAM-")
    constructor = @registry.fetch("constructors").find { token(it.fetch("constructor_id")) == id } or raise "#{code} has no registry constructor"
    aliases = @team_identity.reused_source_id?(constructor.fetch("constructor_id"), provider: "jolpica", league: LEAGUE) ? nil : [ "MOT-JOLPICA-CONSTRUCTOR_#{id}" ]
    record("Team", code, { "mascot" => constructor.fetch("name") }, { "league" => LEAGUE },
      source: { "url" => constructor.fetch("url", @registry.fetch("source_urls").last), "captured_on" => @registry.fetch("as_of") },
      aliases: aliases)
  end

  def run
    @seasons.each { SeasonBuild.new(self, it).run }
  end

  def check? = @check
  attr_reader :circuits, :known, :registry, :constructor_teams

  # One season's batch: yaml/f1/{season}/ and sources/f1/{season}/.
  class SeasonBuild
    def initialize(builder, season)
      @builder, @year = builder, season
      @capture = builder.read("#{season}/season.json")
      raise "#{season}/season.json is season #{@capture.fetch('season')}" unless @capture.fetch("season") == season
      @writer = SeedCatalog::Writer.new(check: builder.check?)
      @season = "MOT-F1-SEASON_#{season}"
      @championship = "#{@season}-CHAMPIONSHIP"
      @source = { "url" => @capture.fetch("source_url"), "captured_on" => @capture.fetch("as_of"), "note" => @capture.fetch("meaning") }
      @report = { "as_of" => @capture.fetch("as_of"), "complete" => @capture.fetch("complete") }
      @results = @capture.fetch("results")
      @races = @capture.fetch("races").to_h { [ it.fetch("round"), it ] }
    end

    extend Forwardable
    def_delegators :@builder, :record, :token, :player, :player_suffix, :team_code, :team_record, :circuits, :known

    def team(constructor_id) = team_code(constructor_id, @year)
    def split_entries = @builder.constructor_teams.fetch("split_seasons", {})
    def campaign(constructor_id) = "#{@season}-TEAM-#{team(constructor_id).delete_prefix('MOT-F1-TEAM-')}"
    def game_code(round, session) = "#{@season}-ROUND_#{format('%02d', round)}-#{session.upcase}"
    def session_date(race, session) = session == "sprint" ? race.fetch("sprint").fetch("date") : race.fetch("date")
    def number(value) = value.include?(".") ? value.to_f : value.to_i

    def write(name, records)
      document = { "format" => "micharisma-seeds/v1", "namespace" => "MIC", "catalog" => "ALA", "source" => @source, "records" => records }
      @writer.write_batch(File.join(OUTPUT, @year, name), document) # Identities go to the catalog.
    end

    # Every record this batch owns, whether or not the catalog already has it:
    # the catalog writer merges equal definitions, so output never depends on
    # catalog state. Places owned elsewhere (Canada, Texas, Austin) are only referenced.
    def add_new(records, row)
      prior = records.find { it.fetch("code") == row.fetch("code") }
      return if prior == row # A second circuit in the same country or subdivision.
      raise "#{row.fetch('code')} is defined twice with different values" if prior
      records << row
    end

    def foundation
      records = []
      calendar = @capture.fetch("races")
      add_new(records, record("Sport", SPORT, { "name" => "Motorsport" }))
      add_new(records, record("Federation", FEDERATION, { "name" => "Fédération Internationale de l'Automobile", "abbreviation" => "FIA", "url" => "https://www.fia.com/" }))
      add_new(records, record("League", LEAGUE, { "name" => "Formula One World Championship", "abbreviation" => "F1", "url" => "https://www.formula1.com/" },
        { "sport" => SPORT, "jurisdiction" => FEDERATION }))
      add_new(records, record("Year", "YEAR-#{@year}", { "number" => @year.to_i }))
      dates = { "start_date" => calendar.first.fetch("date") }
      dates["end_date"] = calendar.last.fetch("date") if @capture.fetch("complete")
      add_new(records, record("Season", @season, { "label" => @year }.merge(dates), { "league" => LEAGUE, "year" => "YEAR-#{@year}" }, source: @source))

      @stadiums = {}
      iso = circuits.fetch("iso_source")
      @capture.fetch("circuits").each do |circuit|
        id = circuit.fetch("circuit_id")
        review = circuits.fetch("circuits").fetch(id) { raise "Circuit #{id} has no review in circuits.json" }
        country = circuits.fetch("provider_countries").fetch(circuit.fetch("country"), nil) || circuits.fetch("countries").key(circuit.fetch("country"))
        raise "#{id}: provider country #{circuit.fetch('country')} disagrees with review #{review.fetch('country')}" unless country == review.fetch("country")
        country_code = "COUNTRY-#{country}"
        if circuits.fetch("countries").key?(country)
          add_new(records, record("Country", country_code, { "name" => circuits.fetch("countries").fetch(country), "abbreviation" => country }, {}, source: { "url" => "#{iso}#{country}" }))
        end
        state = "STATE-#{country}-#{review.fetch('subdivision')}"
        if review.key?("subdivision_name")
          add_new(records, record("State", state, { "name" => review.fetch("subdivision_name"), "abbreviation" => review.fetch("subdivision") },
            { "country" => country_code }, source: { "url" => "#{iso}#{country}" }))
        end
        circuit_source = { "url" => "#{File.dirname(@capture.fetch('source_url'))}/circuits/#{id}.json", "captured_on" => @capture.fetch("as_of") }
        city = review["city_code"]
        if city
          raise "Reviewed city #{city} is not in the catalog" unless known[city] == "City"
          raise "#{city} is not in #{state}" unless city.start_with?("CITY-#{country}-#{review.fetch('subdivision')}-")
        elsif (correction = review["city"]) # Jolpica's locality is a region or the wrong place; the review names the municipality.
          city = "CITY-#{country}-#{review.fetch('subdivision')}-#{token(correction.fetch('name'))}"
          add_new(records, record("City", city, { "name" => correction.fetch("name") }, { "state" => state },
            source: { "url" => correction.fetch("source"), "note" => "Jolpica gives the locality as #{circuit.fetch('locality')}; revision #{correction.fetch('revision')}." }))
        else
          city = "CITY-#{country}-#{review.fetch('subdivision')}-#{token(circuit.fetch('locality'))}"
          add_new(records, record("City", city, { "name" => circuit.fetch("locality") }, { "state" => state }, source: circuit_source))
        end
        stadium = "STADIUM-#{city.delete_prefix('CITY-')}-#{token(circuit.fetch('name'))}"
        add_new(records, record("Stadium", stadium, { "name" => circuit.fetch("name"), "url" => circuit.fetch("url") }, { "city" => city }, source: circuit_source))
        @stadiums[id] = stadium
      end
      write("foundation.yaml", records)
      @report["foundation"] = records.group_by { it.fetch("type") }.transform_values(&:size)
    end

    def season
      drivers = @capture.fetch("drivers").to_h { [ it.fetch("driver_id"), it ] }
      entrants = @results.map { it.fetch("driver_id") }.uniq.sort
      records = []
      # A Team has one Campaign a season. A team renamed mid-season under a new
      # constructor ID needs a reviewed split entry; its Campaign lists both entries.
      placings = (@capture.dig("constructor_standings", "rows") if @capture.fetch("complete")).to_a.to_h { [ it.fetch("constructor_id"), it.fetch("position") ] }
      @capture.fetch("constructors").group_by { team(it.fetch("constructor_id")) }.each do |team_code, list|
        records << team_record(team_code)
        attributes = { "display_name" => list.first.fetch("name") }
        if list.size > 1
          split = split_entries.dig(@year, team_code) or raise "#{@year}: one Team for several constructors: #{team_code} #{list.map { it.fetch('constructor_id') }}"
          attributes = { "display_name" => split.fetch("display_name"), "details" => { "championship_entries" => list.map do |constructor|
            id = constructor.fetch("constructor_id")
            rounds = @results.select { it.fetch("constructor_id") == id }.map { it.fetch("round") }.uniq.sort
            { "constructor" => constructor.fetch("name"), "jolpica_id" => id, "rounds" => "#{rounds.first}-#{rounds.last}", "placing" => placings[id] }.compact
          end, "note" => split.fetch("note") } }
        end
        records << record("Campaign", campaign(list.first.fetch("constructor_id")), attributes, { "team" => team_code, "season" => @season }, source: @source)
      end
      entrants.each do |driver_id|
        driver = drivers.fetch(driver_id)
        attributes = { "first_name" => driver.fetch("given_name"), "last_name" => driver.fetch("family_name"), "birthdate" => driver["date_of_birth"] }.compact
        records << record("Player", player(driver_id), attributes, { "sport" => SPORT }, source: @source, aliases: [ "MOT-JOLPICA-DRIVER_#{token(driver_id)}" ])
      end
      @results.map { [ it.fetch("driver_id"), it.fetch("constructor_id") ] }.uniq.sort.each do |driver_id, constructor_id|
        records << record("Activation", "#{campaign(constructor_id)}-PLAYER-#{player_suffix(driver_id)}", {},
          { "player" => player(driver_id), "campaign" => campaign(constructor_id) }, source: @source)
      end
      records.concat(number_runs) if @year.to_i >= PERSONAL_NUMBERS
      write("season.yaml", records)
      @report["season"] = records.group_by { it.fetch("type") }.transform_values(&:size)
    end

    # Numbers as observed runs: consecutive sessions in calendar order with the same
    # driver, team and number. A run's bounds are its first and last observed session.
    def number_runs
      sessions = @results.map { [ it.fetch("round"), it.fetch("session") ] }.uniq.sort_by { |round, session| [ round, session == "race" ? 1 : 0 ] }
      runs = []
      @results.group_by { it.fetch("driver_id") }.each do |driver_id, rows|
        raise "#{@year}: #{driver_id} has two results in one session" unless rows.map { [ it.fetch("round"), it.fetch("session") ] }.uniq.size == rows.size
        by_session = rows.to_h { [ [ it.fetch("round"), it.fetch("session") ], it ] }
        current = nil
        sessions.each_with_index do |session, index|
          row = by_session[session]
          key = row && [ team(row.fetch("constructor_id")), row.fetch("number") ]
          if key && current && current[:key] == key && current[:last_index] == index - 1
            current.merge!(last: session, last_index: index)
          elsif key
            current = { driver_id: driver_id, key: key, first: session, last: session, last_index: index }
            runs << current
          else
            current = nil
          end
        end
      end
      @report["number_runs"] = runs.group_by { it[:driver_id] }.select { |_, list| list.map { it[:key] }.uniq.size > 1 || list.size > 1 }
        .transform_values { |list| list.map { "#{it[:key][0].delete_prefix('MOT-F1-TEAM-')} ##{it[:key][1]} rounds #{it[:first][0]}-#{it[:last][0]}" } }.sort.to_h
      runs.sort_by { [ it[:driver_id], it[:first] ] }.map do |run|
        team_code, number = run[:key]
        from = session_date(@races.fetch(run[:first][0]), run[:first][1])
        through = session_date(@races.fetch(run[:last][0]), run[:last][1])
        record("JerseyNumberAssignment", "#{team_code}-PLAYER-#{player_suffix(run[:driver_id])}-NUMBER_#{number}-FROM_#{from.tr('-', '_')}",
          { "number" => number, "start_date" => from, "end_date" => through,
            "details" => { "period_basis" => "observed_session_results", "note" => "Car number in every published race and sprint result from the first to the last session of this run. The actual assignment period may be longer." } },
          { "player" => player(run[:driver_id]), "team" => team_code }, source: @source)
      end
    end

    def races
      records = []
      calendar = @capture.fetch("races")
      records << record("Contest", @championship, { "name" => "#{@year} FIA Formula One World Championship", "kind" => "championship",
        "begin_date" => calendar.first.fetch("date"), "end_date" => calendar.last.fetch("date") }, { "context" => LEAGUE, "season" => @season }, source: @source)
      placings = (@capture.dig("constructor_standings", "rows") if @capture.fetch("complete")).to_a.to_h { [ it.fetch("constructor_id"), it.fetch("position") ] }
      @capture.fetch("constructors").group_by { team(it.fetch("constructor_id")) }.each_value do |list|
        id = list.first.fetch("constructor_id")
        # A split team's entries were classified separately; their placings are in the Campaign's details.
        attributes = list.one? && placings[id] ? { "placing" => placings[id] } : {}
        records << record("Contestant", "#{@championship}-TEAM-#{team(id).delete_prefix('MOT-F1-TEAM-')}", attributes, { "contest" => @championship, "campaign" => campaign(id) })
      end
      results = @results.group_by { [ it.fetch("round"), it.fetch("session") ] }
      counts = Hash.new(0)
      calendar.each do |race|
        round = race.fetch("round")
        (race.key?("sprint") ? %w[sprint race] : %w[race]).each do |session|
          code = game_code(round, session)
          date = session_date(race, session)
          time = session == "sprint" ? race.fetch("sprint")["time"] : race["time"]
          name = session == "sprint" ? "#{race.fetch('race_name')} Sprint" : race.fetch("race_name")
          details = { "provider" => "jolpica", "round" => round, "session" => session, "start_time_utc" => (time && "#{date}T#{time}") }.compact
          records << record("Game", code, { "name" => name, "begin_date" => date, "end_date" => date, "details" => details },
            { "context" => LEAGUE, "season" => @season, "stadium" => @stadiums.fetch(race.fetch("circuit_id")) },
            source: { "url" => race.fetch("url", @capture.fetch("source_url")), "captured_on" => @capture.fetch("as_of") })
          metadata = { "round" => "round_#{round}" }
          metadata["series"] = "Sprint" if session == "sprint"
          records << record("ContestGame", "#{code}-CHAMPIONSHIP", { "metadata" => metadata }, { "contest" => @championship, "game" => code })
          rows = results.fetch([ round, session ], [])
          counts[rows.empty? ? "#{session}_scheduled" : "#{session}_with_results"] += 1
          rows.map { team(it.fetch("constructor_id")) }.uniq.sort.each do |team_code|
            records << record("Contestant", "#{code}-TEAM-#{team_code.delete_prefix('MOT-F1-TEAM-')}", {}, { "contest" => code, "campaign" => "#{@season}-TEAM-#{team_code.delete_prefix('MOT-F1-TEAM-')}" })
          end
          # A driver has one appearance per team in a session. One who drove two of
          # that team's cars (before the 1960s) appears in the better-placed one,
          # and the other car's result is listed with it.
          entries = rows.group_by { [ it.fetch("driver_id"), team(it.fetch("constructor_id")) ] }
          two_teams = entries.keys.map(&:first).tally.select { |_, count| count > 1 }.keys
          entries.each do |(driver_id, team_code), cars|
            main, *others = cars.sort_by { [ it.fetch("position"), it["number"].to_i ] }
            statistics = result(main)
            statistics["additional_cars"] = others.map { { "car_number" => it["number"] }.compact.merge(result(it)) } if others.any?
            suffix = two_teams.include?(driver_id) ? "-CAR_#{main.fetch('number')}" : ""
            records << record("Appearance", "#{code}-PLAYER-#{player_suffix(driver_id)}#{suffix}", { "jersey_number" => main["number"], "statistics" => statistics }.compact,
              { "player" => player(driver_id), "contestant" => "#{code}-TEAM-#{team_code.delete_prefix('MOT-F1-TEAM-')}" })
          end
        end
      end
      records.concat(titles) if @capture.fetch("complete")
      write("races.yaml", records)
      @report["races"] = records.group_by { it.fetch("type") }.transform_values(&:size).merge("sessions" => counts.sort.to_h)
      points_check
    end

    def result(row)
      { "finish_position" => row.fetch("position"), "position_text" => row.fetch("position_text"), "grid" => row.fetch("grid"),
        "laps" => row.fetch("laps"), "points" => number(row.fetch("points")), "status" => row.fetch("status") }
    end

    # The champions from the final standings. Jolpica's standings already apply
    # each era's dropped-score rules, so the titles come from them, not from sums.
    def titles
      standings_url = "#{File.dirname(@capture.fetch('source_url'))}/#{@year}/driverstandings.json"
      source = { "url" => standings_url, "captured_on" => @capture.fetch("as_of") }
      drivers = @capture.fetch("driver_standings")
      raise "#{@year}: final standings are after round #{drivers.fetch('round')}" unless drivers.fetch("round") == @races.size
      champion = drivers.fetch("rows").select { it.fetch("position") == 1 }
      raise "#{@year}: #{champion.size} drivers placed first" unless champion.size == 1
      champion = champion.first
      records = [ record("TitleAward", "#{@championship}-DRIVERS_TITLE", { "key" => "f1_drivers_championship", "name" => "World Drivers' Championship",
        "details" => { "points" => number(champion.fetch("points")), "wins" => champion.fetch("wins") } },
        { "contest" => @championship, "player" => player(champion.fetch("driver_id")) }, source: source) ]
      return records if @year.to_i < CONSTRUCTORS_TITLE

      constructors = @capture.fetch("constructor_standings")
      raise "#{@year}: constructor standings are after round #{constructors.fetch('round')}" unless constructors.fetch("round") == @races.size
      winner = constructors.fetch("rows").select { it.fetch("position") == 1 }
      raise "#{@year}: #{winner.size} constructors placed first" unless winner.size == 1
      winner = winner.first
      # The Constructors' Championship was the International Cup for F1 Constructors until 1981.
      name = @year.to_i < 1981 ? "International Cup for F1 Constructors" : "World Constructors' Championship"
      records << record("TitleAward", "#{@championship}-CONSTRUCTORS_TITLE", { "key" => "f1_constructors_championship", "name" => name,
        "details" => { "points" => number(winner.fetch("points")), "wins" => winner.fetch("wins") } },
        { "contest" => @championship, "winner" => "#{@championship}-TEAM-#{team(winner.fetch('constructor_id')).delete_prefix('MOT-F1-TEAM-')}" },
        source: source.merge("url" => standings_url.sub("driverstandings", "constructorstandings")))
    end

    # Each driver's points summed from appearances against the latest standings.
    # They differ before 1991, when only a driver's best results counted.
    def points_check
      standings = @capture["driver_standings"] or return
      summed = @results.select { it.fetch("round") <= standings.fetch("round") }.group_by { it.fetch("driver_id") }
        .transform_values { |rows| rows.sum { number(it.fetch("points")) } }
      differences = standings.fetch("rows").filter_map do |row|
        total = summed.fetch(row.fetch("driver_id"), 0)
        "#{row.fetch('driver_id')}: results #{total}, standings #{row.fetch('points')}" unless total == number(row.fetch("points"))
      end
      raise "#{@year}: summed points differ from the standings:\n  #{differences.join("\n  ")}" if differences.any? && @year.to_i >= FULL_POINTS
      @report["points_check"] = differences.empty? ? "matches standings after round #{standings.fetch('round')}" : differences
    end

    def run
      foundation
      season
      races
      @writer.finish(codes_path: File.join(SOURCES, @year, "catalog_codes.json"))
      report = JSON.pretty_generate(@report) + "\n"
      path = File.join(SOURCES, @year, "report.json")
      if @builder.check?
        raise "Generated report differs: #{path}" unless File.file?(path) && File.read(path, encoding: "UTF-8") == report
      else
        File.write(path, report)
      end
      puts({ season: @year, complete: @report.fetch("complete"), records: @report.slice("foundation", "season", "races").values.sum { it.except("sessions").values.sum } }.to_json)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  check = ARGV.delete("--check")
  seasons = ARGV.index("--seasons")&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) }.to_s.split(",").flat_map do |part|
    first, last = part.split("-").map(&:to_i)
    (first..(last || first)).map(&:to_s)
  end
  abort "Usage: ruby scripts/build_f1.rb [--seasons 2026,1950-1959] [--check]" unless ARGV.empty?
  F1Builder.new(seasons: seasons.empty? ? nil : seasons, check: check).run
end
