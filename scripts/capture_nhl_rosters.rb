require "digest"
require "fileutils"
require "json"
require "net/http"
require "uri"
require "yaml"

# Captures completed NHL seasons' club appearance unions from the NHL web API.
# Archived club-stats (game types 2 and 3) list every skater and goalie who
# appeared; that union is the season list. For seasons where
# /roster/{CLUB}/{SEASON} still equals that union (through 2022–23 in practice),
# the capture keeps the roster endpoint as the player source and checks it
# against the statistics. From 2023–24 on, the roster endpoint returns a
# partial snapshot, so the capture builds from club-stats and enriches
# birthdates and sweater numbers from the roster or /player/{id}/landing.
# Clubs come from the season's reviewed Campaigns in the catalog.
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

  def stats_rows(club, start, game_type)
    data = fetch("club-stats/#{club}/#{season_id(start)}/#{game_type}")
    raise "club-stats #{club} #{season_id(start)} returned season #{data['season']}" if data["season"] && data["season"].to_s != season_id(start)
    %w[skaters goalies].flat_map do |group|
      data.fetch(group, []).map do |row|
        id = row.fetch("playerId").to_s
        [ id, {
          "source_id" => id,
          "first_name" => name(row.fetch("firstName")),
          "last_name" => name(row.fetch("lastName")),
          "position_code" => row["positionCode"] || (group == "goalies" ? "G" : nil),
          "photo_url" => row["headshot"],
          "games_played" => row.fetch("gamesPlayed", nil)
        }.compact ]
      end
    end.to_h
  end

  def roster_by_id(club, start)
    roster = fetch("roster/#{club}/#{season_id(start)}")
    GROUPS.flat_map do |group, position|
      roster.fetch(group, []).map do |player|
        id = player.fetch("id").to_s
        [ id, {
          "source_id" => id,
          "first_name" => name(player.fetch("firstName")),
          "last_name" => name(player.fetch("lastName")),
          "birthdate" => player["birthDate"],
          "position_code" => player["positionCode"] || position,
          "sweater_number" => player["sweaterNumber"],
          "photo_url" => player["headshot"]
        }.compact ]
      end
    end.to_h
  end

  def birthdate(id)
    landing = fetch("player/#{id}/landing")
    landing["birthDate"]
  end

  def name(value) = value&.fetch("default")

  def season(start)
    teams = clubs(start).map do |club|
      roster_path = "roster/#{club}/#{season_id(start)}"
      roster = roster_by_id(club, start)
      regular = stats_rows(club, start, 2)
      playoffs = stats_rows(club, start, 3)
      appeared = (regular.keys | playoffs.keys).sort
      raise "Empty club-stats appearance union for #{club} #{season_id(start)}" if appeared.empty?

      source = if roster.keys.sort == appeared
        "roster"
      else
        warn "#{roster_path} differs from club-stats (roster #{roster.size}, stats #{appeared.size}); building from club-stats"
        "club-stats"
      end

      players = appeared.map do |id|
        stats = regular[id] || playoffs[id]
        from_roster = roster[id] || {}
        player = {
          "source_id" => id,
          "first_name" => from_roster["first_name"] || stats.fetch("first_name"),
          "last_name" => from_roster["last_name"] || stats.fetch("last_name"),
          "birthdate" => from_roster["birthdate"] || birthdate(id),
          "position_code" => from_roster["position_code"] || stats["position_code"],
          "sweater_number" => from_roster["sweater_number"],
          "photo_url" => stats["photo_url"] || from_roster["photo_url"]
        }.compact
        player["regular_season_games"] = regular.fetch(id).fetch("games_played") if regular.key?(id)
        player["playoff_games"] = playoffs.fetch(id).fetch("games_played") if playoffs.key?(id)
        player
      end

      {
        "abbreviation" => club,
        "url" => source == "roster" ? "#{BASE}/#{roster_path}" : "#{BASE}/club-stats/#{club}/#{season_id(start)}/2",
        "source" => source,
        "players" => players.sort_by { it.fetch("source_id").to_i }
      }
    end
    document = {
      "provider" => "nhl", "league" => "NHL", "season" => label(start), "as_of" => @as_of,
      "meaning" => "Every player who appeared for the club in the #{start}-#{format('%02d', (start + 1) % 100)} regular season or playoffs: the union of the club's regular-season and playoff statistics, with the season roster used when it still matches that union. Traded players are listed by each club they played for. Players who never appeared are absent. Sweater numbers are the roster's single number per player when the roster lists them, not dated periods.",
      "teams" => teams
    }
    path = File.join(OUTPUT, label(start), "season.json")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.pretty_generate(document) + "\n")
    entries = teams.sum { it.fetch("players").size }
    puts({ season: label(start), clubs: teams.size, entries: entries, players: teams.flat_map { it.fetch("players").map { it.fetch("source_id") } }.uniq.size,
      playoff_players: teams.sum { it.fetch("players").count { it.key?("playoff_games") } },
      from_roster: teams.count { it.fetch("source") == "roster" }, from_club_stats: teams.count { it.fetch("source") == "club-stats" } }.to_json)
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
