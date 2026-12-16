require "fileutils"
require "json"
require "yaml"

# The seed library's two layers (see CONTRIBUTING.md, "Library layout"):
# identity records live once each in yaml/catalog/, in a file computed from
# their code; batches hold observations. Generators write through a Writer,
# which sends identities to the catalog (merging with what is there) and
# writes the rest to the batch file. Both this module and tools/seed_layout.py
# read schemas/catalog_layout.json as the single source of layout rules.
module SeedCatalog
  ROOT = File.expand_path("../..", __dir__)
  LIBRARY = File.join(ROOT, "yaml")
  LAYOUT = JSON.parse(File.read(File.join(ROOT, "schemas/catalog_layout.json"), encoding: "UTF-8")).freeze
  CATALOG = LAYOUT.fetch("catalog_dir").freeze
  CATALOG_EXTENSION = LAYOUT.fetch("extension").freeze
  IDENTITY_RULES = LAYOUT.fetch("identity_types").freeze
  IDENTITY_TYPES = IDENTITY_RULES.keys.freeze
  ENVELOPE = { "format" => "micharisma-seeds/v1", "namespace" => "MIC", "catalog" => "ALA" }.freeze
  TRANSLITERATIONS = [ "øØłŁæÆœŒđĐı", "oOlLaAoOdDi" ].freeze

  SCOPE_KEYS = {
    "State" => %w[country], "City" => %w[state], "Stadium" => %w[city], "League" => %w[sport country],
    "Conference" => %w[league], "Division" => %w[league conference], "Team" => %w[league], "Season" => %w[league year],
    "Player" => %w[sport figure], "Position" => %w[sport],
    "Campaign" => %w[team league year season stadium city conference division]
  }.freeze

  class Conflict < StandardError; end
  class Unplaced < StandardError; end

  module_function

  def token(value, transliterate: true)
    text = value.to_s.unicode_normalize(:nfd).gsub(/\p{Mn}/, "")
    text = text.tr(*TRANSLITERATIONS) if transliterate
    text.upcase.gsub(/[^A-Z0-9]+/, "_").gsub(/\A_|_\z/, "")
  end

  def name_key(*parts, separator: "", transliterate: true)
    parts.compact.map { token(it, transliterate: transliterate) }.reject(&:empty?).join(separator)
  end

  def load_library(library: LIBRARY, exclude: nil)
    require_relative "seeders"
    sequences = File.join(library, "entity_sequences.yaml")
    registry = File.file?(sequences) ? MICharismaSeeders::SequenceRegistry.read(sequences) : nil
    reader = MICharismaSeeders::Reader.new(registry: registry)
    exclusions = Array(exclude)
    paths = Dir.glob(File.join(library, "**/*.{yaml,yml,json}")).sort.reject do |path|
      path == sequences || exclusions.any? { |rule| rule.respond_to?(:call) ? rule.call(path) : path.include?(rule.to_s) }
    end
    paths.flat_map { |path| reader.read(path) }
  end

  def known_codes(rows)
    rows.each_with_object({}) { |row, result| ([ row.code ] + row.aliases).each { |code| result[code] = row.code } }
  end

  def known_types(rows)
    rows.each_with_object({}) { |row, result| ([ row.code ] + row.aliases).each { |code| result[code] = row.type } }
  end

  def initial(name)
    letter = name[0].to_s
    letter.match?(/[A-Za-z]/) ? letter : "0"
  end

  # The catalog file (relative to yaml/) that owns an identity record, or nil
  # for an observation. Rules live in schemas/catalog_layout.json alongside tools/seed_layout.py.
  def canonical_path(type, code)
    rules = IDENTITY_RULES[type]
    return nil unless rules

    parts = code.split("-")
    matched = rules.find { |rule| layout_rule_matches?(rule, parts) }
    raise Unplaced, "#{type} #{code} has no catalog rule" unless matched

    relative = matched.fetch("path").gsub(/\{(part|initial|strip):(-?\d+)(?::([^}]+))?\}/) do
      kind, index_str, arg = Regexp.last_match(1), Regexp.last_match(2), Regexp.last_match(3)
      part = parts[index_str.to_i]
      case kind
      when "part" then part
      when "initial" then initial(part)
      when "strip" then part.delete_prefix(arg)
      end
    end
    "#{CATALOG}/#{relative}#{CATALOG_EXTENSION}"
  end

  def layout_rule_matches?(rule, parts)
    return false if rule.key?("exact_parts") && parts.size != rule["exact_parts"]
    return false if rule.key?("min_parts") && parts.size < rule["min_parts"]

    (rule["equals"] || {}).each do |index_str, expected|
      return false unless parts[index_str.to_i] == expected
    end
    (rule["starts_with"] || {}).each do |index_str, prefix|
      return false unless parts[index_str.to_i].start_with?(prefix)
    end
    true
  end
  private_class_method :layout_rule_matches?

  def identity?(record)
    IDENTITY_TYPES.include?(record.fetch("type"))
  end

  # A record as it stands alone in the catalog: inherited scope and source made explicit.
  def standalone(record, scope: {}, source: nil)
    row = { "type" => record.fetch("type"), "code" => record.fetch("code") }
    row["aliases"] = record["aliases"].uniq.sort if record["aliases"]&.any?
    row["attributes"] = record.fetch("attributes", {})
    row["references"] = record.fetch("references", {})
    effective_scope = scope.merge(record.fetch("scope", {})).slice(*SCOPE_KEYS.fetch(record.fetch("type"), []))
    row["scope"] = effective_scope if effective_scope.any?
    effective_source = source || record["source"] ? (source || {}).merge(record["source"] || {}) : nil
    row["source"] = effective_source if effective_source
    row
  end

  # Merges an incoming definition into an existing one. New keys are added;
  # equal values are kept; a different value for the same key is a conflict.
  # The existing source is kept, so provenance stays with the first definition.
  def merge(existing, incoming)
    raise Conflict, "#{incoming['code']} is a #{incoming['type']} here and a #{existing['type']} in the catalog" unless existing["type"] == incoming["type"]
    merged = existing.dup
    %w[attributes references scope].each do |section|
      next unless incoming[section]
      target = (existing[section] || {}).dup
      incoming[section].each do |key, value|
        if target.key?(key) && target[key] != value
          raise Conflict, "#{incoming['code']} #{section}.#{key}: catalog has #{target[key].inspect}, incoming #{value.inspect}"
        end
        target[key] = value
      end
      merged[section] = target
    end
    aliases = (Array(existing["aliases"]) + Array(incoming["aliases"])).uniq.sort
    merged["aliases"] = aliases if aliases.any?
    merged["source"] ||= incoming["source"] if incoming["source"]
    order(merged)
  end

  # Whether the catalog definition already says everything the incoming one does.
  def covers?(existing, incoming)
    return false unless existing && existing["type"] == incoming["type"]
    %w[attributes references scope].all? { |section| (incoming[section] || {}).all? { |key, value| (existing[section] || {})[key] == value } } &&
      (Array(incoming["aliases"]) - Array(existing["aliases"])).empty?
  end

  def order(record)
    %w[type code aliases attributes references scope source].filter_map { |key| [ key, record[key] ] if record.key?(key) }.to_h
  end

  def dump(document)
    YAML.dump(JSON.parse(JSON.generate(document)))
  end

  def read_catalog(relative, library: LIBRARY)
    path = File.join(library, relative)
    return {} unless File.file?(path)
    YAML.safe_load(File.read(path, encoding: "UTF-8")).fetch("records").to_h { |row| [ row.fetch("code"), row ] }
  end

  def write_catalog(relative, records, library: LIBRARY)
    path = File.join(library, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, dump(ENVELOPE.merge("records" => records.values.sort_by { |row| row.fetch("code") })))
  end

  # Splits a generator's output: identities to the catalog, observations to
  # the batch file. In check mode nothing is written; the batch file must
  # match exactly and the catalog must already cover every identity.
  class Writer
    attr_reader :identities

    def initialize(check: false, library: LIBRARY)
      @check = check
      @library = library
      @identities = Hash.new { |hash, key| hash[key] = {} }
      @written = []
    end

    # document: a micharisma-seeds/v1 envelope, flat or with nested groups.
    # Returns the observation document written, or nil when none remain.
    def write_batch(path, document)
      batch = split(JSON.parse(JSON.generate(document)), {}, nil)
      observations = batch.key?("records") || batch.key?("groups")
      if @check
        expected = observations ? SeedCatalog.dump(batch) : nil
        actual = File.file?(path) ? File.read(path, encoding: "UTF-8") : nil
        raise "Generated file differs: #{path}" unless actual == expected
      elsif observations
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, SeedCatalog.dump(batch))
      elsif File.file?(path)
        File.delete(path)
      end
      @written << path
      observations ? batch : nil
    end

    # Removes identities from a node (moving them to the catalog with the
    # scope and source they inherit there) and drops groups left empty.
    def split(node, scope, source)
      scope = scope.merge(node.fetch("scope", {}))
      source = node["source"] ? (source || {}).merge(node["source"]) : source
      kept = node.dup
      if node.key?("records")
        records = node["records"].reject do |record|
          next false unless SeedCatalog.identity?(record)
          add(SeedCatalog.standalone(record, scope: scope, source: source))
          true
        end
        records.empty? ? kept.delete("records") : kept["records"] = records
      end
      if node.key?("groups")
        groups = node["groups"].map { |group| split(group, scope, source) }.select { |group| group.key?("records") || group.key?("groups") }
        groups.empty? ? kept.delete("groups") : kept["groups"] = groups
      end
      kept
    end

    def add(record)
      relative = SeedCatalog.canonical_path(record.fetch("type"), record.fetch("code"))
      bucket = @identities[relative]
      code = record.fetch("code")
      bucket[code] = bucket.key?(code) ? SeedCatalog.merge(bucket[code], record) : SeedCatalog.order(record)
    end

    # Merge collected identities into the catalog, or verify it covers them.
    # codes_path, when given, records the identity codes this generator
    # contributes (sources/<batch>/catalog_codes.json), so tasks can select a
    # batch's own identities from the shared catalog.
    def finish(codes_path: nil)
      problems = []
      @identities.sort.each do |relative, records|
        catalog = SeedCatalog.read_catalog(relative, library: @library)
        if @check
          records.each_value { |record| problems << "#{relative} lacks or contradicts #{record['code']}" unless SeedCatalog.covers?(catalog[record['code']], record) }
        else
          records.each_value { |record| catalog[record["code"]] = catalog.key?(record["code"]) ? SeedCatalog.merge(catalog[record["code"]], record) : record }
          SeedCatalog.write_catalog(relative, catalog, library: @library)
        end
      end
      raise "Catalog out of date:\n  #{problems.first(20).join("\n  ")}#{problems.size > 20 ? "\n  ... #{problems.size - 20} more" : ''}" if problems.any?
      record_codes(codes_path) if codes_path
      @identities.values.sum(&:size)
    end

    def record_codes(path)
      contents = JSON.pretty_generate("codes" => @identities.values.flat_map(&:keys).sort) + "\n"
      if @check
        raise "Generated file differs: #{path}" unless File.file?(path) && File.read(path, encoding: "UTF-8") == contents
      else
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, contents)
      end
    end
  end
end
