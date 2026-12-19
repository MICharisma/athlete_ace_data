require "json"
require "set"
require_relative "lib/seeders"
require_relative "lib/seed_catalog"
require_relative "lib/player_identity"
require_relative "lib/world_cup_edition"

# Builds a FIFA World Cup batch (men's or women's) from its sources directory:
# FIFA, its member associations' national sides as Teams in a FIFA_MEN /
# FIFA_WOMEN League (confederations are its Conferences, and each Team
# represents a Country), the World Cup as its own League with a Season and
# champion for every tournament, and for each captured tournament a Campaign
# per team with its squad roster.
#
# Players are matched by ESPN athlete ID only, as for the domestic leagues:
# --bind writes {season}/identity_bindings.json from the catalog's
# SOC-ESPN-PLAYER aliases, and stops when a new player's name matches a catalog
# soccer player with no ESPN ID until identity_overrides.json settles it.
# Women's athletes share ESPN IDs with NWSL/WSL club batches; they never share
# IDs with men's players, and names are never matched.
#
#   ruby scripts/build_world_cup.rb --bind --season 2026
#   ruby scripts/build_world_cup.rb --league fifa.wwc --bind --season 2023
#   ruby scripts/build_world_cup.rb [--league fifa.world|fifa.wwc] [--check]
class WorldCupBuilder
  ROOT = File.expand_path("..", __dir__)
  SPORT = "SPORT-SOC".freeze
  SITE = WorldCupEdition::SITE
  STAGES = [ "Group Stage", "Round of 32", "Round of 16", "Quarterfinals", "Semifinals", "3rd-Place Match", "Final" ].freeze

  def self.read(path) = JSON.parse(File.read(path, encoding: "UTF-8"))
  def self.token(value) = SeedCatalog.token(value)
  def self.name_key(first, last) = SeedCatalog.name_key(first, last)
  def self.player_alias(id) = "SOC-ESPN-PLAYER_#{id}"
  def self.team_alias(id) = "SOC-ESPN-TEAM_#{id}"

  def initialize(edition:, check: false)
    @edition, @check = edition, check
    @slug = edition.fetch("slug")
    @sources = File.join(ROOT, edition.fetch("sources"))
    @fifa = self.class.read(File.join(@sources, "fifa.json"))
    @registry = self.class.read(File.join(@sources, "teams.json"))
    @champions = self.class.read(File.join(@sources, "champions.json"))
    @seasons = Dir.glob(File.join(@sources, "*/tournament.json")).map { File.basename(File.dirname(it)) }.sort
    @captures = @seasons.to_h { [ it, self.class.read(File.join(@sources, it, "tournament.json")) ] }
    @league = @fifa.dig("member_league", "code")
    @member_segment = @fifa.dig("member_league", "segment")
    @competition = @fifa.dig("competition", "code")
    @competition_segment = @fifa.dig("competition", "segment")
    @report = {}
  end

  def bind(season)
    overrides_path = File.join(@sources, "identity_overrides.json")
    overrides = File.file?(overrides_path) ? self.class.read(overrides_path).fetch("overrides") : {}
    catalog = PlayerIdentity::Catalog.load(sport: SPORT, alias_prefix: /\ASOC-ESPN-PLAYER_(.+)\z/)
    binder = PlayerIdentity::Binder.new(
      catalog: catalog,
      prefix: "SOC-#{@competition_segment}-PLAYER-",
      source_suffix: ->(id) { "_SOURCE_ESPN_#{id}" },
      existing_basis: "existing_espn_id",
      overrides: overrides,
      overrides_path: overrides_path,
      override_keys: %w[code url basis reason],
      check_unbound_namesakes: :stop,
      cross_league_homonyms: true,
      unresolved_error: ->(unresolved) { "Same-named catalog players without ESPN IDs; decide each in #{overrides_path}: #{JSON.pretty_generate(unresolved)}" }
    )
    rule = "An ESPN athlete ID binds to the catalog player already carrying its SOC-ESPN-PLAYER alias, or to a reviewed override. Otherwise it is a new player; a new player whose code is taken is coded with _SOURCE_ESPN_{ID}. Names are never matched. Women's IDs bind to NWSL/WSL players when shared; they never match men's players."
    summary = binder.write_bindings(
      path: File.join(@sources, season, "identity_bindings.json"),
      season: season,
      rule: rule,
      players: @captures.fetch(season).fetch("players")
    )
    puts summary.to_json
  end

  def record(type, code, attributes = {}, references = {}, source: nil, aliases: nil)
    row = { "type" => type, "code" => code, "attributes" => attributes, "references" => references }
    row["aliases"] = aliases if aliases
    row["source"] = source if source
    row
  end

  def source(url, as_of, note = nil) = { "url" => url, "captured_on" => as_of, "note" => note }.compact

  def run
    writer = SeedCatalog::Writer.new(check: @check)
    builds = @seasons.map { SeasonBuild.new(self, it) }
    records = governance + countries + teams + memberships + tournaments + builds.flat_map(&:records)
    document = { "format" => "micharisma-seeds/v1", "namespace" => "MIC", "catalog" => "ALA",
      "source" => { "url" => "#{SITE}/#{@slug}", "note" => @edition.fetch("source_note") }, "records" => records }
    writer.write_batch(File.join(ROOT, @edition.fetch("yaml")), document)
    writer.finish(codes_path: File.join(@sources, "catalog_codes.json"))
    @report["records"] = records.group_by { it.fetch("type") }.transform_values(&:size).sort.to_h
    text = JSON.pretty_generate(@report) + "\n"
    path = File.join(@sources, "report.json")
    if @check
      raise "Generated report differs: #{path}" unless File.file?(path) && File.read(path, encoding: "UTF-8") == text
    else
      File.write(path, text)
    end
    puts({ league: @slug, seasons: @seasons }.merge(@report.slice("records")).to_json)
  end

  attr_reader :fifa, :league, :competition, :captures, :report, :edition, :sources, :member_segment, :competition_segment, :slug, :registry

  def reviewed = { "url" => "https://inside.fifa.com/", "captured_on" => @fifa.fetch("reviewed_on") }

  def governance
    federation = @fifa.fetch("federation")
    member = @fifa.fetch("member_league")
    competition = @fifa.fetch("competition")
    rows = []
    rows << record("Federation", federation.fetch("code"), federation.slice("name", "abbreviation", "url"), source: reviewed) unless federation["emit"] == false
    rows + [
      record("League", @league, member.slice("name", "abbreviation", "url"), { "sport" => SPORT, "jurisdiction" => federation.fetch("code") },
        source: reviewed.merge("note" => member.fetch("note"))),
      record("League", @competition, competition.slice("name", "abbreviation", "url", "year_of_origin"),
        { "sport" => SPORT, "jurisdiction" => federation.fetch("code") }, source: reviewed.merge("url" => competition.fetch("url")))
    ] + @fifa.fetch("confederations").map do |confederation|
      record("Conference", confederation.fetch("code"), confederation.slice("name", "abbreviation"), { "league" => @league },
        source: reviewed.merge("url" => confederation.fetch("url")))
    end
  end

  def countries
    path = File.join(@sources, "countries.json")
    return [] unless File.file?(path)
    listed = self.class.read(path)
    listed.fetch("countries").map do |country|
      record("Country", country.fetch("code"), country.slice("name", "abbreviation"), {},
        source: { "url" => country.fetch("source"), "captured_on" => listed.fetch("reviewed_on") })
    end
  end

  # Every team a capture lists or that won a tournament, by ESPN team ID, with the name ESPN gives it.
  def espn_teams
    @espn_teams ||= begin
      teams = @captures.values.flat_map { it.fetch("teams") }.to_h { [ it.fetch("espn_id"), it.slice("display_name", "abbreviation", "url") ] }
      @champions.fetch("tournaments").filter_map { it["espn_final"] }.each do |final|
        id = canonical_espn(final.fetch("winner_espn_id"))
        teams[id] ||= { "display_name" => final.fetch("winner_name"), "abbreviation" => final.fetch("winner_abbreviation"), "url" => final.fetch("url") }
      end
      # Champions without an ESPN final still need their team when Wikipedia names a side already in the registry.
      unknown = teams.keys - @registry.fetch("teams").keys
      raise "ESPN teams missing from teams.json: #{unknown.map { [ it, teams[it]['display_name'] ] }.inspect}" if unknown.any?
      teams.sort_by { |id, _| id.to_i }.to_h
    end
  end

  def canonical_espn(id) = @registry.fetch("aliases", {})[id]&.fetch("team") || id

  def team_code(espn_id)
    id = canonical_espn(espn_id)
    "SOC-#{@member_segment}-TEAM-#{espn_teams.fetch(id) { raise "ESPN team #{espn_id} is not a known national team" }.fetch('abbreviation')}"
  end

  def as_of = @captures.values.map { it.fetch("as_of") }.max || @champions.fetch("as_of")

  def teams
    espn_teams.map do |id, team|
      aliases = [ id, *@registry.fetch("aliases", {}).select { |_, target| target.fetch("team") == id }.keys ].map { self.class.team_alias(it) }
      record("Team", team_code(id), { "territory" => team.fetch("display_name"), "abbreviation" => team.fetch("abbreviation") },
        { "league" => @league, "represented_country" => @registry.dig("teams", id, "country") },
        source: source(team.fetch("url"), as_of, "Name and FIFA code as ESPN gives them; the represented country is reviewed in #{@edition.fetch('sources')}/teams.json."),
        aliases: aliases)
    end
  end

  # A team's confederation: ESPN qualifying / host evidence for men; reviewed
  # teams.json confederation for women (ESPN only publishes UEFA women's WCQ lists).
  def memberships
    case @edition.fetch("membership_from")
    when "espn_evidence"
      capture = @captures.fetch(@seasons.last)
      evidence = capture.fetch("confederations").flat_map { |name, list| list.fetch("team_ids").map { [ it, name, list ] } } +
        capture.fetch("host_confederation_evidence").flat_map { |name, list| list.fetch("team_ids").map { [ it, name, list ] } }
      espn_teams.keys.map do |id|
        found = evidence.select { |team, _, _| team == id }.uniq { |_, name, _| name }
        raise "#{espn_teams.dig(id, 'display_name')} is in #{found.map { it[1] }.inspect} confederations" unless found.one?
        _, name, list = found.first
        code = team_code(id)
        record("Membership", "#{code}-MEMBERSHIP-#{@member_segment}", { "active" => true },
          { "team" => code, "league" => @league, "conference" => "SOC-#{@member_segment}-CONFERENCE-#{name}" },
          source: source(list.fetch("url"), capture.fetch("as_of"), "Listed among the teams of ESPN's #{list.fetch('competition')} (#{list.fetch('season')}), so a member of #{name}; no start or end date is asserted."))
      end
    when "reviewed"
      espn_teams.keys.map do |id|
        entry = @registry.fetch("teams").fetch(id)
        name = entry.fetch("confederation")
        code = team_code(id)
        note = entry["confederation_note"] || "Reviewed confederation for the women's national side; ESPN publishes women's World Cup qualifying team lists only for UEFA."
        record("Membership", "#{code}-MEMBERSHIP-#{@member_segment}", { "active" => true },
          { "team" => code, "league" => @league, "conference" => "SOC-#{@member_segment}-CONFERENCE-#{name}" },
          source: source(espn_teams.fetch(id).fetch("url"), as_of, note))
      end
    else
      raise "Unknown membership_from #{@edition['membership_from']}"
    end
  end

  # A Season for every tournament, its champion agreed by ESPN's final and Wikipedia's list of finals.
  def tournaments
    wikipedia = @champions.fetch("wikipedia")
    codes = espn_teams.to_h { |id, team| [ team.fetch("abbreviation"), id ] }.merge(@registry.fetch("wikipedia_codes", {}))
    years = @champions.fetch("tournaments").map { it.fetch("year") }
    year_records = years.map do |year|
      record("Year", "YEAR-#{year}", { "number" => year.to_i }, source: { "url" => wikipedia.fetch("url"), "captured_on" => @champions.fetch("as_of") })
    end
    year_records + @champions.fetch("tournaments").map do |tournament|
      year = tournament.fetch("year")
      listed = codes.fetch(tournament.fetch("wikipedia_winner")) { raise "#{year}: no team for Wikipedia's #{tournament['wikipedia_winner']}" }
      final = tournament["espn_final"]
      raise "#{year}: ESPN's final winner #{final['winner_abbreviation']} is not Wikipedia's #{tournament['wikipedia_winner']}" if final && canonical_espn(final.fetch("winner_espn_id")) != canonical_espn(listed)
      comments = []
      comments << "No final: Uruguay won the final round, decided by their 2–1 win over Brazil on 16 July 1950." if final.nil? && year.to_i == 1950
      comments << "ESPN has no match sheet for this final; the champion is Wikipedia's winner, verified against ESPN where a final exists for later tournaments." if final.nil? && year.to_i != 1950
      comments << "Won as West Germany (ESPN: Germany FR), whose record FIFA counts as Germany's." if final && final.fetch("winner_espn_id") != canonical_espn(final.fetch("winner_espn_id"))
      attributes = { "label" => year }
      attributes["comments"] = comments if comments.any?
      attributes.merge!(@tournament_dates.fetch(year, {})) if @tournament_dates
      note = final ? "Champion: winner of ESPN's final (event #{final.fetch('event_id')}, #{final.fetch('date')}), matching Wikipedia's list of finals (revision #{wikipedia.fetch('revision')})." :
        "Champion from Wikipedia's list of finals (revision #{wikipedia.fetch('revision')}); ESPN lists no final for this tournament."
      record("Season", "SOC-#{@competition_segment}-SEASON_#{year}", attributes,
        { "league" => @competition, "year" => "YEAR-#{year}", "champion" => team_code(listed) },
        source: source(final ? final.fetch("url") : tournament.fetch("espn_season_url"), @champions.fetch("as_of"), note))
    end
  end

  def tournament_dates(dates) = (@tournament_dates ||= {}).merge!(dates)

  class SeasonBuild
    def initialize(builder, season)
      @builder, @season = builder, season
      @capture = builder.captures.fetch(season)
      @config = builder.edition.fetch("seasons").fetch(season)
      @dir = File.join(builder.sources, season)
      bindings = File.join(@dir, "identity_bindings.json")
      raise "#{bindings} is missing; run --bind and review it" unless File.file?(bindings)
      @bindings = WorldCupBuilder.read(bindings).fetch("bindings")
      @code = "SOC-#{builder.competition_segment}-SEASON_#{season}"
      @as_of = @capture.fetch("as_of")
      @meaning = @capture.fetch("meaning")
      kickoffs = matches.map { it.fetch("kickoff")[0, 10] }.sort
      builder.tournament_dates(season => { "start_date" => kickoffs.first, "end_date" => kickoffs.last })
    end

    def matches = @capture.fetch("matches")
    def listing_differences = @listing_differences ||= WorldCupBuilder.read(File.join(@dir, "listing_differences.json")).fetch("differences")
    def source(url, note = nil) = @builder.source(url, @as_of, note)
    def player_code(id) = @bindings.fetch(id) { raise "ESPN athlete #{id} has no binding; run --bind" }.fetch("code")

    def records
      expected = @config.fetch("match_count")
      raise "#{matches.size} matches in #{@season}, expected #{expected}" unless matches.size == expected
      unfinished = matches.reject { %w[STATUS_FULL_TIME STATUS_FINAL_AET STATUS_FINAL_PEN].include?(it.fetch("status")) }
      raise "Unfinished matches: #{unfinished.map { it.slice('id', 'status') }}" if unfinished.any?
      squads = @capture.fetch("teams").to_h { |team| [ team.fetch("espn_id"), squad(team.fetch("espn_id")) ] }
      size = @config.fetch("squad_size")
      @builder.report[@season] = { "teams" => squads.size, "matches" => matches.size, "squad_sizes" => squads.values.map(&:size).tally.sort.to_h,
        "squad_check" => "Every team's match sheets name #{size} players and equal its ESPN #{@season} roster listing, apart from the reviewed differences",
        "listing_differences" => listing_differences.size }
      squads.flat_map { |id, players| campaign(id, players) } + players
    end

    def squad(id)
      lines = matches.flat_map { |match| (match.fetch("squads")[id] || []).map { [ match, it ] } }
      by_player = lines.group_by { |_, line| line.fetch("id") }
      listed = @capture.dig("team_rosters", id, "athlete_ids")
      sheets = by_player.keys.sort_by(&:to_i)
      size = @config.fetch("squad_size")
      raise "#{id}: match sheets name #{sheets.size} players, expected #{size}" unless sheets.size == size
      found = { "match_sheets_only" => sheets - listed, "listing_only" => listed - sheets }
      expected = listing_differences.fetch(id, { "match_sheets_only" => [], "listing_only" => [] })
      raise "#{id}: match sheets and ESPN's roster listing differ by #{found}, reviewed #{expected}" unless found == expected
      by_player.sort_by { |player, _| player.to_i }.to_h
    end

    def campaign(id, squad)
      team = @builder.team_code(id)
      abbreviation = team.split("-").last
      campaign = "#{@code}-TEAM-#{abbreviation}"
      played = matches.select { |match| match.fetch("squads").key?(id) }
      record = { "played" => played.size, "wins" => 0, "draws" => 0, "losses" => 0, "goals_for" => 0, "goals_against" => 0 }
      played.each do |match|
        ours, theirs = match.fetch("competitors").partition { it.fetch("id") == id }.map(&:first)
        record["goals_for"] += ours.fetch("score").to_i
        record["goals_against"] += theirs.fetch("score").to_i
        if match.fetch("status") == "STATUS_FINAL_PEN"
          record["draws"] += 1
          key = ours["winner"] ? "shootout_wins" : "shootout_losses"
          record[key] = record.fetch(key, 0) + 1
        elsif ours.fetch("score") == theirs.fetch("score")
          record["draws"] += 1
        else
          record[ours.fetch("score").to_i > theirs.fetch("score").to_i ? "wins" : "losses"] += 1
        end
      end
      stage = played.map { it.fetch("stage").split(", ").last }.max_by { STAGES.index(it) or raise "Unknown stage #{it}" }
      details = record.merge("last_stage" => stage)
      name = @capture.fetch("teams").find { it.fetch("espn_id") == id }.fetch("display_name")
      team_url = "#{SITE}/#{@builder.slug}/teams/#{id}"
      roster = "#{campaign}-ROSTER-SQUAD"
      roster_source = source(@capture.dig("team_rosters", id, "url"), @meaning)
      [ record("Campaign", campaign, { "display_name" => name, "abbreviation" => abbreviation, "details" => details },
          { "team" => team, "season" => @code }, source: source(team_url, "Results from ESPN's match summaries; a penalty shoot-out counts as a draw.")),
        record("Roster", roster, { "kind" => "tournament_squad", "coverage" => "complete", "details" => { "meaning" => @meaning } },
          { "campaign" => campaign }, source: roster_source) ] +
        squad.flat_map do |player, lines|
          code = player_code(player)
          jerseys = lines.filter_map { |_, line| line["jersey"] }.uniq
          raise "#{abbreviation} #{player} wore #{jerseys}" if jerseys.size > 1
          entered = lines.select { |_, line| line.fetch("starter") || line.fetch("subbed_in") }
          details = { "provider" => "espn", "source_id" => player,
            "positions" => entered.filter_map { |_, line| line["position"] }.reject { it == "SUB" }.uniq.sort,
            "appearances" => entered.size, "starts" => entered.count { |_, line| line.fetch("starter") } }.reject { |_, value| value == [] }
          attributes = { "details" => details }
          attributes["jersey_number"] = jerseys.first if jerseys.any?
          [ record("Activation", "#{campaign}-PLAYER-#{code.split('-PLAYER-').last}", {}, { "player" => code, "campaign" => campaign }, source: roster_source),
            record("RosterEntry", "#{roster}-PLAYER_#{player}", attributes, { "roster" => roster, "player" => code }, source: roster_source) ]
        end
    end

    def record(...) = @builder.record(...)

    def players
      by_id = @capture.fetch("players").to_h { [ it.fetch("source_id"), it ] }
      raise "Bindings and capture list different players" unless by_id.keys.sort == @bindings.keys.sort
      reviewed = @bindings.reject { |_, binding| %w[new existing_espn_id].include?(binding.fetch("basis")) }.sort_by { |id, _| id.to_i }.map do |id, binding|
        record("Player", binding.fetch("code"), {}, {}, source: source(binding.fetch("url"), binding.fetch("reason")),
          aliases: [ WorldCupBuilder.player_alias(id) ])
      end
      reviewed + @bindings.select { |_, binding| binding.fetch("basis") == "new" }.sort_by { |id, _| id.to_i }.map do |id, binding|
        player = by_id.fetch(id)
        attributes = { "first_name" => (player["first_name"] || player.fetch("display_name")).strip, "last_name" => player["last_name"].to_s.strip }
        attributes["birthdate"] = player["birthdate"] if player["birthdate"]
        record("Player", binding.fetch("code"), attributes, { "sport" => SPORT },
          source: source(player.fetch("listing_url")),
          aliases: [ WorldCupBuilder.player_alias(id) ])
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  option = ->(flag) { ARGV.index(flag)&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) } }
  check = ARGV.delete("--check")
  bind = ARGV.delete("--bind")
  season = option.("--season")
  league = option.("--league") || WorldCupEdition.default_slug
  abort "Usage: ruby scripts/build_world_cup.rb [--league fifa.world|fifa.wwc] [--bind --season YEAR] [--check]" unless ARGV.empty? && !(bind && check) && (!bind || season)
  builder = WorldCupBuilder.new(edition: WorldCupEdition.fetch(league), check: check)
  bind ? builder.bind(season) : builder.run
end
