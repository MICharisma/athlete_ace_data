require "date"
require "fileutils"
require "json"
require_relative "lib/http_capture"
require_relative "lib/world_cup_edition"

# Captures a FIFA World Cup (men's or women's) from ESPN.
#
# --league fifa.world (default) or fifa.wwc selects the edition: source directory,
# Wikipedia finals page, confederation evidence, and tournament size.
#
# --season YEAR: every match of the tournament with its match sheets. A World
# Cup match sheet lists a team's whole registered squad (starters, substitutes
# who came on and unused substitutes), so the union of a team's sheets is its
# tournament squad; each team's ESPN roster listing is captured to check it.
#
# --champions: the winner of every tournament's final from ESPN's season
# scoreboards, and Wikipedia's list of finals as a second source.
#
#   ruby scripts/capture_world_cup.rb --season 2026 --as-of YYYY-MM-DD [--refresh]
#   ruby scripts/capture_world_cup.rb --league fifa.wwc --season 2023 --as-of YYYY-MM-DD
#   ruby scripts/capture_world_cup.rb --league fifa.wwc --champions --as-of YYYY-MM-DD
class WorldCupCapture
  SITE = WorldCupEdition::SITE
  HEADERS = { "User-Agent" => "AthleteAceSeedCapture/1.0 (seed curation)", "Accept" => "application/json" }.freeze

  def initialize(edition:, as_of:, refresh: false)
    @edition, @as_of, @refresh = edition, as_of, refresh
    @slug = edition.fetch("slug")
    @root = File.expand_path("..", __dir__)
    @sources = File.join(@root, edition.fetch("sources"))
    @cache = File.join(@root, edition.fetch("http_cache"))
    @core = "https://sports.core.api.espn.com/v2/sports/soccer/leagues/#{edition.fetch('core_league')}"
    @http = HttpCapture::Client.new(cache_dir: @cache, cache_ext: ".body", refresh: refresh, headers: HEADERS, delay: 0.4, retries: 4, min_retry_after: 30)
  end

  def fetch(url) = @http.get(url)

  def json(url) = @http.json(url)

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

  def season_config(season)
    @edition.fetch("seasons").fetch(season.to_s) { raise "Edition #{@slug} has no season config for #{season}" }
  end

  def tournament(season)
    config = season_config(season)
    calendar_url = "#{SITE}/#{@slug}/scoreboard?dates=#{config.fetch('calendar_probe')}"
    league = json(calendar_url).fetch("leagues").first
    raise "#{calendar_url} is season #{league.dig('season', 'year')}" unless league.dig("season", "year") == season
    entries = league.fetch("calendar").first.fetch("entries")
    # Prefer the first stage's start through the last stage's end when the
    # calendar pads with months outside the match schedule (women's 2023).
    days = (Date.parse(entries.first.fetch("startDate")[0, 10])..Date.parse(entries.last.fetch("endDate")[0, 10])).to_a
    events = days.flat_map { json("#{SITE}/#{@slug}/scoreboard?dates=#{it.strftime('%Y%m%d')}").fetch("events") }.uniq { it.fetch("id") }
    matches = events.sort_by { [ it.fetch("date"), it.fetch("id").to_i ] }.map { match(it.fetch("id"), season) }
    raise "#{season}: expected #{config.fetch('match_count')} matches, got #{matches.size}" unless matches.size == config.fetch("match_count")

    teams = tournament_teams(matches, config)
    ids = teams.map { it.fetch("espn_id") }
    listings = ids.to_h { |id| [ id, "#{SITE}/#{@slug}/teams/#{id}/roster?season=#{season}" ] }
    rosters = listings.transform_values { |url| { "url" => url, "athlete_ids" => json(url).fetch("athletes").map { it.fetch("id") }.sort_by(&:to_i) } }
    details = listings.values.flat_map { |url| json(url).fetch("athletes").map { athlete(it, url) } }.group_by { it.fetch("source_id") }
    confederations = @edition.fetch("confederations").transform_values { team_list(it) }
    hosts = @edition.fetch("hosts_evidence").transform_values { team_list(it) }
    players = matches.flat_map { it.fetch("squads").values.flatten.map { it.fetch("id") } }.uniq.sort_by(&:to_i)
    document = {
      "provider" => "espn", "league" => @slug, "season" => season.to_s, "as_of" => @as_of, "calendar_url" => calendar_url,
      "meaning" => "Each team's #{season} World Cup squad: every player on its match sheets, which list the whole registered squad for every match. Appearances count matches started or entered as a substitute.",
      "teams" => teams, "matches" => matches, "team_rosters" => rosters,
      "confederations" => confederations, "host_confederation_evidence" => hosts,
      "players" => players.map { |id| details.fetch(id) { [ core_athlete(id) ] }.uniq.then { it.one? ? it.first : raise("Listings disagree about athlete #{id}") } }
    }
    write(File.join(@sources, season.to_s, "tournament.json"), document)
    puts({ league: @slug, season: season, teams: teams.size, matches: matches.size, players: players.size }.to_json)
  end

  # Men's current tournaments list every participant on ESPN's teams endpoint.
  # Past women's tournaments do not: derive the field from match competitors.
  def tournament_teams(matches, config)
    case @edition.fetch("teams_from")
    when "league_list"
      teams_url = "#{SITE}/#{@slug}/teams"
      teams = json(teams_url).fetch("sports").first.fetch("leagues").first.fetch("teams").map do |entry|
        team = entry.fetch("team")
        { "espn_id" => team.fetch("id"), "display_name" => team.fetch("displayName"), "abbreviation" => team.fetch("abbreviation"),
          "url" => "#{SITE}/#{@slug}/teams/#{team.fetch('id')}" }
      end
      raise "#{@slug} teams list has #{teams.size}, expected #{config.fetch('team_count')}" unless teams.size == config.fetch("team_count")
      teams
    when "match_competitors"
      by_id = {}
      matches.each do |match|
        match.fetch("competitors").each do |competitor|
          id = competitor.fetch("id")
          next if by_id[id]
          detail = json("#{SITE}/#{@slug}/teams/#{id}").fetch("team")
          by_id[id] = { "espn_id" => id, "display_name" => detail.fetch("displayName"), "abbreviation" => detail.fetch("abbreviation"),
            "url" => "#{SITE}/#{@slug}/teams/#{id}" }
        end
      end
      teams = by_id.values.sort_by { it.fetch("espn_id").to_i }
      raise "#{@slug} match field has #{teams.size} teams, expected #{config.fetch('team_count')}" unless teams.size == config.fetch("team_count")
      teams
    else
      raise "Unknown teams_from #{@edition['teams_from']}"
    end
  end

  def match(id, season)
    url = "#{SITE}/#{@slug}/summary?event=#{id}"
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
    url = "#{@core}/athletes/#{id}"
    data = json(url)
    raise "Athlete #{id} returned #{data['id']}" unless data.fetch("id") == id
    athlete(data, url)
  end

  def wikipedia_rows(page)
    wiki = @edition.fetch("wikipedia")
    text = page.fetch("wikitext")
    if (caption = wiki["table_caption"])
      match = text.match(/\{\| class="wikitable sortable plainrowheaders"\s*\n\|\+ #{Regexp.escape(caption)}.*?\n\|\}/m)
      raise "Wikipedia finals table #{caption.inspect} not found" unless match
      text = match[0]
    end
    rows = text.scan(wiki.fetch("row_pattern"))
    raise "Wikipedia's finals table has #{rows.size} rows" if rows.size < wiki.fetch("min_rows")
    names = wiki["name_to_code"] || {}
    rows.map do |year, winner|
      code = names.fetch(winner) { winner.match?(/\A[A-Z]{3}\z/) ? winner : raise("No FIFA code for Wikipedia winner #{winner.inspect}") }
      [ year, code ]
    end
  end

  def espn_final(year)
    url = "#{SITE}/#{@slug}/scoreboard?dates=#{year}"
    data = json(url)
    league = data.fetch("leagues").first
    if league.dig("season", "year") == year.to_i
      finals = data.fetch("events").select { it.dig("season", "slug") == "final" }
      return finalize_espn(url, finals.first) if finals.one?
      return nil if finals.empty? && year.to_i < 2000
    end

    # Past seasons whose bare year scoreboard is empty or wrong: walk calendar probes.
    probes = %w[0701 0715 0801 0815 0615 1125 1201]
    probes.each do |md|
      probe = "#{SITE}/#{@slug}/scoreboard?dates=#{year}#{md}"
      league = json(probe).fetch("leagues").first
      next unless league.dig("season", "year") == year.to_i
      final_entry = league.fetch("calendar").first.fetch("entries").find { it.fetch("label") == "Final" }
      next unless final_entry
      day = final_entry.fetch("startDate")[0, 10].delete("-")
      url = "#{SITE}/#{@slug}/scoreboard?dates=#{day}"
      finals = json(url).fetch("events").select { it.dig("season", "slug") == "final" }
      raise "#{url} has #{finals.size} finals" unless finals.size <= 1
      return finalize_espn(url, finals.first)
    end
    nil
  end

  def finalize_espn(url, final)
    return nil unless final
    competition = final.fetch("competitions").first
    won = competition.fetch("competitors").find { it["winner"] }
    { "url" => url, "event_id" => final.fetch("id"), "date" => final.fetch("date")[0, 10], "status" => competition.dig("status", "type", "name"),
      "winner_espn_id" => won.dig("team", "id"), "winner_abbreviation" => won.dig("team", "abbreviation"), "winner_name" => won.dig("team", "displayName"),
      "score" => competition.fetch("competitors").to_h { [ it.dig("team", "abbreviation"), it["score"] ] } }
  end

  # Tournament years and winners from Wikipedia's finals table; ESPN's final for each year where it has one.
  def champions
    wiki = @edition.fetch("wikipedia")
    page = json(wiki.fetch("api")).fetch("parse")
    tournaments = wikipedia_rows(page).map do |year, winner|
      espn = espn_final(year)
      season_url = "#{SITE}/#{@slug}/scoreboard?dates=#{year}"
      { "year" => year, "wikipedia_winner" => winner, "espn_final" => espn, "espn_season_url" => season_url }.compact
    end
    write(File.join(@sources, "champions.json"),
      { "as_of" => @as_of, "league" => @slug, "wikipedia" => { "url" => wiki.fetch("url"), "revision" => page.fetch("revid") },
        "tournaments" => tournaments })
    puts({ league: @slug, tournaments: tournaments.size, espn_finals: tournaments.count { it["espn_final"] } }.to_json)
  end
end

if $PROGRAM_NAME == __FILE__
  option = ->(flag) { ARGV.index(flag)&.then { |index| ARGV.delete_at(index); ARGV.delete_at(index) } }
  as_of = option.("--as-of")
  season = option.("--season")&.to_i
  league = option.("--league") || WorldCupEdition.default_slug
  champions = ARGV.delete("--champions")
  refresh = ARGV.delete("--refresh")
  unless as_of&.match?(/\A\d{4}-\d{2}-\d{2}\z/) && ARGV.empty? && (champions || season&.positive?)
    abort "Usage: ruby scripts/capture_world_cup.rb [--league fifa.world|fifa.wwc] (--season YEAR | --champions) --as-of YYYY-MM-DD [--refresh]"
  end
  capture = WorldCupCapture.new(edition: WorldCupEdition.fetch(league), as_of: as_of, refresh: refresh)
  champions ? capture.champions : capture.tournament(season)
end
