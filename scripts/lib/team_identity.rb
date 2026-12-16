require "json"
require_relative "seed_catalog"

# Resolves provider team IDs against a season so generators across leagues handle
# reused IDs, renames, and defunct teams uniformly. Bounded rules select a Team
# for an era without marking the reused provider ID safe as a global alias.
module TeamIdentity
  class Error < StandardError; end
  class InvalidRule < Error; end
  class AmbiguousMatch < Error; end

  module_function

  def season_year(season)
    return season if season.is_a?(Integer)

    case season.to_s
    when /\A(\d{4})(?:_\d{4})?\z/, /-SEASON_(\d{4})(?:_\d{4})?\z/
      $1.to_i
    else
      raise ArgumentError, "Cannot parse season year from #{season.inspect}"
    end
  end

  def validate_team_code!(code)
    raise InvalidRule, "Invalid Team code #{code.inspect}" unless code.is_a?(String) && !code.empty?

    SeedCatalog.canonical_path("Team", code)
  rescue SeedCatalog::Unplaced => e
    raise InvalidRule, "Invalid Team code #{code.inspect}: #{e.message}"
  end

  Rule = Data.define(:source_id, :team_code, :provider, :league, :from, :through, :details) do
    def bounded?
      !from.nil? || !through.nil?
    end

    def covers?(year)
      (from.nil? || year >= from) && (through.nil? || year <= through)
    end

    def matches?(source_id:, year:, provider: nil, league: nil)
      self.source_id == source_id.to_s &&
        (provider.nil? || self.provider.nil? || self.provider == provider.to_s) &&
        (league.nil? || self.league.nil? || self.league == league.to_s) &&
        covers?(year)
    end
  end

  class Resolver
    attr_reader :rules

    def self.from_overrides(overrides, default_provider: nil, default_league: nil, league_map: nil)
      rules = overrides.map do |entry|
        raw_league = entry["league"] || default_league
        league = raw_league && league_map ? league_map.call(raw_league) : raw_league
        Rule.new(
          source_id: entry.fetch("source_id").to_s,
          team_code: entry["team_code"] || entry.fetch("team"),
          provider: (entry["provider"] || default_provider)&.to_s,
          league: league&.to_s,
          from: entry["from"],
          through: entry["through"],
          details: entry
        )
      end
      new(rules)
    end

    def self.load_overrides(path = File.join(SeedCatalog::ROOT, "sources/team_identity_overrides.json"), **options)
      return new unless File.file?(path)

      from_overrides(JSON.parse(File.read(path, encoding: "UTF-8")).fetch("overrides"), **options)
    end

    def self.from_wnba_teams(teams_hash, league: "BKT-LEAGUE-WNBA", provider: "espn")
      rules = []
      teams_hash.each do |espn_id, entry|
        default_code = entry["team_code"] || "BKT-WNBA-TEAM-#{entry.fetch('code')}"
        wnba_id = entry["wnba_team_id"]
        rules << Rule.new(source_id: espn_id.to_s, team_code: default_code, provider: provider, league: league, from: nil, through: nil, details: entry)
        if wnba_id
          rules << Rule.new(source_id: wnba_id.to_s, team_code: default_code, provider: "wnba", league: league, from: nil, through: nil, details: entry)
        end

        entry.fetch("seasons", {}).each do |season_label, override|
          year = TeamIdentity.season_year(season_label)
          merged = entry.merge(override)
          override_code = override["team_code"] || default_code
          rules << Rule.new(source_id: espn_id.to_s, team_code: override_code, provider: provider, league: league, from: year, through: year, details: merged)
          if merged["wnba_team_id"]
            rules << Rule.new(source_id: merged["wnba_team_id"].to_s, team_code: override_code, provider: "wnba", league: league, from: year, through: year, details: merged)
          end
        end

        entry.fetch("eras", []).each do |era|
          merged = entry.merge(era)
          era_code = era["team_code"] || default_code
          era_provider = era.fetch("provider", provider).to_s
          era_source_id = (era["source_id"] || (era_provider == "wnba" ? merged["wnba_team_id"] : espn_id)).to_s
          rules << Rule.new(source_id: era_source_id, team_code: era_code, provider: era_provider, league: league, from: era["from"], through: era["through"], details: merged)
        end
      end
      new(rules)
    end

    def self.from_constructor_teams(doc, league: "MOT-LEAGUE-F1", provider: "jolpica")
      rules = doc.fetch("teams").flat_map do |team_code, entry|
        entry.fetch("members").map do |member|
          Rule.new(
            source_id: member.fetch("constructor_id").to_s,
            team_code: team_code,
            provider: provider,
            league: league,
            from: member["from"],
            through: member["through"],
            details: entry
          )
        end
      end
      new(rules)
    end

    def initialize(rules = [])
      @rules = rules.dup.freeze
      validate_rules!
    end

    def merge(other)
      self.class.new(@rules + other.rules)
    end

    def resolve(source_id, season:, provider: nil, league: nil)
      year = TeamIdentity.season_year(season)
      matched = @rules.select { |rule| rule.matches?(source_id: source_id, year: year, provider: provider, league: league) }
      bounded = matched.select(&:bounded?)
      chosen = bounded.any? ? bounded : matched
      raise AmbiguousMatch, "Multiple team identity rules match #{[ provider, league, source_id, year ].inspect}" if chosen.size > 1

      chosen.first
    end

    def team_code(source_id, season:, provider: nil, league: nil)
      resolve(source_id, season: season, provider: provider, league: league)&.team_code
    end

    def reused_source_id?(source_id, provider: nil, league: nil)
      matched = matching_scope(source_id: source_id, provider: provider, league: league)
      matched.any?(&:bounded?) || matched.map(&:team_code).uniq.size > 1
    end

    def alias_safe?(source_id, team_code, provider: nil, league: nil)
      matched = matching_scope(source_id: source_id, provider: provider, league: league)
      matched.any? && matched.none?(&:bounded?) && matched.all? { |rule| rule.team_code == team_code }
    end

    def permanent_source_ids_for(team_code, provider: nil, league: nil)
      matching_scope(provider: provider, league: league)
        .select { |rule| rule.team_code == team_code }
        .map(&:source_id)
        .uniq
        .select { |source_id| alias_safe?(source_id, team_code, provider: provider, league: league) }
        .sort
    end

    private

    def matching_scope(source_id: nil, provider: nil, league: nil)
      @rules.select do |rule|
        (source_id.nil? || rule.source_id == source_id.to_s) &&
          (provider.nil? || rule.provider.nil? || rule.provider == provider.to_s) &&
          (league.nil? || rule.league.nil? || rule.league == league.to_s)
      end
    end

    def validate_rules!
      @rules.each do |rule|
        raise InvalidRule, "source_id must be a non-empty String: #{rule.inspect}" unless rule.source_id.is_a?(String) && !rule.source_id.empty?

        TeamIdentity.validate_team_code!(rule.team_code)
        raise InvalidRule, "from must be nil or an Integer: #{rule.inspect}" unless rule.from.nil? || rule.from.is_a?(Integer)
        raise InvalidRule, "through must be nil or an Integer: #{rule.inspect}" unless rule.through.nil? || rule.through.is_a?(Integer)
        raise InvalidRule, "from #{rule.from} exceeds through #{rule.through}: #{rule.inspect}" if rule.from && rule.through && rule.from > rule.through
      end

      @rules.group_by { |rule| [ rule.provider, rule.league, rule.source_id ] }.each do |scope_key, group|
        unbounded, bounded = group.partition { |rule| !rule.bounded? }
        raise AmbiguousMatch, "Multiple unbounded rules for #{scope_key.inspect}" if unbounded.size > 1

        bounded.combination(2) do |a, b|
          a_start = a.from || -Float::INFINITY
          a_end = a.through || Float::INFINITY
          b_start = b.from || -Float::INFINITY
          b_end = b.through || Float::INFINITY
          if a_start <= b_end && b_start <= a_end
            raise AmbiguousMatch, "Overlapping bounded rules for #{scope_key.inspect}: #{a.inspect} vs #{b.inspect}"
          end
        end
      end
    end
  end
end
