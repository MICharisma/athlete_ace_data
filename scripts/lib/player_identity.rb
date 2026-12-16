require "json"
require "set"
require_relative "seed_catalog"

# Shared provider player catalog lookup and reviewed binding generator used
# across league builders (--bind). Matches existing provider aliases first, then
# reviewed overrides or deterministic namesake rules without matching by name
# alone.
module PlayerIdentity
  class Catalog
    attr_reader :known, :players_by_code, :by_provider_id, :unbound_by_name, :by_name, :sport_player_suffixes

    def self.load(library: SeedCatalog::LIBRARY, sport:, alias_prefix:, name_key: nil)
      new(rows: SeedCatalog.load_library(library: library), sport: sport, alias_prefix: alias_prefix, name_key: name_key)
    end

    def initialize(rows:, sport:, alias_prefix:, name_key: nil)
      name_key_fn = name_key || ->(attrs) { SeedCatalog.name_key(attrs["first_name"], attrs["last_name"]) }
      @known = SeedCatalog.known_codes(rows)
      player_rows = rows.select { |row| row.type == "Player" && (row.references["sport"] || row.scope["sport"]) == sport }

      @players_by_code = player_rows.group_by(&:code).transform_values do |group|
        group.reduce({}) { |merged, row| merged.merge(row.attributes) }
      end
      @by_provider_id = {}
      player_rows.each do |row|
        row.aliases.each do |alias_code|
          if (match = alias_prefix.match(alias_code))
            @by_provider_id[match[1]] ||= row.code
          end
        end
      end
      @unbound_by_name = player_rows
        .select { |row| row.aliases.none? { |alias_code| alias_prefix.match?(alias_code) } }
        .group_by { |row| name_key_fn.call(row.attributes) }
      @by_name = @players_by_code.keys.group_by { |code| name_key_fn.call(@players_by_code.fetch(code)) }
      @sport_player_suffixes = @players_by_code.keys
        .select { |code| code.include?("-PLAYER-") }
        .map { |code| code.split("-PLAYER-").last }
        .to_set
    end

    def register_provider_binding(source_id, code)
      @by_provider_id[source_id.to_s] ||= code
    end

    def claimed_codes
      @by_provider_id.invert
    end
  end

  class Binder
    def initialize(
      catalog:,
      prefix:,
      source_suffix:,
      existing_basis:,
      overrides: {},
      overrides_path: nil,
      override_keys: %w[code basis reason],
      allow_new_override: false,
      validate_override_in_catalog: false,
      check_unbound_namesakes: :none,
      cross_league_homonyms: false,
      disambiguate_all_colliding_new: false,
      name_key: nil,
      token: nil,
      unresolved_error: nil
    )
      @catalog = catalog
      @prefix = prefix
      @source_suffix = source_suffix
      @existing_basis = existing_basis
      @overrides = overrides || {}
      @overrides_path = overrides_path
      @override_keys = override_keys
      @allow_new_override = allow_new_override
      @validate_override_in_catalog = validate_override_in_catalog
      @check_unbound_namesakes = check_unbound_namesakes
      @cross_league_homonyms = cross_league_homonyms
      @disambiguate_all_colliding_new = disambiguate_all_colliding_new
      @name_key = name_key || ->(player) { SeedCatalog.name_key(player["first_name"], player["last_name"]) }
      @token = token || ->(value) { SeedCatalog.token(value) }
      @unresolved_error = unresolved_error
    end

    def bind(players)
      claimed_new = {}
      claimed_existing = @catalog.claimed_codes
      unresolved = []
      bindings = {}

      players.each do |player|
        id = player.fetch("source_id").to_s
        if @catalog.by_provider_id.key?(id)
          bindings[id] = { "code" => @catalog.by_provider_id.fetch(id), "basis" => @existing_basis }
          next
        end

        if @overrides.key?(id)
          bindings[id] = resolve_override(id, player)
          next
        end

        prev_unresolved = unresolved.size
        if (matched = resolve_by_namesake_rule(id, player, claimed_existing, unresolved))
          bindings[id] = matched
          next
        end

        next if unresolved.size > prev_unresolved

        bindings[id] = allocate_new(id, player, claimed_new)
      end

      raise unresolved_message(unresolved) if unresolved.any?

      if @disambiguate_all_colliding_new
        fresh = bindings.select { |_, row| row.fetch("basis") == "new" }
        fresh.group_by { |_, row| row.fetch("code") }.each do |code, rows|
          next unless rows.size > 1 || @catalog.players_by_code.key?(code) || @catalog.known.key?(code)

          rows.each { |id, row| row["code"] = "#{code}#{@source_suffix.call(id)}" }
        end
      end

      bindings.sort_by { |id, _| id.to_i }.to_h
    end

    def write_bindings(path:, season:, rule:, players:)
      raise "#{path} exists; bindings are reviewed once. Delete it to rebind." if File.file?(path)

      bindings = bind(players)
      document = { "season" => season, "rule" => rule, "bindings" => bindings }
      File.write(path, JSON.pretty_generate(document) + "\n")
      { season: season, bindings: bindings.size }.merge(bindings.values.map { it.fetch("basis") }.tally.sort.to_h)
    end

    private

    def default_code(player)
      "#{@prefix}#{[ player['last_name'], player['first_name'] ].map { @token.call(it) }.reject(&:empty?).join('_')}"
    end

    def resolve_override(id, player)
      override = @overrides.fetch(id)
      code = override.fetch("code")
      return { "code" => default_code(player), "basis" => "new" } if @allow_new_override && code == "new"

      if @validate_override_in_catalog && !@catalog.players_by_code.key?(code)
        raise "Override for #{id} names #{code}, which isn't a catalog player"
      end

      result = override.slice(*@override_keys)
      result["basis"] ||= "reviewed_override"
      result
    end

    def resolve_by_namesake_rule(id, player, claimed_existing, unresolved)
      key = @name_key.call(player)
      case @check_unbound_namesakes
      when :none
        nil
      when :stop
        namesakes = @catalog.unbound_by_name.fetch(key, [])
        if namesakes.any?
          unresolved << {
            "espn_id" => id,
            "name" => player.fetch("display_name"),
            "birthdate" => player["birthdate"],
            "catalog" => namesakes.map(&:code)
          }
        end
        nil
      when :birthdate
        candidates = @catalog.by_name.fetch(key, []).reject { |code| claimed_existing.key?(code) }
        return nil if candidates.empty?

        if candidates.size > 1
          unresolved << player.slice("source_id", "first_name", "last_name", "birthdate")
          return false
        end

        known_dob = @catalog.players_by_code.fetch(candidates.first)["birthdate"]
        if known_dob && player["birthdate"]
          return { "code" => candidates.first, "basis" => "existing_name_and_birthdate" } if known_dob == player["birthdate"]

          nil # Differing birthdate means a namesake: creates a new Player and suffixes on collision.
        else
          unresolved << player.slice("source_id", "first_name", "last_name", "birthdate")
          false
        end
      else
        raise ArgumentError, "Unknown namesake policy #{@check_unbound_namesakes.inspect}"
      end
    end

    def allocate_new(id, player, claimed_new)
      code = default_code(player)
      unless @disambiguate_all_colliding_new
        suffix = code.split("-PLAYER-").last
        collision = @catalog.known.key?(code) ||
          claimed_new.key?(code) ||
          (@cross_league_homonyms && @catalog.sport_player_suffixes.include?(suffix))
        code += @source_suffix.call(id) if collision
        claimed_new[code] = id
      end
      { "code" => code, "basis" => "new" }
    end

    def unresolved_message(unresolved)
      return @unresolved_error.call(unresolved) if @unresolved_error

      location = @overrides_path || "identity_overrides.json"
      "Same-named catalog players need review in #{location}:\n#{JSON.pretty_generate(unresolved)}"
    end
  end
end
