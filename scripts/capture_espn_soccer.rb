require "fileutils"
require "json"
require "time"
require_relative "lib/http_capture"

# Captures a completed domestic soccer league season from ESPN: the clubs and
# final table from the season standings, every league match from the clubs'
# season schedules, and each match's lineups. A player who started or came on
# as a substitute appeared for that club; unused substitutes did not. The
# lineups give each club's season appearance union, keyed by ESPN athlete ID.
#
# Two further captures check and extend it. Each club's ESPN season roster
# carries ESPN's own season appearance totals, which the build compares with
# the lineups (same provider, separately aggregated). The following season's
# standings, when ESPN has them, record which clubs stayed in the league.
#
#   ruby scripts/capture_espn_soccer.rb --league laliga --season 2025 --as-of YYYY-MM-DD [--refresh]
class EspnSoccerCapture
  ROOT = File.expand_path("..", __dir__)
  LEAGUES = {
    "laliga" => { "espn" => "esp.1", "clubs" => 20, "time_zone" => "Europe/Madrid" },
    "bundesliga" => { "espn" => "ger.1", "clubs" => 18, "time_zone" => "Europe/Berlin" },
    "ligue_1" => { "espn" => "fra.1", "clubs" => 18, "time_zone" => "Europe/Paris" },
    "serie_a" => { "espn" => "ita.1", "clubs" => 20, "time_zone" => "Europe/Rome" },
    # Women's clubs are separate ESPN teams from the men's EPL clubs that share their names.
    "wsl" => { "espn" => "eng.w.1", "clubs" => 12, "time_zone" => "Europe/London" },
    # Matches are spread over US time zones; Pacific time gives every US kickoff its local date.
    "nwsl" => { "espn" => "usa.nwsl", "clubs" => 16, "time_zone" => "America/Los_Angeles", "calendar_year" => true,
      "wikipedia_final" => "NWSL_Championship" }
  }.freeze
  WIKIPEDIA = "https://en.wikipedia.org/w/api.php?action=parse&prop=wikitext%7Crevid&format=json&formatversion=2&page=".freeze
  HEADERS = { "User-Agent" => "AthleteAceSeedCapture/1.0 (seed curation)", "Accept" => "application/json" }.freeze

  def initialize(league:, season:, as_of:, refresh: false)
    @league, @season, @as_of, @refresh = league, season, as_of, refresh
    @config = LEAGUES.fetch(league) { raise "Unknown league #{league}; add it to LEAGUES" }
    @site = "https://site.api.espn.com/apis/site/v2/sports/soccer/#{@config.fetch('espn')}"
    @standings = "https://site.api.espn.com/apis/v2/sports/soccer/#{@config.fetch('espn')}/standings"
    @core = "https://sports.core.api.espn.com/v2/sports/soccer/leagues/#{@config.fetch('espn')}"
    @cache = File.join(ROOT, "sources/.http-cache/espn_soccer")
    @http = HttpCapture::Client.new(cache_dir: @cache, cache_ext: ".body", refresh: refresh, headers: HEADERS, delay: 0.4, retries: 4, min_retry_after: 30,
      retry_on_error: true, backoff: ->(attempt) { [ 2**attempt, 30 ].min })
  end

  def label = @config["calendar_year"] ? @season.to_s : "#{@season}_#{@season + 1}"

  def fetch(url) = @http.get(url)

  def json(url) = @http.json(url)

  # ESPN kickoff times are UTC; dates are the league's local calendar days.
  def local_date(time)
    utc = Time.strptime(time, "%Y-%m-%dT%H:%M%z")
    previous, ENV["TZ"] = ENV["TZ"], @config.fetch("time_zone")
    utc.localtime.strftime("%Y-%m-%d")
  ensure
    ENV["TZ"] = previous
  end

  def table(season)
    url = "#{@standings}?season=#{season}"
    data = begin
      json(url)
    rescue RuntimeError => e
      raise unless e.message.end_with?("returned 404") || e.message.end_with?("returned 400")
      return [ url, nil ]
    end
    return [ url, nil ] unless data.key?("children")
    groups = data.fetch("children")
    raise "#{url} has #{groups.size} tables" unless groups.one?
    standings = groups.first.fetch("standings")
    return [ url, nil ] unless standings["season"] == season
    [ url, standings ]
  end

  def clubs
    url, standings = table(@season)
    raise "#{url} is not the #{@season} season" unless standings
    entries = standings.fetch("entries")
    raise "#{url} lists #{entries.size} clubs" unless entries.size == @config.fetch("clubs")
    entries.map do |entry|
      id = entry.dig("team", "id")
      detail = json("#{@site}/teams/#{id}").fetch("team")
      stats = entry.fetch("stats").to_h { [ it.fetch("name"), it["value"] ] }
      { "espn_id" => id, "espn_abbreviation" => detail.fetch("abbreviation"), "display_name" => detail.fetch("displayName"),
        "season_display_name" => entry.dig("team", "displayName"), "rank" => stats.fetch("rank").to_i,
        "played" => stats.fetch("gamesPlayed").to_i, "wins" => stats.fetch("wins").to_i, "draws" => stats.fetch("ties").to_i,
        "losses" => stats.fetch("losses").to_i, "goals_for" => stats.fetch("pointsFor").to_i,
        "goals_against" => stats.fetch("pointsAgainst").to_i, "points" => stats.fetch("points").to_i,
        "url" => "#{@site}/teams/#{id}", "standings_url" => url }
    end
  end

  # The following season's clubs, when ESPN has that table: membership evidence, not part of this season.
  def next_season
    url, standings = table(@season + 1)
    return nil unless standings
    { "season" => @config["calendar_year"] ? (@season + 1).to_s : "#{@season + 1}_#{@season + 2}", "url" => url, "clubs" => standings.fetch("entries").map { it.dig("team", "id") }.sort_by(&:to_i) }
  end

  # The league's clubs as ESPN lists them now: membership evidence when the following season has no table yet.
  def current_clubs
    url = "#{@site}/teams"
    { "url" => url, "clubs" => json(url).fetch("sports").first.fetch("leagues").first.fetch("teams").map { it.dig("team", "id") }.sort_by(&:to_i) }
  end

  # A club's season schedule; its regular-season matches unless postseason is asked for.
  # ESPN's site schedule omits abandoned matches; the core events list still has them, so
  # those are merged in (Ligue 1 2025–26: Nantes–Toulouse, awarded 0–0 by the LFP).
  def schedule(club, postseason: false)
    url = "#{@site}/teams/#{club.fetch('espn_id')}/schedule?season=#{@season}"
    data = json(url)
    raise "#{url} is season #{data.dig('requestedSeason', 'year')}" unless data.dig("requestedSeason", "year") == @season
    matches = data.fetch("events").select { (it.dig("seasonType", "id") || "1") == "1" ? !postseason : postseason }.map do |event|
      raise "#{event['id']} is season #{event.dig('season', 'year')}" unless event.dig("season", "year") == @season
      competition = event.fetch("competitions").first
      sides = competition.fetch("competitors").to_h { [ it.fetch("homeAway"), it.fetch("id") ] }
      { "id" => event.fetch("id"), "date" => local_date(event.fetch("date")), "status" => competition.dig("status", "type", "name"),
        "stage" => event.dig("seasonType", "name"),
        "neutral_site" => competition["neutralSite"] || false, "home" => sides.fetch("home"), "away" => sides.fetch("away"),
        "schedule_url" => url }
    end
    return matches if postseason

    seen = matches.to_h { [ it.fetch("id"), true ] }
    core_url = "#{@core}/seasons/#{@season}/teams/#{club.fetch('espn_id')}/events?limit=50"
    json(core_url).fetch("items").each do |item|
      id = item.fetch("$ref")[/\/events\/(\d+)/, 1] or next
      next if seen[id]
      event = json("#{@site}/summary?event=#{id}").fetch("header")
      next unless event.dig("season", "year") == @season
      competition = event.fetch("competitions").first
      status = competition.dig("status", "type", "name")
      next unless status == "STATUS_ABANDONED"
      sides = competition.fetch("competitors").to_h { [ it.fetch("homeAway"), it.fetch("id") ] }
      next unless sides.values.include?(club.fetch("espn_id"))
      matches << { "id" => id, "date" => local_date(competition.fetch("date")),
        "status" => status, "stage" => event.dig("season", "name"),
        "neutral_site" => competition["neutralSite"] || false, "home" => sides.fetch("home"), "away" => sides.fetch("away"),
        "schedule_url" => core_url }
      seen[id] = true
    end
    matches
  end

  def lineups(match)
    url = "#{@site}/summary?event=#{match.fetch('id')}"
    summary = json(url)
    header = summary.fetch("header")
    raise "#{url} is season #{header.dig('season', 'year')}" unless header.dig("season", "year") == @season
    competitors = header.fetch("competitions").first.fetch("competitors")
    sides = competitors.to_h { [ it.fetch("homeAway"), it.fetch("id") ] }
    raise "#{url} sides differ from the schedule" unless sides == match.slice("home", "away")
    score = competitors.to_h { [ it.fetch("homeAway"), it.fetch("score").to_i ] }
    appearances = summary.fetch("rosters").to_h do |side|
      players = side.fetch("roster")
      starters = players.count { it["starter"] }
      raise "#{url} lists #{starters} starters for #{side.dig('team', 'id')}" unless starters == 11
      played = players.select { it["starter"] || it["subbedIn"] }
      [ side.dig("team", "id"), played.map do |line|
        { "id" => line.dig("athlete", "id"), "starter" => line["starter"] == true, "jersey" => line["jersey"],
          "position" => line.dig("position", "abbreviation") }.compact
      end ]
    end
    raise "#{url} lineup teams differ" unless appearances.keys.sort == sides.values.sort
    venue = summary.dig("gameInfo", "venue") || {}
    match.merge("score" => score, "venue" => { "id" => venue["id"], "name" => venue["fullName"], "city" => venue.dig("address", "city") }.compact,
      "summary_url" => url, "appearances" => appearances)
  end

  def athlete(id)
    data = json("#{@core}/athletes/#{id}")
    raise "Athlete #{id} returned #{data['id']}" unless data.fetch("id") == id
    { "source_id" => id, "first_name" => data["firstName"], "last_name" => data["lastName"],
      "display_name" => data.fetch("displayName"), "birthdate" => data["dateOfBirth"]&.slice(0, 10),
      "photo_url" => data.dig("headshot", "href") }.compact
  end

  # ESPN's season totals for the players on each club's season roster listing.
  def season_totals(club)
    url = "#{@site}/teams/#{club.fetch('espn_id')}/roster?season=#{@season}"
    data = json(url)
    raise "#{url} is season #{data.dig('season', 'year')}" unless data.dig("season", "year") == @season
    players = data.fetch("athletes").filter_map do |athlete|
      general = athlete.dig("statistics", "splits", "categories")&.find { it.fetch("name") == "general" } or next
      stats = general.fetch("stats").to_h { [ it.fetch("name"), it["value"].to_i ] }
      { "id" => athlete.fetch("id"), "appearances" => stats.fetch("appearances"), "sub_ins" => stats.fetch("subIns") }
    end
    { "url" => url, "listed" => data.fetch("athletes").size, "players" => players }
  end

  # Playoff matches and the final's winner, with Wikipedia's list of finals as a second source for the champion.
  def postseason(table)
    matches = table.flat_map { schedule(it, postseason: true) }.group_by { it.fetch("id") }.map do |id, copies|
      views = copies.map { it.except("schedule_url") }.uniq
      raise "Schedules disagree about playoff match #{id}" unless views.one?
      views.first
    end.sort_by { [ it.fetch("date"), it.fetch("id").to_i ] }
    finals = matches.select { it.fetch("stage").to_s.include?("Championship") }
    raise "#{finals.size} finals" unless finals.one?
    summary = json("#{@site}/summary?event=#{finals.first.fetch('id')}").dig("header", "competitions").first.fetch("competitors")
    winner = summary.find { it["winner"] }.fetch("id")
    page = json(WIKIPEDIA + @config.fetch("wikipedia_final")).fetch("parse")
    row = page.fetch("wikitext")[/season\|#{@season}\]\]\}\}\s*\n\|\s*\[\[([^\]|]+)/, 1] or raise "No #{@season} row in Wikipedia's #{@config['wikipedia_final']}"
    { "matches" => matches.map { it.except("schedule_url") }, "final" => finals.first.fetch("id"), "champion_espn_id" => winner,
      "wikipedia" => { "url" => "https://en.wikipedia.org/wiki/#{@config.fetch('wikipedia_final')}", "revision" => page.fetch("revid"), "winner" => row } }
  end

  def run
    table = clubs
    matches = table.flat_map { schedule(it) }.group_by { it.fetch("id") }.map do |id, copies|
      views = copies.map { it.except("schedule_url") }.uniq
      raise "Schedules disagree about match #{id}: #{views.inspect}" unless views.one?
      raise "Match #{id} is in #{copies.size} schedules" unless copies.size == 2
      copies.find { it.fetch("schedule_url").include?("/teams/#{it.fetch('home')}/") } || copies.first
    end
    expected = table.size * (table.size - 1)
    raise "#{matches.size} matches, not #{expected}" unless matches.size == expected
    # STATUS_ABANDONED counts when the league awarded a result and ESPN still has lineups
    # (Ligue 1 2025–26 Nantes–Toulouse). Other non-full-time statuses remain unfinished.
    unfinished = matches.reject { %w[STATUS_FULL_TIME STATUS_ABANDONED].include?(it.fetch("status")) }
    raise "Unfinished matches: #{unfinished.map { it.slice('id', 'status') }.inspect}" if unfinished.any?
    matches = matches.sort_by { [ it.fetch("date"), it.fetch("id").to_i ] }.map { lineups(it) }
    ids = matches.flat_map { it.fetch("appearances").values.flatten.map { it.fetch("id") } }.uniq.sort_by(&:to_i)
    document = {
      "provider" => "espn", "league" => @league, "espn_league" => @config.fetch("espn"), "season" => label, "as_of" => @as_of,
      "meaning" => "Every player who started or came on as a substitute in at least one #{@config['calendar_year'] ? "#{@season} regular-season" : "#{@season}–#{(@season + 1) % 100} league"} match for the club, from ESPN's lineups for all #{matches.size} matches. Players who moved clubs during the season are listed by each club they played for. Unused substitutes and players who never got into a match are absent#{'; playoff matches are not counted' if @config['calendar_year']}.",
      "clubs" => table, "next_season" => next_season, "current_clubs" => current_clubs,
      "postseason" => (postseason(table) if @config["wikipedia_final"]), "matches" => matches, "players" => ids.map { athlete(it) },
      "season_totals" => table.to_h { [ it.fetch("espn_id"), season_totals(it) ] }
    }
    path = File.join(ROOT, "sources/soccer_leagues/#{@league}/#{label}/season.json")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.pretty_generate(document) + "\n")
    puts({ league: @league, season: label, clubs: table.size, matches: matches.size, players: ids.size,
      next_season_clubs: document.dig("next_season", "clubs")&.size }.to_json)
  end
end

if $PROGRAM_NAME == __FILE__
  option = ->(flag) { ARGV.index(flag)&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) } }
  league = option.("--league")
  as_of = option.("--as-of")
  season = option.("--season").to_i
  refresh = ARGV.delete("--refresh")
  unless league && as_of&.match?(/\A\d{4}-\d{2}-\d{2}\z/) && season > 1990 && ARGV.empty?
    abort "Usage: ruby scripts/capture_espn_soccer.rb --league laliga --season 2025 --as-of YYYY-MM-DD [--refresh]"
  end
  EspnSoccerCapture.new(league: league, season: season, as_of: as_of, refresh: refresh).run
end
