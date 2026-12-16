require "json"
require "set"
require_relative "../../../../lib/micharisma_seeders/lib/micharisma_seeders"
require_relative "lib/seed_catalog"
require_relative "lib/team_identity"

# Builds WNBA seasons from sources/wnba: the league, its conferences, Teams
# with their memberships and home tenancies, the arenas they played in, and
# for each season the Campaigns and each club's appearance roster.
#
# Identity is decided once per season by --bind, which writes
# sources/wnba/{season}/identity_bindings.json from the catalog's ESPN athlete
# aliases. The build reads only that file, so its output doesn't depend on the
# catalog it writes to. Players are matched by ESPN athlete ID only, never by
# name, as in the Ivy League batch.
#
#   ruby scripts/build_wnba.rb --bind [--seasons 2026]   # once per new season, then review the file
#   ruby scripts/build_wnba.rb [--seasons 2026] [--check]
class WnbaBuilder
  ROOT = File.expand_path("..", __dir__)
  SOURCES = File.join(ROOT, "sources/wnba")
  OUTPUT = File.join(ROOT, "yaml/wnba")
  LEAGUE = "BKT-LEAGUE-WNBA".freeze
  SPORT = "SPORT-BKT".freeze
  CUP_FINAL = "WNBA Commissioner's Cup Championship".freeze
  # 2021's Cup final is tagged only as "WNBA Commissioner's Cup" (no Championship), so match by event id.
  CUP_FINAL_EVENTS = { "2021" => "401353913" }.freeze
  CONFERENCES = { "Eastern Conference" => "East", "Western Conference" => "West" }.freeze

  def self.token(value)
    value.to_s.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").tr("øØłŁæÆœŒ", "oOlLaAoO").upcase.gsub(/[^A-Z0-9]+/, "_").gsub(/\A_|_\z/, "")
  end

  def self.alias_code(id) = "BKT-ESPN-PLAYER_#{id}"
  def self.read(path) = JSON.parse(File.read(path, encoding: "UTF-8"))

  def initialize(seasons: nil, check: false, sources: SOURCES, output: OUTPUT, library: SeedCatalog::LIBRARY, overrides: nil)
    @check, @sources, @output, @library = check, sources, output, library
    @captured = Dir.glob(File.join(@sources, "*/season.json")).map { File.basename(File.dirname(it)) }.sort
    @seasons = seasons || @captured
    missing = @seasons - @captured
    raise "Seasons not captured: #{missing.join(', ')}" if missing.any?
    @teams = self.class.read(File.join(@sources, "teams.json")).fetch("teams")
    @team_identity = TeamIdentity::Resolver.from_wnba_teams(@teams, league: LEAGUE, provider: "espn")
      .merge(overrides || TeamIdentity::Resolver.load_overrides)
  end

  def bind
    registry = MICharismaSeeders::SequenceRegistry.read(File.join(@library, "entity_sequences.yaml"))
    reader = MICharismaSeeders::Reader.new(registry: registry)
    rows = Dir.glob(File.join(@library, "**/*.{yaml,yml,json}")).reject { it.end_with?("entity_sequences.yaml") }.flat_map { reader.read(it) }
    known = {}
    rows.each { |row| ([ row.code ] + row.aliases).each { known[it] = row.code } }
    @seasons.each do |season|
      path = File.join(@sources, season, "identity_bindings.json")
      raise "#{path} exists; bindings are reviewed once. Delete it to rebind." if File.file?(path)
      players = self.class.read(File.join(@sources, season, "season.json")).fetch("players")
      claimed = {}
      bindings = players.to_h do |player|
        id = player.fetch("source_id")
        existing = known[self.class.alias_code(id)]
        next [ id, { "code" => existing, "basis" => "existing_espn_id" } ] if existing
        code = "BKT-WNBA-PLAYER-#{[ player.fetch('last_name'), player.fetch('first_name') ].map { self.class.token(it) }.reject(&:empty?).join('_')}"
        code += "_SOURCE_ESPN_#{id}" if known.key?(code) || claimed.key?(code)
        claimed[code] = id
        [ id, { "code" => code, "basis" => "new" } ]
      end
      document = { "season" => season, "rule" => "An ESPN athlete ID binds to the catalog player already carrying its BKT-ESPN-PLAYER alias. Otherwise it is a new player; a new player whose code is taken is coded with _SOURCE_ESPN_{ID}. Names are never matched.",
        "bindings" => bindings.sort_by { |id, _| id.to_i }.to_h }
      File.write(path, JSON.pretty_generate(document) + "\n")
      puts({ season: season, bindings: bindings.size }.merge(bindings.values.map { it.fetch("basis") }.tally.sort.to_h).to_json)
    end
  end

  # Team-level records (stadium, membership, home tenancy) describe the present, so only the latest captured season writes them.
  # Historical/defunct Teams that don't appear in the latest season emit their Team record in their final captured season.
  def run
    latest = @captured.max_by(&:to_i)
    latest_team_codes = Set.new
    final_season_by_team = {}
    @captured.sort_by(&:to_i).each do |season|
      capture = self.class.read(File.join(@sources, season, "season.json"))
      capture.fetch("teams").each do |entry|
        espn_id = entry.fetch("espn_id")
        code = @team_identity.team_code(espn_id, season: season, provider: "espn", league: LEAGUE) ||
          raise("ESPN team #{espn_id} is not in sources/wnba/teams.json")
        final_season_by_team[code] = season
        latest_team_codes << code if season == latest
      end
    end
    @seasons.each do |season|
      SeasonBuild.new(
        season,
        check: @check,
        latest: season == latest,
        sources: @sources,
        output: @output,
        library: @library,
        team_identity: @team_identity,
        latest_team_codes: latest_team_codes,
        final_season_by_team: final_season_by_team
      ).run
    end
  end

  class SeasonBuild
    def initialize(season, check:, latest:, sources: SOURCES, output: OUTPUT, library: SeedCatalog::LIBRARY, team_identity: nil, latest_team_codes: Set.new, final_season_by_team: {})
      @label = season
      @latest = latest
      @sources = sources
      @output = output
      @latest_team_codes = latest_team_codes
      @final_season_by_team = final_season_by_team
      @dir = File.join(@sources, season)
      @capture = WnbaBuilder.read(File.join(@dir, "season.json"))
      raise "#{season}/season.json is season #{@capture.fetch('season')}" unless @capture.fetch("season") == season
      bindings = File.join(@dir, "identity_bindings.json")
      raise "#{bindings} is missing; run --bind and review it" unless File.file?(bindings)
      @bindings = WnbaBuilder.read(bindings).fetch("bindings")
      @teams = WnbaBuilder.read(File.join(@sources, "teams.json")).fetch("teams")
      @team_identity = team_identity || TeamIdentity::Resolver.from_wnba_teams(@teams, league: LEAGUE, provider: "espn")
        .merge(TeamIdentity::Resolver.load_overrides)
      @venues = WnbaBuilder.read(File.join(@sources, "venues.json"))
      check_path = File.join(@dir, "reference_check.json")
      @reference_names = File.file?(check_path) ? WnbaBuilder.read(check_path).fetch("name_variants") : {}
      @check = check
      @writer = SeedCatalog::Writer.new(check: check, library: library)
      @season = "BKT-WNBA-SEASON_#{season}"
      @as_of = @capture.fetch("as_of")
      @meaning = @capture.fetch("meaning")
      @report = {}
    end

    def record(type, code, attributes = {}, references = {}, source: nil, aliases: nil)
      row = { "type" => type, "code" => code, "attributes" => attributes, "references" => references }
      row["aliases"] = aliases if aliases
      row["source"] = source if source
      row
    end

    def source(url, note = nil) = { "url" => url, "captured_on" => @as_of, "note" => note }.compact
    def resolved_team(espn_id) = @team_identity.resolve(espn_id, season: @label, provider: "espn", league: LEAGUE) || raise("ESPN team #{espn_id} is not in sources/wnba/teams.json")
    def team(espn_id) = @teams.fetch(espn_id.to_s, {}).merge(resolved_team(espn_id).details)
    def team_code(espn_id) = resolved_team(espn_id).team_code
    def conference_code(name) = "BKT-WNBA-CONFERENCE-#{WnbaBuilder.token(name)}"
    def player_code(id) = @bindings.fetch(id) { raise "ESPN athlete #{id} has no binding; run --bind" }.fetch("code")

    def venue(observed)
      name = observed.fetch("name").downcase
      matches = @venues.fetch("venues").select { |venue| venue.fetch("names").any? { it.downcase == name } }
      raise "Unmapped venue #{observed.inspect}; review sources/wnba/venues.json" unless matches.one?
      matches.first
    end

    # Optional reviewed fixes when ESPN's box score disagrees with Basketball Reference
    # (empty DNP lists, "--" minutes for a player who played, or a phantom 0-minute line).
    def games
      @games ||= patched_games
    end

    def patched_games
      list = Marshal.load(Marshal.dump(@capture.fetch("games")))
      path = File.join(@dir, "appearance_patches.json")
      return list unless File.file?(path)
      patches = WnbaBuilder.read(path)
      by_id = list.to_h { [ it.fetch("id"), it ] }
      patches.fetch("exclude", []).each do |row|
        game = by_id.fetch(row.fetch("event_id"))
        game.fetch("appearances").each_value { it.reject! { |line| line.fetch("id") == row.fetch("player_id") } }
      end
      patches.fetch("include", []).each do |row|
        game = by_id.fetch(row.fetch("event_id"))
        lines = game.fetch("appearances")[row.fetch("team_id")] ||= []
        next if lines.any? { it.fetch("id") == row.fetch("player_id") }
        line = { "id" => row.fetch("player_id") }
        line["jersey"] = row["jersey"] if row["jersey"]
        line["position"] = row["position"] if row["position"]
        lines << line
      end
      list
    end
    def regular = games.select { it.fetch("season_type") == "regular_season" }

    def run
      raise "The #{@label} season isn't complete in this capture" unless games.any? { it.fetch("season_type") == "playoffs" }
      records = league + places + @capture.fetch("teams").flat_map { club(it) } + players
      check_reference
      document = { "format" => "micharisma-seeds/v1", "namespace" => "MIC", "catalog" => "ALA",
        "source" => source("https://site.api.espn.com/apis/site/v2/sports/basketball/wnba", @meaning), "records" => records }
      @writer.write_batch(File.join(@output, @label, "season.yaml"), document)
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
      puts({ season: @label }.merge(@report.slice("records", "bindings")).to_json)
    end

    def league
      teams_page = { "url" => "https://www.wnba.com/teams", "captured_on" => @as_of }
      dates = regular.map { it.fetch("date") }.sort
      [ record("League", LEAGUE, { "name" => "Women's National Basketball Association", "abbreviation" => "WNBA", "url" => "https://www.wnba.com/" },
          { "sport" => SPORT, "jurisdiction" => "COUNTRY-US" }, source: teams_page) ] +
        @capture.fetch("teams").map { it.fetch("conference") }.uniq.sort.map do |name|
          record("Conference", conference_code(name), { "name" => name, "abbreviation" => CONFERENCES.fetch(name) }, { "league" => LEAGUE },
            source: source("https://site.api.espn.com/apis/v2/sports/basketball/wnba/standings?season=#{@label}"))
        end +
        [ record("Season", @season, { "label" => @label, "start_date" => dates.first, "end_date" => dates.last },
          { "league" => LEAGUE, "year" => "YEAR-#{@label}" },
          source: source("https://site.api.espn.com/apis/site/v2/sports/basketball/wnba", "First and last completed regular-season games (US Eastern dates) in the clubs' ESPN season schedules.")) ]
    end

    def places
      reviewed = { "url" => "https://site.api.espn.com/apis/site/v2/sports/basketball/wnba", "captured_on" => @as_of,
        "note" => "Venue locality from ESPN's #{@label} WNBA season schedules, reviewed in sources/wnba/venues.json." }
      @venues.dig("places", "states").map do |state|
        record("State", state.fetch("code"), { "name" => state.fetch("name"), "abbreviation" => state.fetch("abbreviation") },
          { "country" => state.fetch("country") }, source: { "url" => state.fetch("source") })
      end +
        @venues.dig("places", "cities").map { record("City", it.fetch("code"), { "name" => it.fetch("name") }, { "state" => it.fetch("state") }, source: reviewed) } +
        @venues.fetch("venues").select { it["new"] }.map do |venue|
          record("Stadium", venue.fetch("stadium"), { "name" => venue.fetch("name") }, { "city" => venue.fetch("city") }, source: reviewed)
        end
    end

    def club(entry)
      id = entry.fetch("espn_id")
      details = team(id)
      code = team_code(id)
      abbreviation = details.fetch("code")
      campaign = "#{@season}-TEAM-#{abbreviation}"
      conference = conference_code(entry.fetch("conference"))
      home = regular.select { it.fetch("home") == id && !it.fetch("neutral_site") }.sort_by { [ it.fetch("date"), it.fetch("id").to_i ] }
      counts = home.map { venue(it.fetch("venue")).fetch("stadium") }.tally.sort_by { |stadium, count| [ -count, stadium ] }
      raise "#{abbreviation} has tied primary venues: #{counts.inspect}" if counts.size > 1 && counts[0][1] == counts[1][1]
      stadium = counts.first.first
      city = @venues.fetch("venues").find { it.fetch("stadium") == stadium }.fetch("city")
      first_home = home.find { venue(it.fetch("venue")).fetch("stadium") == stadium }
      @report[abbreviation] = { "home_venues" => counts.to_h }
      name = "#{details.fetch('territory')} #{details.fetch('mascot')}"
      unless entry.fetch("season_display_name") == name
        raise "#{abbreviation} was #{entry.fetch('season_display_name')} in #{@label}; give teams.json a reviewed name for that season"
      end
      team_source = source(entry.fetch("url"))
      schedule = source("https://site.api.espn.com/apis/site/v2/sports/basketball/wnba/teams/#{id}/schedule?season=#{@label}&seasontype=2")
      team_record = record("Team", code, { "territory" => details.fetch("territory"), "mascot" => details.fetch("mascot"), "abbreviation" => abbreviation },
        { "league" => LEAGUE, "stadium" => stadium }, source: team_source)
      current = if @latest
        [
          team_record,
          record("Membership", "#{code}-MEMBERSHIP-#{WnbaBuilder.token(entry.fetch('conference'))}", { "active" => true },
            { "team" => code, "league" => LEAGUE, "conference" => conference }, source: source("https://site.api.espn.com/apis/v2/sports/basketball/wnba/standings?season=#{@label}")),
          record("Tenancy", "#{code}-TENANCY-#{first_home.fetch('date').tr('-', '_')}",
            { "role" => "home", "start_date" => first_home.fetch("date"),
              "details" => { "bounds" => "observed", "season" => @season, "first_observed_event" => first_home.fetch("id") } },
            { "team" => code, "stadium" => stadium },
            source: schedule.merge("note" => "Home venue for most #{@label} regular-season home games. The start date is the first observation in this capture, not the date the team moved in."))
        ]
      elsif !@latest_team_codes.include?(code) && @final_season_by_team.fetch(code, @label) == @label
        [ team_record ]
      else
        []
      end
      records = current + [
        record("Campaign", campaign, { "display_name" => name, "abbreviation" => abbreviation,
          "details" => { "wins" => entry.fetch("wins"), "losses" => entry.fetch("losses") } },
          { "team" => code, "season" => @season, "conference" => conference, "stadium" => stadium, "city" => city }, source: team_source)
      ]
      roster = "#{campaign}-ROSTER-APPEARANCES"
      roster_source = source("https://site.api.espn.com/apis/site/v2/sports/basketball/wnba/teams/#{id}/schedule?season=#{@label}", @meaning)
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

    # Each game a player got into for the club, as [game, box score line].
    def appearances(espn_id)
      games.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |game, players|
        game.fetch("appearances").fetch(espn_id, []).each { players[it.fetch("id")] << [ game, it ] }
      end
    end

    def cup_final?(game)
      game["note"] == WnbaBuilder::CUP_FINAL || game.fetch("id") == WnbaBuilder::CUP_FINAL_EVENTS[@label]
    end

    def entry_details(player, lines)
      kinds = lines.map { |game, _| cup_final?(game) ? "commissioners_cup_final" : game.fetch("season_type") }.tally
      { "provider" => "espn", "source_id" => player,
        "positions" => lines.filter_map { |_, line| line["position"] }.uniq.sort,
        "jerseys" => lines.filter_map { |_, line| line["jersey"] }.uniq.sort_by(&:to_i),
        "regular_season_games" => kinds["regular_season"], "commissioners_cup_final_games" => kinds["commissioners_cup_final"],
        "playoff_games" => kinds["playoffs"] }.reject { |_, value| value.nil? || value == [] }
    end

    def players
      by_id = @capture.fetch("players").to_h { [ it.fetch("source_id"), it ] }
      raise "Bindings and capture list different players" unless by_id.keys.sort == @bindings.keys.sort
      @bindings.select { |_, binding| binding.fetch("basis") == "new" }.sort_by { |id, _| id.to_i }.map do |id, binding|
        player = by_id.fetch(id)
        attributes = player.slice("first_name", "last_name", "birthdate")
        attributes["photo_urls"] = [ player.fetch("photo_url") ] if player["photo_url"]
        record("Player", binding.fetch("code"), attributes, { "sport" => SPORT },
          source: source("https://sports.core.api.espn.com/v2/sports/basketball/leagues/wnba/athletes/#{id}"), aliases: [ WnbaBuilder.alias_code(id) ])
      end
    end

    def name_key(name) = WnbaBuilder.token(name).delete("_")

    # Basketball Reference's regular-season games per club must equal ESPN's, less the Commissioner's Cup final, which doesn't count in the standings.
    def check_reference
      names = @capture.fetch("players").to_h { [ it.fetch("source_id"), @reference_names.fetch(it.fetch("source_id"), it.fetch("display_name")) ] }
      reference = @capture.dig("basketball_reference", "rows").group_by { it.fetch("team") }
      differences = @capture.fetch("teams").flat_map do |entry|
        id = entry.fetch("espn_id")
        espn = appearances(id).to_h do |player, lines|
          [ name_key(names.fetch(player)), lines.count { |game, _| game.fetch("season_type") == "regular_season" && !cup_final?(game) } ]
        end.reject { |_, count| count.zero? }
        theirs = reference.fetch(team(id).fetch("basketball_reference"), []).to_h { [ name_key(it.fetch("name")), it.fetch("games") ] }
        (espn.keys | theirs.keys).reject { espn[it] == theirs[it] }.map { [ team(id).fetch("code"), it, espn[it], theirs[it] ] }
      end
      raise "ESPN and Basketball Reference regular-season appearances differ: #{differences.inspect}" if differences.any?
      @report["reference_check"] = { "url" => @capture.dig("basketball_reference", "url"), "rows" => @capture.dig("basketball_reference", "rows").size,
        "result" => "Every club's regular-season appearances and games match, by name", "name_variants" => @reference_names.size }
    end
  end
end

if $PROGRAM_NAME == __FILE__
  check = ARGV.delete("--check")
  bind = ARGV.delete("--bind")
  seasons = ARGV.index("--seasons")&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) }.to_s.split(",").flat_map do |part|
    first, last = part.split("-").map(&:to_i)
    (first..(last || first)).map(&:to_s)
  end
  abort "Usage: ruby scripts/build_wnba.rb [--bind] [--seasons 2026,1997-2000] [--check]" unless ARGV.empty? && !(bind && check)
  builder = WnbaBuilder.new(seasons: seasons.empty? ? nil : seasons, check: check)
  bind ? builder.bind : builder.run
end
