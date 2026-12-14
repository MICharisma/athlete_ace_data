require "date"
require "digest"
require "fileutils"
require "json"
require "net/http"
require "uri"

# Captures the men's FIFA World Cup from ESPN.
#
# --season 2026: every match of the tournament with its match sheets. A World
# Cup match sheet lists a team's whole registered squad (starters, substitutes
# who came on and unused substitutes), so the union of a team's sheets is its
# tournament squad; each team's ESPN roster listing is captured to check it.
# The confederation of each team comes from ESPN's team lists for the six
# confederations' World Cup qualifying competitions; the hosts, who did not
# qualify, from the CONCACAF Nations League.
#
# --champions: the winner of every tournament's final from ESPN's season
# scoreboards, and Wikipedia's list of World Cup finals as a second source.
#
#   ruby scripts/capture_world_cup.rb --season 2026 --as-of YYYY-MM-DD [--refresh]
#   ruby scripts/capture_world_cup.rb --champions --as-of YYYY-MM-DD [--refresh]
class WorldCupCapture
  ROOT = File.expand_path("..", __dir__)
  SITE = "https://site.api.espn.com/apis/site/v2/sports/soccer".freeze
  CORE = "https://sports.core.api.espn.com/v2/sports/soccer/leagues/fifa.world".freeze
  WIKIPEDIA = "https://en.wikipedia.org/w/api.php?action=parse&page=List_of_FIFA_World_Cup_finals&prop=wikitext%7Crevid&format=json&formatversion=2".freeze
  CONFEDERATIONS = {
    "UEFA" => "fifa.worldq.uefa", "CONMEBOL" => "fifa.worldq.conmebol", "CONCACAF" => "fifa.worldq.concacaf",
    "CAF" => "fifa.worldq.caf", "AFC" => "fifa.worldq.afc", "OFC" => "fifa.worldq.ofc"
  }.freeze
  HOSTS_EVIDENCE = { "CONCACAF" => "concacaf.nations.league" }.freeze
  HEADERS = { "User-Agent" => "AthleteAceSeedCapture/1.0 (seed curation)", "Accept" => "application/json" }.freeze

  def initialize(as_of:, refresh: false)
    @as_of, @refresh = as_of, refresh
    @cache = File.join(ROOT, "sources/.http-cache/world_cup")
  end

  def fetch(url)
    cache = File.join(@cache, "#{Digest::SHA256.hexdigest(url)}.body")
    return File.read(cache, encoding: "UTF-8") if File.file?(cache) && !@refresh

    attempts = 0
    begin
      sleep 0.4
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
    FileUtils.mkdir_p(@cache)
    File.write(cache, body)
    body
  end

  def json(url) = JSON.parse(fetch(url))

  def write(path, document)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.pretty_generate(document) + "\n")
  end

  def team_list(league)
    url = "#{SITE}/#{league}/teams?limit=300"
    entry = json(url).fetch("sports").first.fetch("leagues").first
    { "url" => url, "competition" => entry.fetch("name"), "season" => entry.dig("season", "year"),
      "team_ids" => entry.fetch("teams").map { it.dig("team", "id") }.sort_by(&:to_i) }
  end

  def tournament(season)
    teams_url = "#{SITE}/fifa.world/teams"
    teams = json(teams_url).fetch("sports").first.fetch("leagues").first.fetch("teams").map do |entry|
      team = entry.fetch("team")
      { "espn_id" => team.fetch("id"), "display_name" => team.fetch("displayName"), "abbreviation" => team.fetch("abbreviation"),
        "url" => "#{SITE}/fifa.world/teams/#{team.fetch('id')}" }
    end
    calendar_url = "#{SITE}/fifa.world/scoreboard?dates=#{season}0611"
    league = json(calendar_url).fetch("leagues").first
    raise "#{calendar_url} is season #{league.dig('season', 'year')}" unless league.dig("season", "year") == season
    entries = league.fetch("calendar").first.fetch("entries")
    days = (Date.parse(entries.first.fetch("startDate")[0, 10])..Date.parse(entries.last.fetch("endDate")[0, 10])).to_a
    events = days.flat_map { json("#{SITE}/fifa.world/scoreboard?dates=#{it.strftime('%Y%m%d')}").fetch("events") }.uniq { it.fetch("id") }
    matches = events.sort_by { [ it.fetch("date"), it.fetch("id").to_i ] }.map { match(it.fetch("id"), season) }
    ids = teams.map { it.fetch("espn_id") }
    listings = ids.to_h { |id| [ id, "#{SITE}/fifa.world/teams/#{id}/roster?season=#{season}" ] }
    rosters = listings.transform_values { |url| { "url" => url, "athlete_ids" => json(url).fetch("athletes").map { it.fetch("id") }.sort_by(&:to_i) } }
    # Names and birthdates from the roster listings, since ESPN's per-athlete endpoint takes seconds a request;
    # it is used only for players on match sheets whom no listing has.
    details = listings.values.flat_map { |url| json(url).fetch("athletes").map { athlete(it, url) } }.group_by { it.fetch("source_id") }
    confederations = CONFEDERATIONS.transform_values { team_list(it) }
    hosts = HOSTS_EVIDENCE.transform_values { team_list(it) }
    players = matches.flat_map { it.fetch("squads").values.flatten.map { it.fetch("id") } }.uniq.sort_by(&:to_i)
    document = {
      "provider" => "espn", "season" => season.to_s, "as_of" => @as_of, "calendar_url" => calendar_url,
      "meaning" => "Each team's #{season} World Cup squad: every player on its match sheets, which list the whole registered squad for every match. Appearances count matches started or entered as a substitute.",
      "teams" => teams, "matches" => matches, "team_rosters" => rosters,
      "confederations" => confederations, "host_confederation_evidence" => hosts,
      "players" => players.map { |id| details.fetch(id) { [ core_athlete(id) ] }.uniq.then { it.one? ? it.first : raise("Listings disagree about athlete #{id}") } }
    }
    write(File.join(ROOT, "sources/world_cup/#{season}/tournament.json"), document)
    puts({ season: season, teams: teams.size, matches: matches.size, players: players.size }.to_json)
  end

  def match(id, season)
    url = "#{SITE}/fifa.world/summary?event=#{id}"
    summary = json(url)
    header = summary.fetch("header")
    raise "#{url} is season #{header.dig('season', 'year')}" unless header.dig("season", "year") == season
    competition = header.fetch("competitions").first
    competitors = competition.fetch("competitors")
    squads = summary.fetch("rosters").to_h do |side|
      lines = side.fetch("roster")
      raise "#{url} lists #{lines.count { it['starter'] }} starters for #{side.dig('team', 'id')}" unless lines.count { it["starter"] } == 11
      [ side.dig("team", "id"), lines.map do |line|
        { "id" => line.dig("athlete", "id"), "starter" => line["starter"] == true, "subbed_in" => line["subbedIn"] == true,
          "jersey" => line["jersey"], "position" => line.dig("position", "abbreviation") }.compact
      end ]
    end
    raise "#{url} squads are for other teams" unless squads.keys.sort == competitors.map { it.fetch("id") }.sort
    venue = summary.dig("gameInfo", "venue") || {}
    { "id" => id, "kickoff" => competition.fetch("date"), "stage" => header.dig("season", "name"),
      "status" => competition.dig("status", "type", "name"),
      "competitors" => competitors.map { it.slice("id", "homeAway", "score", "winner", "shootoutScore").compact },
      "venue" => { "id" => venue["id"], "name" => venue["fullName"], "city" => venue.dig("address", "city"), "country" => venue.dig("address", "country") }.compact,
      "summary_url" => url, "squads" => squads }
  end

  def athlete(data, url)
    { "source_id" => data.fetch("id"), "first_name" => data["firstName"], "last_name" => data["lastName"],
      "display_name" => data.fetch("displayName"), "birthdate" => data["dateOfBirth"]&.slice(0, 10), "listing_url" => url }.compact
  end

  def core_athlete(id)
    url = "#{CORE}/athletes/#{id}"
    data = json(url)
    raise "Athlete #{id} returned #{data['id']}" unless data.fetch("id") == id
    athlete(data, url)
  end

  # Tournament years and winners from Wikipedia's finals table; ESPN's final for each year where it has one.
  def champions
    page = json(WIKIPEDIA).fetch("parse")
    rows = page.fetch("wikitext").scan(/^!\s*scope="row"[^\n]*\[\[(\d{4}) FIFA World Cup\|\d{4}\]\]\s*\n\|[^\n]*\{\{fb-rt\|([A-Z]{3})/)
    raise "Wikipedia's finals table has #{rows.size} rows" if rows.size < 20
    tournaments = rows.map do |year, winner|
      url = "#{SITE}/fifa.world/scoreboard?dates=#{year}"
      data = json(url)
      league = data.fetch("leagues").first
      raise "#{url} is season #{league.dig('season', 'year')}" unless league.dig("season", "year") == year.to_i
      finals = data.fetch("events").select { it.dig("season", "slug") == "final" }
      if finals.empty? && year.to_i >= 2026
        day = league.fetch("calendar").first.fetch("entries").find { it.fetch("label") == "Final" }.fetch("startDate")[0, 10].delete("-")
        url = "#{SITE}/fifa.world/scoreboard?dates=#{day}"
        finals = json(url).fetch("events").select { it.dig("season", "slug") == "final" }
      end
      raise "#{url} has #{finals.size} finals" if finals.size > 1
      espn = finals.first&.then do |final|
        competition = final.fetch("competitions").first
        won = competition.fetch("competitors").find { it["winner"] }
        { "url" => url, "event_id" => final.fetch("id"), "date" => final.fetch("date")[0, 10], "status" => competition.dig("status", "type", "name"),
          "winner_espn_id" => won.dig("team", "id"), "winner_abbreviation" => won.dig("team", "abbreviation"), "winner_name" => won.dig("team", "displayName"),
          "score" => competition.fetch("competitors").to_h { [ it.dig("team", "abbreviation"), it["score"] ] } }
      end
      { "year" => year, "wikipedia_winner" => winner, "espn_final" => espn, "espn_season_url" => url }.compact
    end
    write(File.join(ROOT, "sources/world_cup/champions.json"),
      { "as_of" => @as_of, "wikipedia" => { "url" => "https://en.wikipedia.org/wiki/List_of_FIFA_World_Cup_finals", "revision" => page.fetch("revid") },
        "tournaments" => tournaments })
    puts({ tournaments: tournaments.size, espn_finals: tournaments.count { it["espn_final"] } }.to_json)
  end
end

if $PROGRAM_NAME == __FILE__
  option = ->(flag) { ARGV.index(flag)&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) } }
  as_of = option.("--as-of")
  season = option.("--season")&.to_i
  champions = ARGV.delete("--champions")
  refresh = ARGV.delete("--refresh")
  unless as_of&.match?(/\A\d{4}-\d{2}-\d{2}\z/) && ARGV.empty? && (champions || season&.positive?)
    abort "Usage: ruby scripts/capture_world_cup.rb (--season 2026 | --champions) --as-of YYYY-MM-DD [--refresh]"
  end
  capture = WorldCupCapture.new(as_of: as_of, refresh: refresh)
  champions ? capture.champions : capture.tournament(season)
end
