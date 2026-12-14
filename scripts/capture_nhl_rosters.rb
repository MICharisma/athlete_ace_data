require "digest"
require "fileutils"
require "json"
require "net/http"
require "uri"
require "yaml"

# Captures completed NHL seasons' club rosters from the NHL web API. For a
# past season, /roster/{CLUB}/{SEASON} lists every player who appeared for
# the club in the regular season, including both sides of trades. The
# capture checks that against the club's regular-season statistics and adds
# playoff appearances from the playoff statistics, so each club's list is
# its season appearance union. Clubs come from the season's reviewed
# Campaigns in the catalog (championship history alignments).
#
#   ruby scripts/capture_nhl_rosters.rb --as-of YYYY-MM-DD --seasons 2015[,2016-2018] [--refresh]
class NhlRosterCapture
  ROOT = File.expand_path("..", __dir__)
  BASE = "https://api-web.nhle.com/v1".freeze
  CACHE = File.join(ROOT, "sources/.http-cache/nhl_rosters")
  OUTPUT = File.join(ROOT, "sources/nhl_rosters")
  HEADERS = { "User-Agent" => "Mozilla/5.0", "Accept" => "application/json" }.freeze
  GROUPS = { "forwards" => "F", "defensemen" => "D", "goalies" => "G" }.freeze

  def initialize(as_of:, seasons:, refresh: false)
    @as_of, @seasons, @refresh = as_of, seasons, refresh
  end

  def fetch(path)
    url = "#{BASE}/#{path}"
    cache = File.join(CACHE, "#{Digest::SHA256.hexdigest(url)}.json")
    body = if File.file?(cache) && !@refresh
      File.read(cache, encoding: "UTF-8")
    else
      sleep 0.5
      uri = URI(url)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { it.get(uri.request_uri, HEADERS) }
      raise "#{url} returned #{response.code}" unless response.is_a?(Net::HTTPSuccess)
      FileUtils.mkdir_p(CACHE)
      File.write(cache, response.body)
      response.body.force_encoding("UTF-8")
    end
    JSON.parse(body)
  end

  def label(start) = "#{start}_#{start + 1}"
  def season_id(start) = "#{start}#{start + 1}"

  # The season's clubs, as the alignment batch recorded them.
  def clubs(start)
    path = File.join(ROOT, "yaml/catalog/HCK/NHL/campaigns/#{label(start)}.yml")
    raise "No reviewed NHL Campaigns for #{label(start)}" unless File.file?(path)
    YAML.safe_load(File.read(path, encoding: "UTF-8")).fetch("records")
      .map { it.dig("attributes", "abbreviation") || raise("#{it.fetch('code')} has no abbreviation") }.sort
  end

  def stats_ids(club, start, game_type)
    data = fetch("club-stats/#{club}/#{season_id(start)}/#{game_type}")
    raise "club-stats #{club} #{season_id(start)} returned season #{data['season']}" if data["season"] && data["season"].to_s != season_id(start)
    %w[skaters goalies].flat_map { data.fetch(it, []) }.to_h { [ it.fetch("playerId").to_s, it.fetch("gamesPlayed", nil) ] }
  end

  def name(value) = value&.fetch("default")

  def season(start)
    teams = clubs(start).map do |club|
      roster_path = "roster/#{club}/#{season_id(start)}"
      roster = fetch(roster_path)
      players = GROUPS.flat_map do |group, position|
        roster.fetch(group, []).map do |player|
          { "source_id" => player.fetch("id").to_s, "first_name" => name(player.fetch("firstName")), "last_name" => name(player.fetch("lastName")),
            "birthdate" => player["birthDate"], "position_code" => player["positionCode"] || position,
            "sweater_number" => player["sweaterNumber"], "photo_url" => player["headshot"] }.compact
        end
      end
      raise "Empty NHL roster: #{roster_path}" if players.empty?
      ids = players.map { it.fetch("source_id") }
      raise "#{roster_path} repeats a player" unless ids.uniq.size == ids.size
      regular = stats_ids(club, start, 2)
      playoffs = stats_ids(club, start, 3)
      # The past-season roster is the appearance union; anything else changes what it means.
      appeared = (regular.keys | playoffs.keys).sort
      unless appeared == ids.sort
        raise "#{roster_path} differs from the club's statistics: roster only #{(ids - appeared).inspect}, statistics only #{(appeared - ids).inspect}"
      end
      players.each do |player|
        player["regular_season_games"] = regular[player.fetch("source_id")] if regular.key?(player.fetch("source_id"))
        player["playoff_games"] = playoffs[player.fetch("source_id")] if playoffs.key?(player.fetch("source_id"))
      end
      { "abbreviation" => club, "url" => "#{BASE}/#{roster_path}", "players" => players.sort_by { it.fetch("source_id").to_i } }
    end
    document = {
      "provider" => "nhl", "league" => "NHL", "season" => label(start), "as_of" => @as_of,
      "meaning" => "Every player who appeared for the club in the #{start}-#{format('%02d', (start + 1) % 100)} regular season or playoffs: the NHL's season roster, checked against the club's regular-season and playoff statistics. Traded players are listed by each club they played for. Players who never appeared are absent. Sweater numbers are the roster's single number per player, not dated periods.",
      "teams" => teams
    }
    path = File.join(OUTPUT, label(start), "season.json")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.pretty_generate(document) + "\n")
    entries = teams.sum { it.fetch("players").size }
    puts({ season: label(start), clubs: teams.size, entries: entries, players: teams.flat_map { it.fetch("players").map { it.fetch("source_id") } }.uniq.size,
      playoff_players: teams.sum { it.fetch("players").count { it.key?("playoff_games") } } }.to_json)
  end

  def run = @seasons.each { season(it) }
end

if $PROGRAM_NAME == __FILE__
  option = ->(flag) { ARGV.index(flag)&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) } }
  as_of = option.("--as-of")
  seasons = option.("--seasons").to_s.split(",").flat_map do |part|
    first, last = part.split("-").map(&:to_i)
    (first..(last || first)).to_a
  end
  refresh = ARGV.delete("--refresh")
  usage = "Usage: ruby scripts/capture_nhl_rosters.rb --as-of YYYY-MM-DD --seasons 2015[,2016-2018] (season starting years) [--refresh]"
  abort usage unless as_of&.match?(/\A\d{4}-\d{2}-\d{2}\z/) && seasons.any? && ARGV.empty?
  abort "The 2004-05 season was cancelled" if seasons.include?(2004)
  NhlRosterCapture.new(as_of: as_of, seasons: seasons, refresh: refresh).run
end
