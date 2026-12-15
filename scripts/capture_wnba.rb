require "digest"
require "fileutils"
require "json"
require "net/http"
require "time"
require "uri"

# Captures a completed WNBA season from ESPN: the clubs and conferences from
# the season standings, every regular-season and playoff game from the clubs'
# season schedules, and each game's box score. A player with minutes in a box
# score appeared for that club. ESPN also marks some inactive players as having
# played, with "--" for minutes; those lines are not appearances. The box scores
# give each club's season appearance union, keyed by ESPN athlete ID. Basketball
# Reference's regular-season per-game table is captured beside it as an
# independent check of those appearances.
#
#   ruby scripts/capture_wnba.rb --as-of YYYY-MM-DD --season 2026 [--refresh]
class WnbaCapture
  ROOT = File.expand_path("..", __dir__)
  SITE = "https://site.api.espn.com/apis/site/v2/sports/basketball/wnba".freeze
  STANDINGS = "https://site.api.espn.com/apis/v2/sports/basketball/wnba/standings".freeze
  CORE = "https://sports.core.api.espn.com/v2/sports/basketball/leagues/wnba".freeze
  REFERENCE = "https://www.basketball-reference.com/wnba/years/%d_per_game.html".freeze
  CACHE = File.join(ROOT, "sources/.http-cache/wnba")
  HEADERS = { "User-Agent" => "Mozilla/5.0", "Accept" => "application/json, text/html" }.freeze
  SEASON_TYPES = { 2 => "regular_season", 3 => "playoffs" }.freeze

  def initialize(as_of:, season:, refresh: false)
    @as_of, @season, @refresh = as_of, season, refresh
  end

  def fetch(url, delay: 0.4)
    cache = File.join(CACHE, "#{Digest::SHA256.hexdigest(url)}.body")
    return File.read(cache, encoding: "UTF-8") if File.file?(cache) && !@refresh

    attempts = 0
    begin
      sleep delay
      uri = URI(url)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { it.get(uri.request_uri, HEADERS) }
      if response.is_a?(Net::HTTPTooManyRequests) || response.is_a?(Net::HTTPServerError)
        raise "#{url} returned #{response.code} too often" if (attempts += 1) > 4
        sleep [ response["Retry-After"].to_i, 30 ].max
        raise IOError
      end
      raise "#{url} returned #{response.code}" unless response.is_a?(Net::HTTPSuccess)
    rescue IOError
      retry
    end
    body = response.body.force_encoding("UTF-8")
    FileUtils.mkdir_p(CACHE)
    File.write(cache, body)
    body
  end

  def json(url) = JSON.parse(fetch(url))

  # ESPN game times are UTC; dates are US Eastern scoreboard days.
  def eastern_date(time)
    utc = Time.strptime(time, "%Y-%m-%dT%H:%M%z")
    previous, ENV["TZ"] = ENV["TZ"], "America/New_York"
    utc.localtime.strftime("%Y-%m-%d")
  ensure
    ENV["TZ"] = previous
  end

  def teams
    standings = json("#{STANDINGS}?season=#{@season}")
    standings.fetch("children").flat_map do |conference|
      table = conference.fetch("standings")
      raise "Standings for #{table['season']}, not #{@season}" unless table.fetch("season") == @season
      table.fetch("entries").map do |entry|
        id = entry.dig("team", "id")
        detail = json("#{SITE}/teams/#{id}").fetch("team")
        stats = entry.fetch("stats").to_h { [ it.fetch("name"), it["value"] ] }
        { "espn_id" => id, "espn_abbreviation" => detail.fetch("abbreviation"), "location" => detail.fetch("location"),
          "name" => detail.fetch("name"), "display_name" => detail.fetch("displayName"), "espn_active" => detail["isActive"],
          "season_display_name" => entry.dig("team", "displayName"),
          "conference" => conference.fetch("name"), "wins" => stats.fetch("wins").to_i, "losses" => stats.fetch("losses").to_i,
          "url" => "#{SITE}/teams/#{id}" }
      end
    end
  end

  def schedule(team)
    SEASON_TYPES.keys.flat_map do |type|
      url = "#{SITE}/teams/#{team.fetch('espn_id')}/schedule?season=#{@season}&seasontype=#{type}"
      data = json(url)
      events = data.fetch("events", [])
      next [] if events.empty?
      raise "#{url} is season #{data.dig('requestedSeason', 'year')}" unless data.dig("requestedSeason", "year") == @season
      events.filter_map do |event|
        competition = event.fetch("competitions").first
        raise "#{event['id']} is season type #{event.dig('seasonType', 'id')}" unless event.dig("seasonType", "id").to_i == type
        status = competition.dig("status", "type") || {}
        # Forfeits are completed with empty box scores (e.g. Mystics–Aces, 2018-08-04).
        next if status["name"].to_s.include?("FORFEIT")
        sides = competition.fetch("competitors").to_h { [ it.fetch("homeAway"), it.fetch("id") ] }
        venue = competition.fetch("venue", {})
        { "id" => event.fetch("id"), "date" => eastern_date(event.fetch("date")), "season_type" => SEASON_TYPES.fetch(type),
          "completed" => status["completed"], "neutral_site" => competition["neutralSite"] || false,
          "home" => sides.fetch("home"), "away" => sides.fetch("away"),
          "venue" => { "name" => venue["fullName"], "city" => venue.dig("address", "city"), "state" => venue.dig("address", "state") }.compact,
          "schedule_url" => url }
      end
    end
  end

  def box_score(game)
    url = "#{SITE}/summary?event=#{game.fetch('id')}"
    summary = json(url)
    header = summary.fetch("header")
    raise "#{url} is season #{header.dig('season', 'year')}" unless header.dig("season", "year") == @season
    sides = header.fetch("competitions").first.fetch("competitors").to_h { [ it.fetch("homeAway"), it.fetch("id") ] }
    raise "#{url} sides differ from the schedule" unless sides == game.slice("home", "away")
    appearances = summary.dig("boxscore", "players").to_h do |team|
      athletes = team.fetch("statistics").first.fetch("athletes")
      # Minutes are a whole number of minutes. "0" still counts: ESPN rounds sub-minute stints down, and
      # Basketball Reference keeps those games. Inactive lines use "--" and are left out.
      played = athletes.select { !it["didNotPlay"] && it.fetch("stats", []).first.to_s.match?(/\A\d+\z/) }
      [ team.dig("team", "id"), played.map { { "id" => it.dig("athlete", "id"), "jersey" => it.dig("athlete", "jersey"),
        "position" => it.dig("athlete", "position", "abbreviation") }.compact } ]
    end
    raise "#{url} box score teams differ" unless appearances.keys.sort == sides.values.sort
    raise "#{url} has a team with no appearances" if appearances.values.any?(&:empty?)
    game.merge({ "note" => header["gameNote"], "summary_url" => url, "appearances" => appearances }.compact)
  end

  def athlete(id)
    data = json("#{CORE}/athletes/#{id}")
    raise "Athlete #{id} returned #{data['id']}" unless data.fetch("id") == id
    { "source_id" => id, "first_name" => data.fetch("firstName"), "last_name" => data.fetch("lastName"),
      "display_name" => data.fetch("displayName"), "birthdate" => data["dateOfBirth"]&.slice(0, 10),
      "photo_url" => data.dig("headshot", "href") }.compact
  end

  # Regular-season rows per club; the aggregate rows for traded players (TOT) are left out.
  def reference_rows
    url = format(REFERENCE, @season)
    html = fetch(url, delay: 4)
    table = html.gsub(/<!--|-->/, "")[%r{<table[^>]*id="per_game".*?</table>}m] or raise "#{url} has no per_game table"
    rows = table.scan(%r{<tr[^>]*>(.*?)</tr>}m).flatten.filter_map do |row|
      player = row.match(%r{data-stat="player"[^>]*>.*?href='/wnba/players/./([a-z0-9]+)\.html'>([^<]+)}m) or next
      team = row[/data-stat="team"[^>]*>(?:<a[^>]*>)?([^<]*)/, 1]
      next if team == "TOT" || team.match?(/\A\dTM\z/)
      { "id" => player[1], "name" => player[2], "team" => team, "games" => row[/data-stat="g"[^>]*>(\d+)/, 1].to_i }
    end
    raise "#{url} lists no players" if rows.empty?
    { "url" => url, "meaning" => "Regular-season per-game rows per club; traded players appear once per club.", "rows" => rows }
  end

  def run
    clubs = teams
    games = clubs.flat_map { schedule(it) }.group_by { it.fetch("id") }.map do |id, copies|
      views = copies.map { it.except("schedule_url") }.uniq
      raise "Schedules disagree about game #{id}: #{views.inspect}" unless views.one?
      copies.first
    end
    games = games.select { it.fetch("completed") }.sort_by { [ it.fetch("date"), it.fetch("id").to_i ] }.map { box_score(it) }
    ids = games.flat_map { it.fetch("appearances").values.flatten.map { it.fetch("id") } }.uniq.sort_by(&:to_i)
    document = {
      "provider" => "espn", "league" => "WNBA", "season" => @season.to_s, "as_of" => @as_of,
      "meaning" => "Every player who got into at least one #{@season} WNBA regular-season or playoff game for the club, from ESPN box scores of every completed game in the clubs' season schedules. Traded players are listed by each club they played for. Players who never got into a game are absent.",
      "teams" => clubs, "games" => games, "players" => ids.map { athlete(it) }, "basketball_reference" => reference_rows
    }
    path = File.join(ROOT, "sources/wnba/#{@season}/season.json")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.pretty_generate(document) + "\n")
    puts({ season: @season, clubs: clubs.size, games: games.group_by { it.fetch("season_type") }.transform_values(&:size), players: ids.size }.to_json)
  end
end

if $PROGRAM_NAME == __FILE__
  option = ->(flag) { ARGV.index(flag)&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) } }
  as_of = option.("--as-of")
  season = option.("--season").to_i
  refresh = ARGV.delete("--refresh")
  abort "Usage: ruby scripts/capture_wnba.rb --as-of YYYY-MM-DD --season YYYY [--refresh]" unless as_of&.match?(/\A\d{4}-\d{2}-\d{2}\z/) && season > 1996 && ARGV.empty?
  WnbaCapture.new(as_of: as_of, season: season, refresh: refresh).run
end
