require "json"
require_relative "../../../../lib/micharisma_seeders/lib/micharisma_seeders"
require_relative "lib/seed_catalog"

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

  def self.token(value)
    value.to_s.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").upcase.gsub(/[^A-Z0-9]+/, "_").gsub(/\A_|_\z/, "")
  end

  def self.name_code(player) = "HCK-NHL-PLAYER-#{token(player.fetch('last_name'))}_#{token(player.fetch('first_name'))}"
  def self.alias_code(source_id) = "HCK-NHL-PLAYER_#{source_id}"

  # An Activation code defined by another batch is reused: each observation
  # code belongs to one file (CONTRIBUTING.md, "Library layout").
  def existing_activation_codes
    registry = MICharismaSeeders::SequenceRegistry.read(File.join(ROOT, "yaml/entity_sequences.yaml"))
    reader = MICharismaSeeders::Reader.new(registry: registry)
    Dir.glob(File.join(ROOT, "yaml/**/*.{yaml,yml,json}"))
      .reject { |path| path.end_with?("entity_sequences.yaml") || path.start_with?("#{OUTPUT}/") }
      .flat_map { |path| reader.read(path) }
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
    def initialize
      registry = MICharismaSeeders::SequenceRegistry.read(File.join(ROOT, "yaml/entity_sequences.yaml"))
      reader = MICharismaSeeders::Reader.new(registry: registry)
      players = Dir.glob(File.join(ROOT, "yaml/**/*.{yaml,yml,json}")).reject { it.end_with?("entity_sequences.yaml") }
        .flat_map { reader.read(it) }.select { it.type == "Player" && (it.references["sport"] || it.scope["sport"]) == SPORT }
      @players = players.group_by(&:code).transform_values { |rows| rows.reduce({}) { |merged, row| merged.merge(row.attributes) } }
      @bound = {} # NHL ID => code
      players.each { |row| row.aliases.grep(/\AHCK-NHL-PLAYER_(\d+)\z/) { @bound[$1] = row.code } }
      report = JSON.parse(File.read(File.join(ROOT, "sources/coverage_2026/report.json"), encoding: "UTF-8"))
      report.fetch("identity_bindings").select { it.fetch("provider") == "nhl" }.each { @bound[it.fetch("source_id")] ||= it.fetch("code") }
      # The 2025 capture kept NHL IDs as source keys on players it coded by name (as scripts/build_2026.rb reads them).
      legacy = JSON.parse(File.read(File.join(ROOT, "sources/coverage_2025.json"), encoding: "UTF-8"))
      legacy.fetch("teams").select { it.fetch("league") == "NHL" }.flat_map { it.fetch("players") }.each do |player|
        base = NhlRosterBuilder.name_code(player)
        code = [ "#{base}_SOURCE_#{player.fetch('source_key')}", base ].find { @players.key?(it) }
        @bound[player.fetch("source_key")] ||= code if code
      end
      overrides_path = File.join(SOURCES, "identity_overrides.json")
      @overrides = File.file?(overrides_path) ? JSON.parse(File.read(overrides_path, encoding: "UTF-8")).fetch("overrides") : {}
      @claimed = @bound.invert
      @by_name = @players.keys.group_by { |code| name_key(@players.fetch(code)) }
    end

    def name_key(attributes) = "#{NhlRosterBuilder.token(attributes['last_name'])}_#{NhlRosterBuilder.token(attributes['first_name'])}"

    def bind(season)
      path = File.join(SOURCES, season, "identity_bindings.json")
      raise "#{path} exists; bindings are reviewed once. Delete it to rebind." if File.file?(path)
      capture = JSON.parse(File.read(File.join(SOURCES, season, "season.json"), encoding: "UTF-8"))
      players = capture.fetch("teams").flat_map { it.fetch("players") }.uniq { it.fetch("source_id") }
      bindings = {}
      review = []
      players.each do |player|
        id = player.fetch("source_id")
        bindings[id] = binding(player) || (review << player.slice("source_id", "first_name", "last_name", "birthdate") && nil)
      end
      raise "Bind these by hand in sources/nhl_rosters/identity_overrides.json (NHL ID => code or \"new\"):\n#{JSON.pretty_generate(review)}" if review.any?

      # New players who would share a code are told apart by NHL ID.
      fresh = bindings.select { |_, row| row.fetch("basis") == "new" }
      fresh.group_by { |_, row| row.fetch("code") }.each do |code, rows|
        next unless rows.size > 1 || @players.key?(code)
        rows.each { |id, row| row["code"] = "#{code}_SOURCE_#{id}" }
      end
      document = { "season" => season, "rule" => "An NHL ID binds to the catalog player already carrying it (alias or the 2026 coverage bindings), then to a reviewed override, then to the one unbound catalog player with the same name and birthdate. Otherwise it is a new player; a new player whose name is taken is coded with _SOURCE_{NHL ID}. Any other case stops for review.",
        "bindings" => bindings.sort_by { |id, _| id.to_i }.to_h }
      File.write(path, JSON.pretty_generate(document) + "\n")
      puts({ season: season, bindings: bindings.size }.merge(bindings.values.map { it.fetch("basis") }.tally.sort.to_h).to_json)
    end

    def binding(player)
      id = player.fetch("source_id")
      return { "code" => @bound.fetch(id), "basis" => "existing_nhl_id" } if @bound.key?(id)
      if @overrides.key?(id)
        code = @overrides.fetch(id).fetch("code")
        return { "code" => NhlRosterBuilder.name_code(player), "basis" => "new" } if code == "new"
        raise "Override for #{id} names #{code}, which isn't a catalog hockey player" unless @players.key?(code)
        return { "code" => code, "basis" => "reviewed_override" }
      end
      candidates = @by_name.fetch(name_key(player), []).reject { @claimed.key?(it) }
      return { "code" => NhlRosterBuilder.name_code(player), "basis" => "new" } if candidates.empty?
      return nil if candidates.size > 1
      known = @players.fetch(candidates.first)["birthdate"]
      return nil unless known && player["birthdate"]
      return { "code" => candidates.first, "basis" => "existing_name_and_birthdate" } if known == player["birthdate"]
      { "code" => NhlRosterBuilder.name_code(player), "basis" => "new" } # A namesake; the code gets _SOURCE_ above.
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
