require "date"
require "json"
require "yaml"
require_relative "lib/seed_catalog"

# Dates the home venue moves of NBA, NFL, NHL and MLB teams since 2015 from
# the 2015-2025 home game capture (sources/tenancy_history/home_games.json).
#
# Each season's primary venue is the one where the team played the most
# completed home games, leaving out the reviewed interim and shared venues in
# sources/tenancy_history/venues.json. Consecutive seasons at one primary
# venue make one home tenancy. It starts on the first observed home game there
# and ends the day before the team's next home tenancy starts; the last one
# ends the day before the team's current tenancy (yaml/tenancies/current_2026.yml),
# or on its last observed home game when the team has no current tenancy.
# Only teams whose primary venue changed, or differs from their current one,
# get records. Interim venues become temporary tenancies, and shared venues
# shared tenancies, from the first to the last observed game there. No date
# is filled in: every start is an observed game.
#
#   ruby scripts/build_tenancy_history.rb [--check]
class TenancyHistoryBuilder
  ROOT = File.expand_path("..", __dir__)
  HISTORY = File.join(ROOT, "sources/tenancy_history")
  SPORTS = { "NBA" => "BKT", "NFL" => "FTB", "NHL" => "HCK", "MLB" => "BSB" }.freeze
  HOME_NOTE = "Home venue from observed regular-season home games: the tenancy starts on the first observed home game " \
    "at this venue and ends the day before the team's next home tenancy starts.".freeze
  LAST_NOTE = "Home venue from observed regular-season home games: the tenancy starts on the first observed home game " \
    "at this venue and ends on the last observed one; the team has no later tenancy in this library.".freeze

  def initialize(check: false, output: File.join(ROOT, "yaml/tenancies/history_2015_2025.yml"))
    @check, @output = check, output
    @writer = SeedCatalog::Writer.new(check: check)
  end

  def call
    capture = read(File.join(HISTORY, "home_games.json"))
    registry = read(File.join(HISTORY, "venues.json"))
    @as_of = capture.fetch("as_of")
    raise "Venue review predates this capture" unless registry.fetch("as_of") == @as_of

    build_lookup(registry)
    @temporary = registry.fetch("temporary").to_h { [ it.values_at("team", "season", "stadium"), it ] }
    @shared = registry.fetch("shared")
    @corrections = registry.fetch("corrections").to_h { [ it.values_at("team", "season", "from"), it ] }
    @corroborations = registry.fetch("corroborations")
    @used_corroborations = []
    current = YAML.safe_load(File.read(File.join(ROOT, "yaml/tenancies/current_2026.yml"))).fetch("records")
      .to_h { [ it.dig("references", "team"), { "start" => Date.iso8601(it.dig("attributes", "start_date")), "stadium" => it.dig("references", "stadium") } ] }

    seasons = capture.fetch("seasons").flat_map do |season|
      season.fetch("teams").map { it.merge("league" => season.fetch("league"), "season" => season.fetch("season")) }
    end
    @used_temporary, @used_corrections = [], []
    records = seasons.group_by { it.fetch("team") }.sort.flat_map do |team, rows|
      rows = rows.sort_by { it.fetch("season") }
      home_tenancies(team, rows, current[team]) + temporary_tenancies(team, rows)
    end
    records += @shared.map { shared_tenancy(it, seasons) }
    unused = @temporary.keys - @used_temporary
    raise "Reviewed interim venues not observed: #{unused.inspect}" if unused.any?
    unused = @corrections.keys - @used_corrections
    raise "Reviewed corrections not applied: #{unused.inspect}" if unused.any?
    unused = @corroborations - @used_corroborations
    raise "Corroborations that match no tenancy: #{unused.map { it.values_at('team', 'stadium', 'date') }.inspect}" if unused.any?
    check_overlaps(records, current)

    identities = venue_identities(registry, seasons)
    known = known_stadiums + identities.select { it.fetch("type") == "Stadium" }.map { it.fetch("code") }
    missing = records.map { it.dig("references", "stadium") }.uniq - known
    raise "Tenancies name stadiums the catalog lacks: #{missing.join(', ')}" if missing.any?

    document = { "format" => "micharisma-seeds/v1", "namespace" => "MIC", "catalog" => "ALA",
      "records" => identities + records.sort_by { it.fetch("code") } }
    @writer.write_batch(@output, document)
    @writer.finish(codes_path: File.join(HISTORY, "catalog_codes.json"))
    counts = records.group_by { it.dig("attributes", "role") }.transform_values(&:size)
    puts({ teams: records.map { it.dig("references", "team") }.uniq.size, tenancies: records.size }.merge(counts)
      .merge(cities: identities.count { it.fetch("type") == "City" }, stadiums: identities.count { it.fetch("type") == "Stadium" }).to_json)
  end

  private

  # Venue names as each season's source published them, by league. Reviewed
  # names come first; the rest resolve through the 2026 geography registry.
  def build_lookup(registry)
    @lookup = {}
    @venue_ids = {}
    registry.fetch("venues").each do |venue|
      venue.fetch("observations").each do |observation|
        bind([ observation.fetch("league"), observation.fetch("name") ], venue.fetch("code"))
        @venue_ids[venue.fetch("code")] = observation["venue_id"] if observation["venue_id"]
      end
    end
    registry.fetch("renamed").each do |entry|
      entry.fetch("names").each { bind([ "MLB", it ], entry.fetch("code")) }
      @venue_ids[entry.fetch("code")] = entry.fetch("venue_id")
    end
    geography = read(File.join(ROOT, "sources/geography_2026/venues.json")).fetch("venues")
      .flat_map { |venue| venue.fetch("observations").map { [ it.values_at("league", "name"), venue.fetch("code") ] } }.uniq
    geography.group_by(&:first).each do |key, pairs|
      next if @lookup.key?(key)
      @lookup[key] = pairs.one? ? pairs.first.last : :ambiguous
    end
    # A building another league's team plays in, such as the Raptors' 2020-21
    # arena in Tampa, resolves by its name alone when only one venue has it.
    geography.group_by { it.first.last }.each do |name, pairs|
      codes = pairs.map(&:last).uniq
      @lookup[[ nil, name ]] = codes.one? ? codes.first : :ambiguous
    end
  end

  def bind(key, code)
    raise "Venue name #{key.inspect} names two venues" if @lookup.key?(key) && @lookup[key] != code
    @lookup[key] = code
  end

  # The stadium a season's venue entry names, or nil when it is not reviewed.
  def stadium(row, venue)
    correction = @corrections[[ row.fetch("team"), row.fetch("season"), venue.fetch("venue") ]]
    if correction
      @used_corrections << correction.values_at("team", "season", "from")
      return correction.fetch("to")
    end
    code = @lookup.fetch([ row.fetch("league"), venue.fetch("venue") ]) { @lookup[[ nil, venue.fetch("venue") ]] }
    raise "Venue name #{venue.fetch('venue')} names several 2026 venues; review it" if code == :ambiguous
    if code && venue["venue_id"] && @venue_ids[code] && @venue_ids[code] != venue.fetch("venue_id")
      raise "#{row.fetch('team')} #{row.fetch('season')}: #{venue.fetch('venue')} is MLB venue #{venue.fetch('venue_id')}, not #{@venue_ids[code]}"
    end
    code
  end

  def interim?(row, code)
    @temporary.key?([ row.fetch("team"), row.fetch("season"), code ]) ||
      @shared.any? { it.fetch("team") == row.fetch("team") && it.fetch("seasons").include?(row.fetch("season")) && it.fetch("stadium") == code }
  end

  # The venue with the most home games in a season, leaving out interim and
  # shared venues. It must hold at least half the season's home games; a
  # season spent mostly at interim venues has none.
  def primary(row)
    venues = row.fetch("venues").map { [ it, stadium(row, it) ] }
    candidates = venues.reject { |_, code| interim?(row, code) }
    ranked = candidates.sort_by { |venue, _| -venue.fetch("games") }
    total = row.fetch("venues").sum { it.fetch("games") }
    if ranked.empty? || ranked.first.first.fetch("games") * 2 < total
      return nil if venues.any? { |_, code| interim?(row, code) }
      raise "No venue holds half of #{row.fetch('team')} #{row.fetch('season')} home games"
    end
    if ranked.size > 1 && ranked[0][0].fetch("games") == ranked[1][0].fetch("games")
      raise "Ambiguous primary venue for #{row.fetch('team')} #{row.fetch('season')}"
    end
    venue, code = ranked.first
    raise "Unreviewed primary venue for #{row.fetch('team')} #{row.fetch('season')}: #{venue.fetch('venue')}" unless code
    { "row" => row, "venue" => venue, "stadium" => code }
  end

  def home_tenancies(team, rows, current)
    runs = rows.filter_map { primary(it) }.chunk_while { |a, b| a.fetch("stadium") == b.fetch("stadium") }.to_a
    return [] if runs.empty?
    return [] if runs.one? && current && runs.first.first.fetch("stadium") == current.fetch("stadium")

    runs.each_with_index.map do |run, index|
      first, last = run.first, run.last
      start = Date.iso8601(first.dig("venue", "first", "date"))
      last_observed = Date.iso8601(last.dig("venue", "last", "date"))
      following = runs[index + 1]
      finish = if following then Date.iso8601(following.first.dig("venue", "first", "date")) - 1
               elsif current then current.fetch("start") - 1
               else last_observed
               end
      raise "#{team}: last observed game #{last_observed} at #{first.fetch('stadium')} is after #{finish}" if last_observed > finish
      details = { "bounds" => "observed", "first_season" => season_code(first.fetch("row")), "first_observed_event" => first.dig("venue", "first", "event"),
        "last_season" => season_code(last.fetch("row")), "last_observed_game" => last_observed.iso8601 }
      note = following || current ? HOME_NOTE : LAST_NOTE
      corrected = run.select { @corrections.key?([ team, it.dig("row", "season"), it.dig("venue", "venue") ]) }
      source = { "url" => first.dig("row", "url"), "captured_on" => @as_of, "note" => note }
      if corrected.any?
        correction = @corrections.fetch([ team, corrected.first.dig("row", "season"), corrected.first.dig("venue", "venue") ])
        details["corrected_seasons"] = corrected.map { season_code(it.fetch("row")) }
        source["note"] += " #{correction.fetch('note')} Correction source: #{correction.fetch('url')}"
      end
      corroborate(source, team, first.fetch("stadium"), start, required: index.positive?)
      tenancy(team, "home", start, finish, details, source, first.fetch("stadium"))
    end
  end

  # A move inside the capture window, or an interim stint, needs a team or
  # league announcement that confirms it; a dated one must name the start.
  def corroborate(source, team, stadium, start, required:, dated: true)
    match = @corroborations.find do |entry|
      entry.fetch("team") == team && entry.fetch("stadium") == stadium && (entry["date"] ? entry["date"] == start.iso8601 : !dated)
    end
    raise "#{team}: no announcement confirms #{stadium} from #{start}" if required && !match
    return unless match
    @used_corroborations << match
    source["corroboration"] = { "url" => match.fetch("url"), "published_on" => match["published_on"] }.compact
  end

  def temporary_tenancies(team, rows)
    rows.flat_map do |row|
      row.fetch("venues").filter_map do |venue|
        code = stadium(row, venue)
        entry = @temporary[[ team, row.fetch("season"), code ]]
        next unless entry
        @used_temporary << entry.values_at("team", "season", "stadium")
        details = { "bounds" => "observed", "season" => season_code(row), "first_observed_event" => venue.dig("first", "event"),
          "last_observed_event" => venue.dig("last", "event"), "games" => venue.fetch("games") }
        source = { "url" => row.fetch("url"), "captured_on" => @as_of,
          "note" => "Interim home venue from observed regular-season home games, first to last. #{entry.fetch('note')}" }
        start = Date.iso8601(venue.dig("first", "date"))
        corroborate(source, team, code, start, required: true, dated: @corroborations.any? { it.values_at("team", "stadium", "date") == [ team, code, start.iso8601 ] })
        tenancy(team, "temporary", start, Date.iso8601(venue.dig("last", "date")), details, source, code)
      end
    end
  end

  # A shared stint starts at the reviewed first game after the team moved
  # its home, and ends on the last observed game there.
  def shared_tenancy(entry, seasons)
    rows = seasons.select { it.fetch("team") == entry.fetch("team") && entry.fetch("seasons").include?(it.fetch("season")) }.sort_by { it.fetch("season") }
    raise "Shared seasons not observed for #{entry.fetch('team')}" unless rows.map { it.fetch("season") } == entry.fetch("seasons")
    observed = rows.flat_map { |row| row.fetch("venues").select { stadium(row, it) == entry.fetch("stadium") } }
    raise "#{entry.fetch('team')} has no observed games at #{entry.fetch('stadium')} in every shared season" unless observed.size == rows.size
    first = entry.fetch("first")
    start = Date.iso8601(first.fetch("date"))
    unless start >= Date.iso8601(entry.dig("after", "date")) && start.between?(Date.iso8601(observed.first.dig("first", "date")), Date.iso8601(observed.first.dig("last", "date")))
      raise "Shared start #{start} for #{entry.fetch('team')} is outside its observed games"
    end
    details = { "bounds" => "observed", "first_season" => season_code(rows.first), "first_observed_event" => first.fetch("event"),
      "last_season" => season_code(rows.last), "last_observed_event" => observed.last.dig("last", "event") }
    source = { "url" => first.fetch("url"), "captured_on" => @as_of,
      "note" => "Shared venue from observed regular-season home games. #{entry.fetch('note')} Move date source: #{entry.dig('after', 'url')}" }
    tenancy(entry.fetch("team"), "shared", start, Date.iso8601(observed.last.dig("last", "date")), details, source, entry.fetch("stadium"))
  end

  def tenancy(team, role, start, finish, details, source, stadium)
    raise "#{team}: tenancy ends #{finish} before it starts #{start}" if finish < start
    { "type" => "Tenancy", "code" => "#{team}-TENANCY-#{start.iso8601.tr('-', '_')}",
      "attributes" => { "role" => role, "start_date" => start.iso8601, "end_date" => finish.iso8601, "details" => details, "source" => source },
      "references" => { "team" => team, "stadium" => stadium } }
  end

  # Home tenancies must not overlap one another or the team's current one.
  def check_overlaps(records, current)
    raise "Duplicate tenancy codes" unless records.map { it.fetch("code") }.uniq.size == records.size
    records.select { it.dig("attributes", "role") == "home" }.group_by { it.dig("references", "team") }.each do |team, rows|
      ranges = rows.map { Date.iso8601(it.dig("attributes", "start_date"))..Date.iso8601(it.dig("attributes", "end_date")) }.sort_by(&:begin)
      ranges.each_cons(2) { |a, b| raise "#{team}: home tenancies overlap" unless a.end < b.begin }
      raise "#{team}: history overlaps the current tenancy" if current[team] && ranges.last.end >= current[team].fetch("start")
    end
  end

  def season_code(row)
    "#{SPORTS.fetch(row.fetch('league'))}-#{row.fetch('league')}-SEASON_#{row.fetch('season')}"
  end

  # City and Stadium records for the reviewed venues, sourced from the
  # earliest season that observed them.
  def venue_identities(registry, seasons)
    records = []
    registry.fetch("venues").each do |venue|
      names = venue.fetch("observations").map { it.values_at("league", "name") }
      seen = seasons.select { |row| row.fetch("venues").any? { names.include?([ row.fetch("league"), it.fetch("venue") ]) } }.min_by { it.fetch("season") }
      raise "Reviewed venue #{venue.fetch('code')} is never observed" unless seen
      country, state, city = venue.values_at("country", "state", "city")
      city_code = "CITY-#{country}-#{state}-#{token(city)}"
      unless venue.fetch("code").start_with?("STADIUM-#{country}-#{state}-#{token(city)}-")
        raise "#{venue.fetch('code')} does not match its city #{city_code}"
      end
      source = { "url" => seen.fetch("url"), "captured_on" => @as_of }
      records << { "type" => "City", "code" => city_code, "attributes" => { "name" => city }, "references" => { "state" => "STATE-#{country}-#{state}" }, "source" => source }
      stadium_source = venue["note"] ? source.merge("note" => venue.fetch("note")) : source
      records << { "type" => "Stadium", "code" => venue.fetch("code"), "attributes" => { "name" => venue.fetch("name") }, "references" => { "city" => city_code }, "source" => stadium_source }
    end
    records.uniq { it.fetch("code") }.sort_by { [ it.fetch("type") == "City" ? 0 : 1, it.fetch("code") ] }
  end

  def known_stadiums
    Dir.glob(File.join(SeedCatalog::LIBRARY, "catalog/venues/*.yml")).flat_map { SeedCatalog.read_catalog(it.delete_prefix("#{SeedCatalog::LIBRARY}/")).keys }
  end

  def token(value)
    value.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").upcase.gsub(/[^A-Z0-9]+/, "_").gsub(/\A_|_\z/, "")
  end

  def read(path)
    JSON.parse(File.read(path, encoding: "UTF-8"))
  end
end

if $PROGRAM_NAME == __FILE__
  check = ARGV.delete("--check")
  abort "Usage: ruby scripts/build_tenancy_history.rb [--check]" unless ARGV.empty?
  TenancyHistoryBuilder.new(check: check).call
end
