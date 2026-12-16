require "json"
require "set"
require_relative "../../../../lib/micharisma_seeders/lib/micharisma_seeders"
require_relative "lib/seed_catalog"
require_relative "lib/team_identity"

# Builds domestic soccer league seasons from sources/soccer_leagues/{league}:
# the league, its clubs with their league membership and home tenancy, the
# grounds they played at, and for each season the Season, a Campaign per club
# with its final table line, and each club's appearance roster.
#
# Clubs are shared with the Champions League batch by ESPN club ID
# (SOC-CLUB-ESPN_{id}). Players are matched by ESPN athlete ID only, decided
# once per season by --bind, which writes {season}/identity_bindings.json from
# the catalog's SOC-ESPN-PLAYER aliases. Binding stops when a new player's name
# matches a catalog soccer player with no ESPN ID, until a reviewed decision is
# added to the league's identity_overrides.json.
#
#   ruby scripts/build_espn_soccer.rb --league laliga --bind [--seasons 2025_2026]   # then review the file
#   ruby scripts/build_espn_soccer.rb --league laliga [--seasons 2025_2026] [--check]
class EspnSoccerBuilder
  ROOT = File.expand_path("..", __dir__)
  SPORT = "SPORT-SOC".freeze

  def self.token(value)
    value.to_s.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").tr("øØłŁæÆœŒßđĐı", "oOlLaAoOsdDi").upcase.gsub(/[^A-Z0-9]+/, "_").gsub(/\A_|_\z/, "")
  end

  def self.alias_code(id) = "SOC-ESPN-PLAYER_#{id}"
  def self.read(path) = JSON.parse(File.read(path, encoding: "UTF-8"))
  def self.name_key(first, last) = token([ first, last ].compact.join(" ")).delete("_")

  def initialize(league:, seasons: nil, check: false)
    @league, @check = league, check
    @sources = File.join(ROOT, "sources/soccer_leagues", league)
    raise "No sources for #{league}" unless File.directory?(@sources)
    captured = Dir.glob(File.join(@sources, "*/season.json")).map { File.basename(File.dirname(it)) }.sort
    @seasons = seasons || captured
    missing = @seasons - captured
    raise "Seasons not captured: #{missing.join(', ')}" if missing.any?
  end

  def bind
    registry = MICharismaSeeders::SequenceRegistry.read(File.join(ROOT, "yaml/entity_sequences.yaml"))
    reader = MICharismaSeeders::Reader.new(registry: registry)
    rows = Dir.glob(File.join(ROOT, "yaml/**/*.{yaml,yml,json}")).reject { it.end_with?("entity_sequences.yaml") }.flat_map { reader.read(it) }
    known = {}
    rows.each { |row| ([ row.code ] + row.aliases).each { known[it] = row.code } }
    # Catalog soccer players with no ESPN ID, by name: a same-named new player needs a reviewed decision.
    unbound = rows.select { it.type == "Player" && (it.references["sport"] || it.scope["sport"]) == SPORT && it.aliases.none? { it.start_with?("SOC-ESPN-PLAYER_") } }
      .group_by { self.class.name_key(it.attributes["first_name"], it.attributes["last_name"]) }
    # A namesake under any league prefix is a homonym, so a new code takes the provider ID.
    names = known.values.uniq.select { it.start_with?("SOC-") && it.include?("-PLAYER-") }.map { it.split("-PLAYER-").last }.to_set
    overrides_path = File.join(@sources, "identity_overrides.json")
    overrides = File.file?(overrides_path) ? self.class.read(overrides_path).fetch("overrides") : {}
    @seasons.each do |season|
      path = File.join(@sources, season, "identity_bindings.json")
      raise "#{path} exists; bindings are reviewed once. Delete it to rebind." if File.file?(path)
      players = self.class.read(File.join(@sources, season, "season.json")).fetch("players")
      claimed = {}
      unresolved = []
      prefix = "SOC-#{self.class.read(File.join(@sources, 'league.json')).fetch('segment')}-PLAYER-"
      bindings = players.to_h do |player|
        id = player.fetch("source_id")
        existing = known[self.class.alias_code(id)]
        next [ id, { "code" => existing, "basis" => "existing_espn_id" } ] if existing
        if (override = overrides[id])
          next [ id, override.slice("code").merge("basis" => override.fetch("basis"), "reason" => override.fetch("reason")) ]
        end
        namesakes = unbound.fetch(self.class.name_key(player["first_name"], player["last_name"]), [])
        unresolved << { "espn_id" => id, "name" => player.fetch("display_name"), "birthdate" => player["birthdate"], "catalog" => namesakes.map(&:code) } if namesakes.any?
        code = prefix + [ player["last_name"], player["first_name"] ].map { self.class.token(it) }.reject(&:empty?).join("_")
        code += "_SOURCE_ESPN_#{id}" if known.key?(code) || names.include?(code.split("-PLAYER-").last) || claimed.key?(code)
        claimed[code] = id
        [ id, { "code" => code, "basis" => "new" } ]
      end
      raise "Same-named catalog players without ESPN IDs; decide each in #{overrides_path}: #{JSON.pretty_generate(unresolved)}" if unresolved.any?
      document = { "season" => season, "rule" => "An ESPN athlete ID binds to the catalog player already carrying its SOC-ESPN-PLAYER alias, or to a reviewed override. Otherwise it is a new player; a new player whose code is taken is coded with _SOURCE_ESPN_{ID}. Names are never matched.",
        "bindings" => bindings.sort_by { |id, _| id.to_i }.to_h }
      File.write(path, JSON.pretty_generate(document) + "\n")
      puts({ league: @league, season: season, bindings: bindings.size }.merge(bindings.values.map { it.fetch("basis") }.tally.sort.to_h).to_json)
    end
  end

  # Club-level records (league, stadium, membership, home tenancy) describe the present, so only the latest captured season writes them.
  def run
    latest = Dir.glob(File.join(@sources, "*/season.json")).map { File.basename(File.dirname(it)) }.max
    @seasons.each { SeasonBuild.new(@league, @sources, it, check: @check, latest: it == latest).run }
  end

  class SeasonBuild
    def initialize(league, sources, season, check:, latest:)
      @key, @label, @latest, @check = league, season, latest, check
      @dir = File.join(sources, season)
      @capture = EspnSoccerBuilder.read(File.join(@dir, "season.json"))
      raise "#{season}/season.json is season #{@capture.fetch('season')}" unless @capture.fetch("season") == season
      bindings = File.join(@dir, "identity_bindings.json")
      raise "#{bindings} is missing; run --bind and review it" unless File.file?(bindings)
      @bindings = EspnSoccerBuilder.read(bindings).fetch("bindings")
      @identity = EspnSoccerBuilder.read(File.join(sources, "league.json"))
      registry = EspnSoccerBuilder.read(File.join(sources, "clubs.json"))
      raise "clubs.json is for #{registry.fetch('league')}" unless registry.fetch("league") == @identity.fetch("code")
      @clubs = registry.fetch("clubs")
      @venues = EspnSoccerBuilder.read(File.join(sources, "venues.json"))
      @writer = SeedCatalog::Writer.new(check: check)
      @team_identity = TeamIdentity::Resolver.load_overrides
      @league = @identity.fetch("code")
      @segment = @identity.fetch("segment")
      @season = "SOC-#{@segment}-SEASON_#{season}"
      @as_of = @capture.fetch("as_of")
      @meaning = @capture.fetch("meaning")
      @site = "https://site.api.espn.com/apis/site/v2/sports/soccer/#{@capture.fetch('espn_league')}"
      @output = File.join(ROOT, "yaml/soccer_leagues", league, "#{season}.yaml")
      @report = {}
    end

    def record(type, code, attributes = {}, references = {}, source: nil, aliases: nil)
      row = { "type" => type, "code" => code, "attributes" => attributes, "references" => references }
      row["aliases"] = aliases if aliases
      row["source"] = source if source
      row
    end

    def source(url, note = nil) = { "url" => url, "captured_on" => @as_of, "note" => note }.compact
    def club(espn_id) = @clubs.fetch(espn_id) { raise "ESPN club #{espn_id} is not in clubs.json" }
    def team_code(espn_id) = @team_identity.team_code(espn_id, season: @label, provider: "espn", league: @league) || "SOC-CLUB-ESPN_#{espn_id}"
    def player_code(id) = @bindings.fetch(id) { raise "ESPN athlete #{id} has no binding; run --bind" }.fetch("code")
    def matches = @capture.fetch("matches")

    def venue(observed)
      matches = @venues.fetch("venues").select { |venue| venue.fetch("espn_ids").include?(observed.fetch("id")) }
      raise "Unmapped venue #{observed.inspect}; review venues.json" unless matches.one?
      matches.first
    end

    def run
      records = league + places + @capture.fetch("clubs").flat_map { club_records(it) } + players
      check_totals
      document = { "format" => "micharisma-seeds/v1", "namespace" => "MIC", "catalog" => "ALA",
        "source" => source(@site, @meaning), "records" => records }
      @writer.write_batch(@output, document)
      @writer.finish(codes_path: File.join(@dir, "catalog_codes.json"))
      @report["records"] = records.group_by { it.fetch("type") }.transform_values(&:size).sort.to_h
      @report["bindings"] = @bindings.values.map { it.fetch("basis") }.tally.sort.to_h
      text = JSON.pretty_generate(@report) + "\n"
      path = File.join(@dir, "report.json")
      if @check
        raise "Generated report differs: #{path}" unless File.file?(path) && File.read(path, encoding: "UTF-8") == text
      else
        File.write(path, text)
      end
      puts({ league: @key, season: @label }.merge(@report.slice("records", "bindings")).to_json)
    end

    def league
      dates = matches.map { it.fetch("date") }.sort
      year = @label.split("_").first
      attributes = { "label" => @label, "start_date" => dates.first, "end_date" => dates.last }
      references = { "league" => @league, "year" => "YEAR-#{year}" }
      note = "First and last league matches (local dates) in the clubs' ESPN season schedules."
      if (postseason = @capture["postseason"])
        playoffs = postseason.fetch("matches").map { it.fetch("date") }.sort
        champion = postseason.fetch("champion_espn_id")
        wikipedia = postseason.fetch("wikipedia")
        raise "ESPN's champion #{club(champion).fetch('name')} is not Wikipedia's #{wikipedia.fetch('winner')}" unless club(champion).fetch("name") == wikipedia.fetch("winner")
        attributes.merge!("playoff_start_date" => playoffs.first, "playoff_end_date" => playoffs.last)
        references["champion"] = team_code(champion)
        note += " Playoff dates are the first and last playoff matches; the champion won ESPN's final (event #{postseason.fetch('final')}), matching Wikipedia's #{wikipedia.fetch('url')} (revision #{wikipedia.fetch('revision')})."
      end
      [ record("League", @league, @identity.slice("name", "abbreviation", "url"), { "sport" => SPORT, "jurisdiction" => @identity.fetch("jurisdiction") },
          source: { "url" => @identity.fetch("source"), "captured_on" => @identity.fetch("reviewed_on") }),
        record("Season", @season, attributes, references, source: source(@site, note)) ]
    end

    def places
      reviewed = { "url" => @site, "captured_on" => @as_of,
        "note" => "Ground locality reviewed in sources/soccer_leagues/#{@key}/venues.json; ESPN's city fields are kept in the capture." }
      @venues.dig("places", "states").map do |state|
        record("State", state.fetch("code"), { "name" => state.fetch("name"), "abbreviation" => state.fetch("abbreviation") },
          { "country" => state.fetch("country") }, source: { "url" => state.fetch("source") })
      end +
        @venues.dig("places", "cities").map { record("City", it.fetch("code"), { "name" => it.fetch("name") }, { "state" => it.fetch("state") }, source: reviewed) } +
        @venues.fetch("venues").select { it["new"] }.map do |venue|
          record("Stadium", venue.fetch("stadium"), { "name" => venue.fetch("name") }, { "city" => venue.fetch("city") },
            source: reviewed.merge("url" => venue.fetch("source", @site)))
        end
    end

    def club_records(entry)
      id = entry.fetch("espn_id")
      details = club(id)
      code = team_code(id)
      abbreviation = details.fetch("abbreviation")
      name = details.fetch("name")
      raise "#{abbreviation} was #{entry.fetch('season_display_name')} in #{@label}; give clubs.json a reviewed name" unless entry.fetch("season_display_name") == name
      campaign = "#{@season}-TEAM-#{abbreviation}"
      home = matches.select { it.fetch("home") == id && !it.fetch("neutral_site") }.sort_by { [ it.fetch("date"), it.fetch("id").to_i ] }
      counts = home.map { venue(it.fetch("venue")).fetch("stadium") }.tally.sort_by { |stadium, count| [ -count, stadium ] }
      raise "#{abbreviation} has tied primary grounds: #{counts.inspect}" if counts.size > 1 && counts[0][1] == counts[1][1]
      stadium = counts.first.first
      city = @venues.fetch("venues").find { it.fetch("stadium") == stadium }.fetch("city")
      first_home = home.find { venue(it.fetch("venue")).fetch("stadium") == stadium }
      @report[abbreviation] = { "home_grounds" => counts.to_h }
      team_source = source(entry.fetch("url"))
      schedule = source("#{@site}/teams/#{id}/schedule?season=#{@label.split('_').first}")
      following = @capture["next_season"] || @capture["current_clubs"]&.merge("season" => "current") or raise "The latest season needs the following season's standings or ESPN's current clubs for memberships"
      evidence = following.fetch("season") == "current" ? "ESPN's current list of the league's clubs" : "ESPN's #{following.fetch('season')} table"
      current = [
        record("Team", code, { "mascot" => name, "abbreviation" => abbreviation }, { "league" => @league, "stadium" => stadium }, source: team_source),
        record("Membership", "#{code}-MEMBERSHIP-#{@segment}", { "active" => following.fetch("clubs").include?(id) },
          { "team" => code, "league" => @league },
          source: source(following.fetch("url"), "Active when the club is in #{evidence}; no start or end date is asserted.")),
        record("Tenancy", "#{code}-TENANCY-#{first_home.fetch('date').tr('-', '_')}",
          { "role" => "home", "start_date" => first_home.fetch("date"),
            "details" => { "bounds" => "observed", "season" => @season, "first_observed_event" => first_home.fetch("id") } },
          { "team" => code, "stadium" => stadium },
          source: schedule.merge("note" => "Ground for most #{@label.tr('_', '–')} league home matches. The start date is the first observation in this capture, not the date the club moved in."))
      ]
      table = entry.slice("rank", "played", "wins", "draws", "losses", "goals_for", "goals_against", "points")
      records = (@latest ? current : []) + [
        record("Campaign", campaign, { "display_name" => name, "abbreviation" => abbreviation, "details" => table },
          { "team" => code, "season" => @season, "stadium" => stadium, "city" => city }, source: source(entry.fetch("standings_url")))
      ]
      roster = "#{campaign}-ROSTER-APPEARANCES"
      roster_source = source(schedule.fetch("url"), @meaning)
      records << record("Roster", roster, { "kind" => "season_appearance_union", "coverage" => "complete", "details" => { "meaning" => @meaning } },
        { "campaign" => campaign }, source: roster_source)
      appearances(id).sort_by { |player, _| player.to_i }.each do |player, lines|
        player_code = player_code(player)
        records << record("Activation", "#{campaign}-PLAYER-#{player_code.split('-PLAYER-').last}", {}, { "player" => player_code, "campaign" => campaign }, source: roster_source)
        records << record("RosterEntry", "#{roster}-PLAYER_#{player}", { "details" => entry_details(player, lines) },
          { "roster" => roster, "player" => player_code }, source: roster_source)
      end
      records
    end

    # Each match a player got into for the club, as [match, lineup line].
    def appearances(espn_id)
      matches.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |match, players|
        match.fetch("appearances").fetch(espn_id, []).each { players[it.fetch("id")] << [ match, it ] }
      end
    end

    def entry_details(player, lines)
      { "provider" => "espn", "source_id" => player,
        "positions" => lines.filter_map { |_, line| line["position"] }.reject { it == "SUB" }.uniq.sort,
        "jerseys" => lines.filter_map { |_, line| line["jersey"] }.uniq.sort_by(&:to_i),
        "appearances" => lines.size, "starts" => lines.count { |_, line| line.fetch("starter") } }.reject { |_, value| value == [] }
    end

    def players
      by_id = @capture.fetch("players").to_h { [ it.fetch("source_id"), it ] }
      raise "Bindings and capture list different players" unless by_id.keys.sort == @bindings.keys.sort
      @bindings.select { |_, binding| binding.fetch("basis") == "new" }.sort_by { |id, _| id.to_i }.map do |id, binding|
        player = by_id.fetch(id)
        attributes = { "first_name" => (player["first_name"] || player.fetch("display_name")).strip, "last_name" => player["last_name"].to_s.strip }
        attributes["birthdate"] = player["birthdate"] if player["birthdate"]
        attributes["photo_urls"] = [ player.fetch("photo_url") ] if player["photo_url"]
        record("Player", binding.fetch("code"), attributes, { "sport" => SPORT },
          source: source("https://sports.core.api.espn.com/v2/sports/soccer/leagues/#{@capture.fetch('espn_league')}/athletes/#{id}"),
          aliases: [ EspnSoccerBuilder.alias_code(id) ])
      end
    end

    # ESPN's season totals on each club's season roster listing are league-wide, so a player who moved between
    # clubs carries his combined total. They must equal the lineup counts summed across clubs, apart from reviewed
    # exceptions in totals_exceptions.json. Players no longer listed by any club are counted, not checked.
    # That file can also record, with its evidence, matchdays a league's totals leave out (omit_dates) and that
    # its totals count only the listing club's matches (listing_club_only).
    def check_totals
      path = File.join(@dir, "totals_exceptions.json")
      reviewed = File.file?(path) ? EspnSoccerBuilder.read(path) : {}
      exceptions = reviewed.fetch("exceptions", {})
      omitted = reviewed.fetch("omit_dates", [])
      by_club = reviewed.fetch("listing_club_only", false)
      lineups = Hash.new { |hash, key| hash[key] = [ 0, 0 ] }
      matches.reject { omitted.include?(it.fetch("date")) }.each do |match|
        match.fetch("appearances").each do |club, lines|
          lines.each do |line|
            key = by_club ? [ line.fetch("id"), club ] : line.fetch("id")
            lineups[key][0] += 1
            lineups[key][1] += 1 unless line.fetch("starter")
          end
        end
      end
      totals = {}
      @capture.fetch("season_totals").each do |club, listing|
        listing.fetch("players").each do |player|
          key = by_club ? [ player.fetch("id"), club ] : player.fetch("id")
          value = player.values_at("appearances", "sub_ins")
          raise "ESPN lists #{player.fetch('id')} with totals #{totals[key]} and #{value}" if totals.key?(key) && totals[key] != value
          totals[key] = value
        end
      end
      differences = totals.filter_map do |key, theirs|
        ours = lineups.fetch(key, [ 0, 0 ])
        next if ours == theirs
        player = Array(key).first
        expected = exceptions[player]
        next if expected && expected.values_at("lineups", "totals") == [ ours, theirs ]
        [ player, ours, theirs ]
      end
      raise "Lineups and ESPN season totals differ ([player, [apps, sub-ins] from lineups, from totals]): #{differences.inspect}" if differences.any?
      stale = exceptions.keys.reject { |player| totals.any? { |key, theirs| Array(key).first == player && lineups.fetch(key, [ 0, 0 ]) != theirs } }
      raise "Exceptions no longer needed: #{stale.inspect}" if stale.any?
      @report["season_totals_check"] = { "checked" => (totals.keys & lineups.keys).size, "not_listed" => (lineups.keys - totals.keys).size,
        "reviewed_exceptions" => exceptions.size, "omitted_dates" => (omitted if omitted.any?), "listing_club_only" => (true if by_club),
        "result" => "Every listed player's league appearances and substitute appearances match ESPN's season totals, apart from the reviewed exceptions" }.compact
    end
  end
end

if $PROGRAM_NAME == __FILE__
  option = ->(flag) { ARGV.index(flag)&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) } }
  check = ARGV.delete("--check")
  bind = ARGV.delete("--bind")
  league = option.("--league")
  seasons = option.("--seasons")&.split(",")
  abort "Usage: ruby scripts/build_espn_soccer.rb --league laliga [--bind] [--seasons 2025_2026] [--check]" unless league && ARGV.empty? && !(bind && check)
  builder = EspnSoccerBuilder.new(league: league, seasons: seasons, check: check)
  bind ? builder.bind : builder.run
end
