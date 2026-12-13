require "digest"
require "fileutils"
require "json"
require "net/http"
require "uri"

# Captures Formula One seasons from Jolpica-F1, the Ergast-compatible successor
# to the Ergast API. For each season: calendar, circuits, constructors, drivers,
# every published race and sprint result, and the latest standings. The
# all-time driver and constructor tables go to sources/f1/registry.json, so
# codes and name collisions are decided against every driver, not only the
# captured seasons.
#
#   ruby scripts/capture_f1.rb --as-of YYYY-MM-DD --seasons 2026,1958[,1950-1959] [--registry] [--refresh]
class F1Capture
  ROOT = File.expand_path("..", __dir__)
  BASE = "https://api.jolpi.ca/ergast/f1".freeze
  CACHE = File.join(ROOT, "sources/.http-cache/f1")
  OUTPUT = File.join(ROOT, "sources/f1")
  PAGE = 100

  def initialize(as_of:, seasons:, registry: false, refresh: false)
    @as_of, @seasons, @registry, @refresh = as_of, seasons, registry, refresh
  end

  def fetch(path, offset: 0)
    url = "#{BASE}/#{path}.json?limit=#{PAGE}&offset=#{offset}"
    cache = File.join(CACHE, "#{Digest::SHA256.hexdigest(url)}.json")
    body = if File.file?(cache) && !@refresh
      File.read(cache, encoding: "UTF-8")
    else
      response = nil
      # Jolpica allows four requests a second and 500 an hour. A 429 means wait:
      # honor Retry-After, give up after an hour of waiting in total.
      6.times do
        sleep 0.5
        response = Net::HTTP.get_response(URI(url))
        break unless response.code == "429"
        wait = [ response["Retry-After"].to_i, 60 ].max
        warn "Rate limited on #{url}; waiting #{wait}s"
        sleep wait
      end
      raise "#{url} returned #{response.code}" unless response.is_a?(Net::HTTPSuccess)
      FileUtils.mkdir_p(CACHE)
      File.write(cache, response.body)
      response.body.force_encoding("UTF-8")
    end
    JSON.parse(body).fetch("MRData")
  end

  # Every page of a table, checked against the advertised total and the season echo.
  def all(path, table, key, season: nil)
    rows = []
    offset = 0
    loop do
      data = fetch(path, offset: offset)
      raise "#{path} returned season #{data.dig(table, 'season')}" if season && data.dig(table, "season") && data.dig(table, "season") != season
      rows.concat(data.fetch(table).fetch(key))
      offset += PAGE
      break if offset >= data.fetch("total").to_i
    end
    total = fetch(path).fetch("total").to_i # Cached by now.
    raise "#{path}: #{rows.size} rows, total #{total}" unless rows.size == total
    rows
  end

  # Results tables nest result rows under races and page by result row, not by race.
  def results(path, key, season)
    rows = []
    offset = 0
    total = nil
    loop do
      data = fetch(path, offset: offset)
      total = data.fetch("total").to_i
      break if total.zero?
      raise "#{path} returned season #{data.dig('RaceTable', 'season')}" unless data.dig("RaceTable", "season") == season
      data.dig("RaceTable", "Races").each do |race|
        race.fetch(key).each { |row| rows << [ race.fetch("round"), row ] }
      end
      offset += PAGE
      break if offset >= total
    end
    raise "#{path}: #{rows.size} rows, total #{total}" unless rows.size == total
    rows
  end

  def driver(row)
    { "driver_id" => row.fetch("driverId"), "given_name" => row.fetch("givenName"), "family_name" => row.fetch("familyName"),
      "code" => row["code"], "permanent_number" => row["permanentNumber"], "date_of_birth" => row["dateOfBirth"],
      "nationality" => row["nationality"], "url" => row["url"] }.compact
  end

  def constructor(row)
    { "constructor_id" => row.fetch("constructorId"), "name" => row.fetch("name"), "nationality" => row["nationality"], "url" => row["url"] }.compact
  end

  def registry
    path = File.join(OUTPUT, "registry.json")
    return unless @registry || !File.file?(path)

    document = {
      "provider" => "jolpica", "league" => "F1", "as_of" => @as_of,
      "source_urls" => %W[#{BASE}/drivers.json #{BASE}/constructors.json],
      "meaning" => "Jolpica-F1's all-time driver and constructor tables: everyone who entered a World Championship event, including drivers who never started. Used to assign codes and find name collisions; a season's own tables decide who raced it.",
      "drivers" => all("drivers", "DriverTable", "Drivers").map { driver(it) }.sort_by { it.fetch("driver_id") },
      "constructors" => all("constructors", "ConstructorTable", "Constructors").map { constructor(it) }.sort_by { it.fetch("constructor_id") }
    }
    write(path, document)
    puts({ registry: { drivers: document.fetch("drivers").size, constructors: document.fetch("constructors").size } }.to_json)
  end

  # Final (or latest) standings. Entrants the championship didn't classify have no position.
  def standings(season, table, key, entity, id_name)
    path = "#{season}/#{table}"
    rows = []
    round = nil
    offset = 0
    loop do # One standings list, paged by standing row.
      data = fetch(path, offset: offset)
      lists = data.dig("StandingsTable", "StandingsLists")
      return nil if data.fetch("total").to_i.zero?
      raise "#{path} returned season #{data.dig('StandingsTable', 'season')}" unless data.dig("StandingsTable", "season") == season
      raise "#{path} returned #{lists.size} lists" unless lists.size == 1 && (round.nil? || lists.first.fetch("round") == round)
      round = lists.first.fetch("round")
      rows.concat(lists.first.fetch(key))
      offset += PAGE
      break if offset >= data.fetch("total").to_i
    end
    raise "#{path}: #{rows.size} rows" unless rows.size == fetch(path).fetch("total").to_i
    { "round" => round.to_i,
      "rows" => rows.map do |row|
        { id_name => row.fetch(entity).fetch("#{entity.downcase}Id"), "position" => row["position"]&.to_i,
          "position_text" => row.fetch("positionText"), "points" => row.fetch("points"), "wins" => row.fetch("wins").to_i }
      end }
  end

  def season(season)
    races = all(season, "RaceTable", "Races", season: season)
    circuits = all("#{season}/circuits", "CircuitTable", "Circuits")
    constructors = all("#{season}/constructors", "ConstructorTable", "Constructors", season: season)
    drivers = all("#{season}/drivers", "DriverTable", "Drivers", season: season)
    rounds = races.map { it.fetch("round") }
    raise "#{season}: rounds are not 1..#{rounds.size}" unless rounds == (1..rounds.size).map(&:to_s)
    scheduled = races.map { it.dig("Circuit", "circuitId") }.uniq
    missing = scheduled - circuits.map { it.fetch("circuitId") }
    raise "#{season}: calendar circuits missing from the circuit table: #{missing.join(', ')}" if missing.any?
    # The circuit table can keep circuits whose races were dropped from the calendar.
    unscheduled = circuits.map { it.fetch("circuitId") } - scheduled
    circuits = circuits.select { scheduled.include?(it.fetch("circuitId")) }

    result_rows = { "race" => results("#{season}/results", "Results", season), "sprint" => results("#{season}/sprint", "SprintResults", season) }
    known_drivers = drivers.map { it.fetch("driverId") }
    known_constructors = constructors.map { it.fetch("constructorId") }
    normalized = result_rows.flat_map do |session, rows|
      rows.map do |round, row|
        driver_id, constructor_id = row.dig("Driver", "driverId"), row.dig("Constructor", "constructorId")
        raise "#{season}: unknown driver #{driver_id} in round #{round}" unless known_drivers.include?(driver_id)
        raise "#{season}: unknown constructor #{constructor_id} in round #{round}" unless known_constructors.include?(constructor_id)
        raise "#{season}: sprint result for round #{round}, which has no sprint" if session == "sprint" && !races[round.to_i - 1].key?("Sprint")
        { "round" => round.to_i, "session" => session, "driver_id" => driver_id, "constructor_id" => constructor_id,
          "number" => row["number"], "position" => row.fetch("position").to_i, "position_text" => row.fetch("positionText"),
          "points" => row.fetch("points"), "grid" => row.fetch("grid").to_i, "laps" => row.fetch("laps").to_i, "status" => row.fetch("status") }.compact
      end
    end
    # Before the 1960s a driver could start in two cars, and two drivers could share
    # one (both are listed with the car's result). One driver in one car twice is an error.
    normalized.group_by { [ it.fetch("round"), it.fetch("session") ] }.each do |(round, session), rows|
      repeated = rows.map { [ it.fetch("driver_id"), it["number"] ] }.tally.select { |_, count| count > 1 }.keys
      raise "#{season} round #{round} #{session} repeats #{repeated.inspect}" if repeated.any?
    end

    with_results = normalized.select { it.fetch("session") == "race" }.map { it.fetch("round") }.uniq
    driver_standings = standings(season, "driverstandings", "DriverStandings", "Driver", "driver_id")
    constructor_standings = standings(season, "constructorstandings", "ConstructorStandings", "Constructor", "constructor_id")
    complete = with_results.size == races.size && driver_standings&.fetch("round") == races.size
    document = {
      "provider" => "jolpica", "league" => "F1", "season" => season, "as_of" => @as_of, "source_url" => "#{BASE}/#{season}.json",
      "meaning" => "Jolpica-F1 calendar, circuits, constructors and drivers for the #{season} season, with every published race and sprint result and the latest standings as of the capture date. The driver table includes drivers who entered but never started; only drivers with results are race entrants. Races after the capture date have no results.",
      "complete" => complete,
      "races" => races.map do |race|
        { "round" => race.fetch("round").to_i, "race_name" => race.fetch("raceName"), "date" => race.fetch("date"), "time" => race["time"],
          "circuit_id" => race.dig("Circuit", "circuitId"), "url" => race["url"],
          "sprint" => race["Sprint"] && { "date" => race.dig("Sprint", "date"), "time" => race.dig("Sprint", "time") } }.compact
      end,
      "circuits" => circuits.map do |circuit|
        location = circuit.fetch("Location")
        { "circuit_id" => circuit.fetch("circuitId"), "name" => circuit.fetch("circuitName"), "locality" => location.fetch("locality"),
          "country" => location.fetch("country"), "lat" => location["lat"], "long" => location["long"], "url" => circuit["url"] }
      end.sort_by { it.fetch("circuit_id") },
      "unscheduled_circuits" => unscheduled.sort,
      "constructors" => constructors.map { constructor(it) }.sort_by { it.fetch("constructor_id") },
      "drivers" => drivers.map { driver(it) }.sort_by { it.fetch("driver_id") },
      "results" => normalized.sort_by { [ it.fetch("round"), it.fetch("session") == "race" ? 1 : 0, it.fetch("position"), it.fetch("driver_id") ] },
      "driver_standings" => driver_standings,
      "constructor_standings" => constructor_standings
    }.compact
    write(File.join(OUTPUT, season, "season.json"), document)
    sessions = document.fetch("results").map { [ it.fetch("round"), it.fetch("session") ] }.uniq.group_by(&:last).transform_values(&:size)
    puts({ season: season, complete: complete, races: races.size, circuits: circuits.size, constructors: constructors.size, drivers: drivers.size,
      entrants: document.fetch("results").map { it.fetch("driver_id") }.uniq.size, sessions_with_results: sessions }.to_json)
  end

  def write(path, document)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.pretty_generate(document) + "\n")
  end

  def run
    registry
    @seasons.each { season(it) }
  end
end

if $PROGRAM_NAME == __FILE__
  option = ->(name) { ARGV.index(name)&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) } }
  as_of = option.("--as-of")
  seasons = option.("--seasons").to_s.split(",").flat_map do |part|
    first, last = part.split("-").map(&:to_i)
    (first..(last || first)).map(&:to_s)
  end
  registry = ARGV.delete("--registry")
  refresh = ARGV.delete("--refresh")
  usage = "Usage: ruby scripts/capture_f1.rb --as-of YYYY-MM-DD --seasons 2026,1950-1959 [--registry] [--refresh]"
  abort usage unless as_of&.match?(/\A\d{4}-\d{2}-\d{2}\z/) && seasons.any? && seasons.all? { it.to_i >= 1950 } && ARGV.empty?
  F1Capture.new(as_of: as_of, seasons: seasons, registry: registry, refresh: refresh).run
end
