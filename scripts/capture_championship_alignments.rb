require "date"
require "fileutils"
require "json"
require "net/http"
require "optparse"

class ChampionshipAlignmentCapture
  ROOT = File.expand_path("..", __dir__)
  # Championship years. No Stanley Cup was awarded in 2005: the 2004-05 season was cancelled.
  WINDOWS = { "NBA" => (2001..2025).to_a, "NFL" => (2001..2025).to_a, "NHL" => (2001..2025).to_a - [ 2005 ], "MLB" => (2000..2025).to_a }.freeze
  # ESPN omits season.year from these NBA listings; teams that existed only
  # in that season confirm the response is historical, not current.
  SEASON_MARKERS = { [ "NBA", 2001 ] => [ "Vancouver Grizzlies" ], [ "NBA", 2002 ] => [ "Memphis Grizzlies", "Charlotte Hornets" ] }.freeze

  def initialize(as_of:, leagues: %w[NBA NFL NHL MLB])
    @as_of = Date.iso8601(as_of).iso8601
    @cache = {}
    @output = File.join(ROOT, "sources/championship_history")
    @leagues = leagues
  end

  def call
    FileUtils.mkdir_p(@output)
    @leagues.each do |league|
      path = File.join(@output, "#{league.downcase}_alignments.json")
      previous = File.file?(path) ? JSON.parse(File.read(path)) : nil
      kept = previous ? previous.fetch("seasons").to_h { [ it.fetch("start_year"), it ] } : {}
      seasons = WINDOWS.fetch(league).map do |awarded_year|
        start_year = league == "MLB" ? awarded_year : awarded_year - 1
        # The NHL's dated 2020-21 standings host is not always reachable;
        # that fixed-date listing is kept as first captured.
        next kept.fetch(start_year) if league == "NHL" && awarded_year == 2021 && kept.key?(start_year) && !reachable?("api-web.nhle.com")

        url, teams = case league
        when "NBA", "NFL" then espn(league, start_year)
        when "NHL" then awarded_year == 2021 ? nhl(awarded_year) : espn(league, start_year)
        when "MLB" then mlb(start_year)
        end
        expected = expected_teams(league, start_year)
        raise "#{league} #{start_year}: expected #{expected} distinct teams" unless teams.size == expected && teams.map { |team| team.fetch("source_id") }.uniq.size == expected

        season = { "start_year" => start_year, "label" => %w[NBA NHL].include?(league) ? "#{start_year}_#{start_year + 1}" : start_year.to_s,
          "url" => url, "teams" => teams.sort_by { |team| team.fetch("source_id") } }
        # A season captured earlier keeps its entry and capture date when the
        # source still returns the same listing; a changed listing stops the run.
        if (earlier = kept[start_year])
          # Earlier NBA, NFL and MLB captures did not repeat the provider ID beside an equal source ID.
          comparable = season.fetch("teams").map { |team| earlier.fetch("teams").first.key?("provider_team_id") ? team : team.except("provider_team_id") }
          raise "#{league} #{start_year} listing changed since #{earlier.fetch('as_of', previous.fetch('as_of'))}" unless earlier.fetch("url") == season.fetch("url") && earlier.fetch("teams") == comparable
          next earlier
        end
        previous ? season.merge("as_of" => @as_of) : season
      end
      document = { "league" => league, "as_of" => previous ? previous.fetch("as_of") : @as_of,
        "meaning" => "Complete annual league/conference/division classification. No player roster, game participation, or exact affiliation dates are asserted.", "seasons" => seasons }
      File.write(path, JSON.pretty_generate(document) + "\n")
      puts "#{league}: #{seasons.size} seasons, #{seasons.sum { |season| season.fetch('teams').size }} annual teams"
    end
  end

  private

  def expected_teams(league, start_year)
    case league
    when "NFL" then start_year < 2002 ? 31 : 32
    when "NHL" then start_year < 2017 ? 30 : start_year < 2021 ? 31 : 32
    when "NBA" then start_year < 2004 ? 29 : 30
    else 30
    end
  end

  def get(url)
    uri = URI(url)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) do |http|
      http.get(uri.request_uri, "User-Agent" => "Mozilla/5.0", "Accept" => "application/json")
    end
    raise "HTTP #{response.code}: #{url}" unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  end

  def reachable?(host)
    Net::HTTP.start(host, 443, use_ssl: true, open_timeout: 10, read_timeout: 10) { |http| http.head("/").is_a?(Net::HTTPResponse) }
  rescue StandardError
    false
  end

  # ESPN's season-specific team record names the team and its division
  # group, whose parent is the conference.
  def core_team(sport, league, year, id)
    team = cached("https://sports.core.api.espn.com/v2/sports/#{sport}/leagues/#{league.downcase}/seasons/#{year}/teams/#{id}?lang=en&region=us")
    division = cached(team.fetch("groups").fetch("$ref"))
    conference = cached(division.fetch("parent").fetch("$ref"))
    { "name" => team.fetch("displayName"), "abbreviation" => team.fetch("abbreviation"), "division" => division.fetch("name"),
      "conference" => conference.fetch("name"), "division_is_conference" => division["isConference"] }
  end

  def cached(url)
    url = url.sub(/\Ahttp:/, "https:")
    @cache[url] ||= get(url)
  end

  def espn(league, start_year)
    sport = { "NBA" => "basketball", "NFL" => "football", "NHL" => "hockey" }.fetch(league)
    year = league == "NFL" ? start_year : start_year + 1
    url = "https://site.web.api.espn.com/apis/v2/sports/#{sport}/#{league.downcase}/standings?season=#{year}&level=3"
    data = get(url)
    markers = SEASON_MARKERS[[ league, year ]]
    # Older NHL listings stop at the conferences; each team's division then
    # comes from ESPN's season-specific team record.
    teams = data.fetch("children").flat_map do |conference|
      divisions = conference.fetch("children", [])
      groups = divisions.empty? ? [ [ nil, conference.fetch("standings").fetch("entries") ] ] : divisions.map { [ it, it.fetch("standings", {}).fetch("entries", []) ] }
      groups.flat_map do |division, entries|
        entries.map do |entry|
          team = entry.fetch("team")
          abbreviation = team.fetch("abbreviation")
          abbreviation = { "LA" => "LAK", "NJ" => "NJD", "SJ" => "SJS", "TB" => "TBL", "UTAH" => "UTA" }.fetch(abbreviation, abbreviation) if league == "NHL"
          division_name = if division
            division.fetch("name")
          else
            raise "#{league} #{year} listing has no divisions: #{url}" unless league == "NHL"

            core = core_team(sport, league, year, team.fetch("id"))
            raise "#{league} #{year} team #{team.fetch('id')} has no division record" if core.fetch("division_is_conference")
            raise "#{league} #{year} team #{team.fetch('id')} conference differs" unless core.fetch("conference") == conference.fetch("name")
            core.fetch("division")
          end
          { "source_id" => league == "NHL" ? abbreviation : team.fetch("id"), "provider_team_id" => team.fetch("id"),
            "name" => team.fetch("displayName"), "abbreviation" => abbreviation,
            "conference" => conference.fetch("name"), "division" => division_name }
        end
      end
    end
    if data.dig("season", "year") || data.dig("children", 0, "standings", "season")
      echoed = data.dig("season", "year") || data.dig("children", 0, "standings", "season")
      raise "Wrong #{league} season: #{url}" unless echoed == year
    elsif markers
      raise "#{league} #{year} listing lacks #{markers.join(', ')}: #{url}" unless (markers - teams.map { |team| team.fetch("name") }).empty?
    else
      # No echoed season: every team's name and classification must match
      # ESPN's season-specific team records.
      teams.each do |team|
        core = core_team(sport, league, year, team.fetch("provider_team_id"))
        unless core.values_at("name", "conference", "division") == team.values_at("name", "conference", "division")
          raise "#{league} #{year} listing disagrees with the season's team record for #{team.fetch('name')}: #{url}"
        end
      end
    end
    [ url, teams ]
  end

  def nhl(year)
    date = "#{year}-05-20"
    url = "https://api-web.nhle.com/v1/standings/#{date}"
    teams = get(url).fetch("standings").map do |team|
      raise "Wrong NHL season: #{url}" unless team.fetch("seasonId") == (year - 1) * 10000 + year

      { "source_id" => team.fetch("teamAbbrev").fetch("default"), "name" => team.fetch("teamName").fetch("default"),
        "abbreviation" => team.fetch("teamAbbrev").fetch("default"), "conference" => team["conferenceName"], "division" => team.fetch("divisionName") }
    end
    [ url, teams ]
  end

  def mlb(year)
    url = "https://statsapi.mlb.com/api/v1/teams?sportId=1&season=#{year}"
    teams = get(url).fetch("teams").map do |team|
      raise "Wrong MLB season: #{url}" unless team.fetch("season") == year

      { "source_id" => team.fetch("id").to_s, "name" => team.fetch("name"), "abbreviation" => team.fetch("abbreviation"),
        "conference" => team.fetch("league").fetch("name"), "division" => team.fetch("division").fetch("name") }
    end
    [ url, teams ]
  end
end

if $PROGRAM_NAME == __FILE__
  options = {}
  OptionParser.new do |parser|
    parser.on("--as-of DATE") { |value| options[:as_of] = value }
    parser.on("--leagues LIST", Array) { |value| options[:leagues] = value }
  end.parse!
  abort "Usage: ruby scripts/capture_championship_alignments.rb --as-of YYYY-MM-DD [--leagues NBA,NFL,NHL,MLB]" unless options[:as_of] && ARGV.empty? && (options.fetch(:leagues, []) - %w[NBA NFL NHL MLB]).empty?
  ChampionshipAlignmentCapture.new(**options).call
end
