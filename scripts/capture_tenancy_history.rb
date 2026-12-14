require "date"
require "digest"
require "fileutils"
require "json"
require "net/http"
require "time"
require "uri"
require "yaml"

# Captures every NBA, NFL, NHL and MLB team's regular-season home games from
# 2015 (2015-16) through 2025 (2025-26), summarised by venue, so that
# scripts/build_tenancy_history.rb can date the home venue moves since 2015.
# NBA, NFL and NHL come from ESPN team schedules; MLB comes from MLB's season
# schedule. Only completed, non-neutral games where the team is the home side
# count. Venue names are kept as each season's source published them.
#
#   ruby scripts/capture_tenancy_history.rb --as-of YYYY-MM-DD [--refresh]
class TenancyHistoryCapture
  ROOT = File.expand_path("..", __dir__)
  CACHE = File.join(ROOT, "sources/.http-cache/tenancy_history")
  OUTPUT = File.join(ROOT, "sources/tenancy_history/home_games.json")
  FIRST, LAST = 2015, 2025
  ESPN = { "NBA" => "basketball/nba", "NFL" => "football/nfl", "NHL" => "hockey/nhl" }.freeze

  def initialize(as_of:, refresh: false)
    @as_of, @refresh = as_of, refresh
    ranges = YAML.safe_load(File.read(File.join(ROOT, "sources/championship_history/alignment_ranges.yml")))
    @bindings = ranges.fetch("team_bindings").to_h { |row| [ row.values_at("league", "source_id"), row.fetch("team") ] }
    @alignments = %w[NBA NFL NHL MLB].to_h do |league|
      seasons = read("sources/championship_history/#{league.downcase}_alignments.json").fetch("seasons")
      [ league, seasons.to_h { [ it.fetch("start_year"), it.fetch("teams") ] } ]
    end
    # The NHL's own 2020-21 listing has abbreviations only; ESPN's IDs for
    # them come from the neighbouring ESPN listings.
    @nhl_ids = @alignments.fetch("NHL").values.flatten.select { it["provider_team_id"] }.to_h { it.values_at("source_id", "provider_team_id") }
  end

  def run
    seasons = ESPN.keys.flat_map { |league| (FIRST..LAST).map { espn_season(league, it) } } + (FIRST..LAST).map { mlb_season(it) }
    document = { "as_of" => @as_of,
      "meaning" => "Completed regular-season home games per team, grouped by the venue each season's source published. " \
        "Neutral-site games are excluded and counted. NBA, NFL and NHL dates are US Eastern dates of ESPN's start times; " \
        "MLB dates are MLB's official game dates. A season's games are observations, not a certification of every game played.",
      "seasons" => seasons }
    FileUtils.mkdir_p(File.dirname(OUTPUT))
    File.write(OUTPUT, JSON.pretty_generate(document) + "\n")
    puts({ seasons: seasons.size, teams: seasons.sum { it.fetch("teams").size } }.to_json)
  end

  private

  # The team list for a season comes from the championship alignment capture,
  # or from the latest captured season when the window stops short of it.
  def teams_for(league, year)
    table = @alignments.fetch(league)
    table.fetch(year) { table.fetch(table.keys.select { it <= year }.max) { table.fetch(table.keys.min) } }
  end

  def team_code(league, row)
    @bindings.fetch([ league, row.fetch("source_id") ]) { raise "No binding for #{league} #{row.fetch('source_id')}" }
  end

  def espn_season(league, year)
    split = league != "NFL"
    label = split ? "#{year}_#{year + 1}" : year.to_s
    param = split ? year + 1 : year
    teams = teams_for(league, year).map do |row|
      espn_id = row["provider_team_id"] || (league == "NHL" ? @nhl_ids.fetch(row.fetch("source_id")) : row.fetch("source_id"))
      url = "https://site.api.espn.com/apis/site/v2/sports/#{ESPN.fetch(league)}/teams/#{espn_id}/schedule?season=#{param}&seasontype=2"
      data = JSON.parse(fetch(url))
      raise "#{url} returned team #{data.dig('team', 'id')}" unless data.dig("team", "id").to_s == espn_id.to_s
      raise "#{url} returned season #{data['requestedSeason']}" unless data.dig("requestedSeason", "year") == param && data.dig("requestedSeason", "type") == 2
      games, neutral = [], 0
      data.fetch("events").each do |event|
        competition = event.fetch("competitions").first
        next unless competition.dig("status", "type", "completed")
        home = competition.fetch("competitors").find { it.fetch("homeAway") == "home" }
        next unless home&.dig("team", "id").to_s == espn_id.to_s
        next neutral += 1 if competition["neutralSite"]
        venue = competition.fetch("venue", {})
        games << { "venue" => venue["fullName"], "city" => venue.dig("address", "city"), "state" => venue.dig("address", "state"),
          "date" => eastern_date(event.fetch("date")), "event" => event.fetch("id").to_s }
      end
      summary(league, row, team_code(league, row), url, games, neutral)
    end
    { "league" => league, "season" => label, "teams" => teams.sort_by { it.fetch("team") } }
  end

  def mlb_season(year)
    url = "https://statsapi.mlb.com/api/v1/schedule?sportId=1&season=#{year}&gameType=R&hydrate=venue(location)"
    data = JSON.parse(fetch(url))
    by_team = Hash.new { |hash, key| hash[key] = [] }
    data.fetch("dates").flat_map { it.fetch("games") }.each do |game|
      next unless game.dig("status", "codedGameState") == "F" && game.fetch("season").to_s == year.to_s
      venue = game.fetch("venue")
      by_team[game.dig("teams", "home", "team", "id").to_s] << { "venue" => venue.fetch("name"), "city" => venue.dig("location", "city"),
        "state" => venue.dig("location", "stateAbbrev") || venue.dig("location", "country"), "date" => game.fetch("officialDate"),
        "event" => game.fetch("gamePk").to_s, "venue_id" => venue.fetch("id").to_s }
    end
    rows = teams_for("MLB", year)
    raise "MLB #{year} home teams differ from the alignment team list" unless by_team.keys.sort == rows.map { it.fetch("source_id") }.sort
    teams = rows.map { |row| summary("MLB", row, team_code("MLB", row), url, by_team.fetch(row.fetch("source_id")), nil) }
    { "league" => "MLB", "season" => year.to_s, "teams" => teams.sort_by { it.fetch("team") } }
  end

  def summary(league, row, code, url, games, neutral)
    venues = games.group_by { it.values_at("venue", "city", "state") }.map do |(name, city, state), rows|
      ordered = rows.sort_by { it.values_at("date", "event") }
      entry = { "venue" => name, "city" => city, "state" => state, "games" => rows.size,
        "first" => ordered.first.slice("date", "event"), "last" => ordered.last.slice("date", "event") }
      entry["venue_id"] = rows.first["venue_id"] if rows.first["venue_id"]
      entry
    end
    result = { "team" => code, "source_id" => row.fetch("source_id"), "name" => row.fetch("name"), "url" => url,
      "home_games" => games.size, "venues" => venues.sort_by { [ -it.fetch("games"), it.dig("first", "date") ] } }
    result["neutral_site_games_excluded"] = neutral if neutral&.positive?
    result
  end

  def eastern_date(timestamp)
    previous, ENV["TZ"] = ENV["TZ"], "America/New_York"
    Time.parse(timestamp).localtime.to_date.iso8601
  ensure
    ENV["TZ"] = previous
  end

  def read(path)
    JSON.parse(File.read(File.join(ROOT, path), encoding: "UTF-8"))
  end

  def fetch(url)
    path = File.join(CACHE, "#{Digest::SHA256.hexdigest(url)}.json")
    return File.read(path, encoding: "UTF-8") if File.file?(path) && !@refresh
    attempts = 0
    begin
      uri = URI(url)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 60) do |http|
        http.get(uri.request_uri, "User-Agent" => "Mozilla/5.0", "Accept" => "application/json")
      end
      raise "#{url} returned #{response.code}" unless response.is_a?(Net::HTTPSuccess)
    rescue StandardError
      attempts += 1
      raise if attempts >= 3
      sleep 2 * attempts
      retry
    end
    FileUtils.mkdir_p(CACHE)
    File.write(path, response.body)
    response.body.force_encoding("UTF-8")
  end
end

if $PROGRAM_NAME == __FILE__
  as_of = ARGV.index("--as-of")&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) }
  refresh = ARGV.delete("--refresh")
  abort "Usage: ruby scripts/capture_tenancy_history.rb --as-of YYYY-MM-DD [--refresh]" unless as_of&.match?(/\A\d{4}-\d{2}-\d{2}\z/) && ARGV.empty?
  TenancyHistoryCapture.new(as_of: as_of, refresh: refresh).run
end
