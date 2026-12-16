require "json"
require_relative "lib/seeders"
require_relative "lib/seed_catalog"
require_relative "lib/player_identity"

# Builds past NHL seasons' appearance rosters from sources/nhl_rosters, one
# batch per season: a Roster for each club's Campaign (its season appearance
# union), a RosterEntry and an Activation per player, and Player records for
# players new to the catalog.
#
# Identity is decided once per season by --bind, which writes
# sources/nhl_rosters/{season}/identity_bindings.json from the catalog's NHL
# ID aliases, the 2026 coverage bindings and reviewed overrides, and stops on
# any name it can't bind with certainty. The build reads only that file, so
# its output doesn't depend on the catalog it writes to.
#
#   ruby scripts/build_nhl_rosters.rb --bind [--seasons 2015]   # once per new season, then review the file
#   ruby scripts/build_nhl_rosters.rb [--seasons 2015] [--check]
class NhlRosterBuilder
  ROOT = File.expand_path("..", __dir__)
  SOURCES = File.join(ROOT, "sources/nhl_rosters")
  OUTPUT = File.join(ROOT, "yaml/nhl_rosters")
  SPORT = "SPORT-HCK".freeze

  def initialize(seasons: nil, check: false)
    @check = check
    captured = Dir.glob(File.join(SOURCES, "*/season.json")).map { File.basename(File.dirname(it)) }.sort
    @seasons = seasons || captured
    missing = @seasons - captured
    raise "Seasons not captured: #{missing.join(', ')}" if missing.any?
    @existing_activations = existing_activation_codes
  end

  def self.token(value) = SeedCatalog.token(value, transliterate: false)

  def self.name_code(player) = "HCK-NHL-PLAYER-#{token(player.fetch('last_name'))}_#{token(player.fetch('first_name'))}"
  def self.alias_code(source_id) = "HCK-NHL-PLAYER_#{source_id}"

  # An Activation code defined by another batch is reused: each observation
  # code belongs to one file (CONTRIBUTING.md, "Library layout").
  def existing_activation_codes
    SeedCatalog.load_library(exclude: ->(path) { path.start_with?("#{OUTPUT}/") })
      .filter_map { |record| record.code if record.type == "Activation" }
      .to_h { |code| [ code, true ] }
  end

  def bind
    binder = Binder.new
    @seasons.each { binder.bind(it) }
  end

  def run
    @seasons.each { SeasonBuild.new(it, check: @check, existing_activations: @existing_activations).run }
  end

  # Proposes each season's provider bindings from what the catalog already knows.
  class Binder
    RULE = "An NHL ID binds to the catalog player already carrying it (alias or the 2026 coverage bindings), then to a reviewed override, then to the one unbound catalog player with the same name and birthdate. Otherwise it is a new player; a new player whose name is taken is coded with _SOURCE_{NHL ID}. Any other case stops for review.".freeze

    def initialize
      name_key_fn = ->(attributes) { SeedCatalog.name_key(attributes["last_name"], attributes["first_name"], separator: "_", transliterate: false) }
      @catalog = PlayerIdentity::Catalog.load(sport: SPORT, alias_prefix: /\AHCK-NHL-PLAYER_(\d+)\z/, name_key: name_key_fn)
      report = JSON.parse(File.read(File.join(ROOT, "sources/coverage_2026/report.json"), encoding: "UTF-8"))
      report.fetch("identity_bindings").select { it.fetch("provider") == "nhl" }.each { @catalog.register_provider_binding(it.fetch("source_id"), it.fetch("code")) }
      # The 2025 capture kept NHL IDs as source keys on players it coded by name (as scripts/build_2026.rb reads them).
      legacy = JSON.parse(File.read(File.join(ROOT, "sources/coverage_2025.json"), encoding: "UTF-8"))
      legacy.fetch("teams").select { it.fetch("league") == "NHL" }.flat_map { it.fetch("players") }.each do |player|
        base = NhlRosterBuilder.name_code(player)
        code = [ "#{base}_SOURCE_#{player.fetch('source_key')}", base ].find { @catalog.players_by_code.key?(it) }
        @catalog.register_provider_binding(player.fetch("source_key"), code) if code
      end
      overrides_path = File.join(SOURCES, "identity_overrides.json")
      overrides = File.file?(overrides_path) ? JSON.parse(File.read(overrides_path, encoding: "UTF-8")).fetch("overrides") : {}
      @binder = PlayerIdentity::Binder.new(
        catalog: @catalog,
        prefix: "HCK-NHL-PLAYER-",
        source_suffix: ->(id) { "_SOURCE_#{id}" },
        existing_basis: "existing_nhl_id",
        overrides: overrides,
        overrides_path: overrides_path,
        override_keys: %w[code],
        allow_new_override: true,
        validate_override_in_catalog: true,
        check_unbound_namesakes: :birthdate,
        disambiguate_all_colliding_new: true,
        name_key: name_key_fn,
        token: ->(value) { NhlRosterBuilder.token(value) },
        unresolved_error: ->(review) { "Bind these by hand in sources/nhl_rosters/identity_overrides.json (NHL ID => code or \"new\"):\n#{JSON.pretty_generate(review)}" }
      )
    end

    def bind(season)
      capture = JSON.parse(File.read(File.join(SOURCES, season, "season.json"), encoding: "UTF-8"))
      players = capture.fetch("teams").flat_map { it.fetch("players") }.uniq { it.fetch("source_id") }
      summary = @binder.write_bindings(path: File.join(SOURCES, season, "identity_bindings.json"), season: season, rule: RULE, players: players)
      puts summary.to_json
    end
  end

  class SeasonBuild
    def initialize(season, check:, existing_activations: {})
      @label = season
      @capture = JSON.parse(File.read(File.join(SOURCES, season, "season.json"), encoding: "UTF-8"))
      raise "#{season}/season.json is season #{@capture.fetch('season')}" unless @capture.fetch("season") == season
      path = File.join(SOURCES, season, "identity_bindings.json")
      raise "#{path} is missing; run --bind and review it" unless File.file?(path)
      @bindings = JSON.parse(File.read(path, encoding: "UTF-8")).fetch("bindings")
      @check = check
      @existing_activations = existing_activations
      @writer = SeedCatalog::Writer.new(check: check)
      @season = "HCK-NHL-SEASON_#{season}"
      @note = @capture.fetch("meaning")
    end

    def record(type, code, attributes = {}, references = {}, source: nil, aliases: nil)
      row = { "type" => type, "code" => code, "attributes" => attributes, "references" => references }
      row["aliases"] = aliases if aliases
      row["source"] = source if source
      row
    end

    def player_code(id) = @bindings.fetch(id) { raise "NHL ID #{id} has no binding; run --bind" }.fetch("code")

    # Activation codes use the HCK-NHL-PLAYER- suffix when present. Legacy debut
    # codes such as HCK-NHL-CHI-2010-LEDDY_NICK keep only the trailing name token
    # so they match reviewed samples (…-PLAYER-LEDDY_NICK).
    def activation_token(code)
      stripped = code.delete_prefix("HCK-NHL-PLAYER-")
      stripped == code ? code.split("-").last : stripped
    end

    def run
      records = []
      players = {}
      @reused_activations = 0
      @capture.fetch("teams").each do |team|
        campaign = "#{@season}-TEAM-#{team.fetch('abbreviation')}"
        roster = "#{campaign}-ROSTER-APPEARANCES"
        source = { "url" => team.fetch("url"), "captured_on" => @capture.fetch("as_of"), "note" => @note }
        records << record("Roster", roster, { "kind" => "season_appearance_union", "coverage" => "complete", "details" => { "meaning" => @note } },
          { "campaign" => campaign }, source: source)
        team.fetch("players").each do |player|
          id = player.fetch("source_id")
          code = player_code(id)
          players[id] ||= [ player, source ]
          activation = "#{campaign}-PLAYER-#{activation_token(code)}"
          if @existing_activations.key?(activation)
            @reused_activations += 1
          else
            records << record("Activation", activation, {}, { "player" => code, "campaign" => campaign }, source: source)
          end
          details = { "provider" => "nhl", "source_id" => id, "position_code" => player["position_code"],
            "regular_season_games" => player["regular_season_games"], "playoff_games" => player["playoff_games"] }.compact
          records << record("RosterEntry", "#{roster}-PLAYER_#{id}", { "details" => details }, { "roster" => roster, "player" => code }, source: source)
        end
      end
      # New players are defined here; known ones gain their NHL ID alias.
      players.sort_by { |id, _| id.to_i }.each do |id, (player, source)|
        binding = @bindings.fetch(id)
        alias_code = NhlRosterBuilder.alias_code(id)
        if binding.fetch("basis") == "new"
          attributes = player.slice("first_name", "last_name", "birthdate")
          attributes["photo_urls"] = [ player.fetch("photo_url") ] if player["photo_url"]
          records << record("Player", binding.fetch("code"), attributes, { "sport" => SPORT }, source: source, aliases: [ alias_code ])
        else
          records << record("Player", binding.fetch("code"), {}, {}, aliases: [ alias_code ])
        end
      end
      document = { "format" => "micharisma-seeds/v1", "namespace" => "MIC", "catalog" => "ALA",
        "source" => { "url" => "https://api-web.nhle.com/v1/roster-season", "captured_on" => @capture.fetch("as_of"), "note" => @note }, "records" => records }
      @writer.write_batch(File.join(OUTPUT, @label, "rosters.yaml"), document)
      @writer.finish(codes_path: File.join(SOURCES, @label, "catalog_codes.json"))
      report = { "as_of" => @capture.fetch("as_of"), "clubs" => @capture.fetch("teams").size,
        "records" => records.group_by { it.fetch("type") }.transform_values(&:size),
        "reused_activations" => @reused_activations,
        "bindings" => @bindings.values.map { it.fetch("basis") }.tally.sort.to_h }
      text = JSON.pretty_generate(report) + "\n"
      path = File.join(SOURCES, @label, "report.json")
      if @check
        raise "Generated report differs: #{path}" unless File.file?(path) && File.read(path, encoding: "UTF-8") == text
      else
        File.write(path, text)
      end
      puts({ season: @label }.merge(report.slice("records", "bindings")).to_json)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  check = ARGV.delete("--check")
  bind = ARGV.delete("--bind")
  seasons = ARGV.index("--seasons")&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) }.to_s.split(",").flat_map do |part|
    first, last = part.split("-").map(&:to_i)
    (first..(last || first)).reject { it == 2004 }.map { "#{it}_#{it + 1}" }
  end
  abort "Usage: ruby scripts/build_nhl_rosters.rb [--bind] [--seasons 2015,2016-2018] [--check]" unless ARGV.empty? && !(bind && check)
  builder = NhlRosterBuilder.new(seasons: seasons.empty? ? nil : seasons, check: check)
  bind ? builder.bind : builder.run
end
