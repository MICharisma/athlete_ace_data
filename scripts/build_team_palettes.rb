require "json"
require_relative "lib/seed_catalog"

# Writes team primary/secondary brand colors from the reviewed JSON catalogs into
# yaml/catalog/{SPORT}/{LEAGUE}/teams.yml so LibraryImporter seeds them directly.
#
#   ruby scripts/build_team_palettes.rb [--check]
class TeamPalettesBuilder
  ROOT = File.expand_path("..", __dir__)
  SOURCES = {
    "basketball/USA/NBA/teams.json" => "BKT-NBA",
    "football/USA/NFL/teams.json" => "FTB-NFL",
    "hockey/USA/NHL/teams.json" => "HCK-NHL",
    "soccer/united_kingdom/Premier_League/team_palettes.json" => "SOC-EPL"
  }.freeze
  HEX_COLOR = /\A#[0-9a-f]{6}\z/i

  def initialize(check: false, root: ROOT, library: SeedCatalog::LIBRARY)
    @check = check
    @root = root
    @library = library
    @writer = SeedCatalog::Writer.new(check: check, library: library)
  end

  def call
    codes = known_team_codes
    count = 0
    SOURCES.each do |relative_path, prefix|
      path = File.join(@root, "sports", relative_path)
      next unless File.file?(path)

      JSON.parse(File.read(path, encoding: "UTF-8")).fetch("teams").each do |entry|
        raw_code = "#{prefix}-TEAM-#{entry.fetch('abbreviation')}"
        canonical = codes.fetch(raw_code) { raise "Unknown catalog Team #{raw_code}" }
        primary = normalize_color(entry.fetch("primary_color"), label: "#{canonical} primary_color")
        secondary = entry["secondary_color"] ? normalize_color(entry["secondary_color"], label: "#{canonical} secondary_color") : nil
        @writer.add(
          "type" => "Team",
          "code" => canonical,
          "attributes" => { "primary_color" => primary, "secondary_color" => secondary }.compact,
          "references" => {}
        )
        count += 1
      end
    end
    @writer.finish(codes_path: File.join(@root, "sources/team_palettes_2026/catalog_codes.json"))
    puts({ teams: count }.to_json)
  end

  private

  def known_team_codes
    SOURCES.values.each_with_object({}) do |prefix, map|
      sport, league = prefix.split("-", 2)
      relative = SeedCatalog.canonical_path("Team", "#{sport}-#{league}-TEAM-ANY")
      SeedCatalog.read_catalog(relative, library: @library).each do |canonical, row|
        ([ canonical ] + Array(row["aliases"])).each { |code| map[code] = canonical }
      end
    end
  end

  def normalize_color(value, label:)
    raise "Invalid hex color for #{label}: #{value.inspect}" unless value.is_a?(String) && value.match?(HEX_COLOR)

    value.upcase
  end
end

if $PROGRAM_NAME == __FILE__
  check = ARGV.delete("--check")
  abort "Usage: ruby scripts/build_team_palettes.rb [--check]" unless ARGV.empty?
  TeamPalettesBuilder.new(check: check).call
end
