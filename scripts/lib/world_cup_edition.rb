# Shared FIFA World Cup edition config for men's (fifa.world) and women's
# (fifa.wwc) capture and build scripts. Parameterize by ESPN league slug and
# tournament size rather than copying the scripts.
module WorldCupEdition
  SITE = "https://site.api.espn.com/apis/site/v2/sports/soccer".freeze

  EDITIONS = {
    "fifa.world" => {
      "slug" => "fifa.world",
      "label" => "men",
      "sources" => "sources/world_cup",
      "yaml" => "yaml/world_cup.yaml",
      "http_cache" => "sources/.http-cache/world_cup",
      "core_league" => "fifa.world",
      "source_note" => "ESPN's FIFA World Cup data with reviewed identities in sources/world_cup.",
      "wikipedia" => {
        "page" => "List_of_FIFA_World_Cup_finals",
        "url" => "https://en.wikipedia.org/wiki/List_of_FIFA_World_Cup_finals",
        "api" => "https://en.wikipedia.org/w/api.php?action=parse&page=List_of_FIFA_World_Cup_finals&prop=wikitext%7Crevid&format=json&formatversion=2",
        "row_pattern" => /^!\s*scope="row"[^\n]*\[\[(\d{4}) FIFA World Cup\|\d{4}\]\]\s*\n\|[^\n]*\{\{fb-rt\|([A-Z]{3})/,
        "min_rows" => 20
      },
      "confederations" => {
        "UEFA" => "fifa.worldq.uefa", "CONMEBOL" => "fifa.worldq.conmebol", "CONCACAF" => "fifa.worldq.concacaf",
        "CAF" => "fifa.worldq.caf", "AFC" => "fifa.worldq.afc", "OFC" => "fifa.worldq.ofc"
      },
      "hosts_evidence" => { "CONCACAF" => "concacaf.nations.league" },
      "teams_from" => "league_list",
      "membership_from" => "espn_evidence",
      "seasons" => {
        "2026" => { "squad_size" => 26, "match_count" => 104, "team_count" => 48, "calendar_probe" => "20260611" }
      }
    },
    "fifa.wwc" => {
      "slug" => "fifa.wwc",
      "label" => "women",
      "sources" => "sources/world_cup_women",
      "yaml" => "yaml/world_cup_women.yaml",
      "http_cache" => "sources/.http-cache/world_cup_women",
      "core_league" => "fifa.wwc",
      "source_note" => "ESPN's FIFA Women's World Cup data with reviewed identities in sources/world_cup_women.",
      "wikipedia" => {
        "page" => "List_of_FIFA_Women's_World_Cup_finals",
        "url" => "https://en.wikipedia.org/wiki/List_of_FIFA_Women%27s_World_Cup_finals",
        "api" => "https://en.wikipedia.org/w/api.php?action=parse&page=List_of_FIFA_Women%27s_World_Cup_finals&prop=wikitext%7Crevid&format=json&formatversion=2",
        "table_caption" => "List of FIFA Women's World Cup finals",
        "row_pattern" => /\[\[(\d{4}) FIFA Women.?s World Cup\|\d{4}\]\].*?\{\{fbw-rt\|([^}]+)\}\}/m,
        "min_rows" => 9,
        "name_to_code" => {
          "United States" => "USA", "USA" => "USA", "Norway" => "NOR", "Germany" => "GER",
          "Japan" => "JPN", "ESP" => "ESP", "Spain" => "ESP"
        }
      },
      # ESPN publishes women's World Cup qualifying team lists only for UEFA.
      # Other confederations are reviewed on each team in teams.json.
      "confederations" => { "UEFA" => "fifa.wworldq.uefa" },
      "hosts_evidence" => {},
      "teams_from" => "match_competitors",
      "membership_from" => "reviewed",
      "seasons" => {
        "2023" => { "squad_size" => 23, "match_count" => 64, "team_count" => 32, "calendar_probe" => "20230720" }
      }
    }
  }.freeze

  module_function

  def fetch(slug)
    edition = EDITIONS[slug]
    raise ArgumentError, "Unknown World Cup league slug #{slug.inspect}; expected one of #{EDITIONS.keys.join(", ")}" unless edition
    edition
  end

  def default_slug = "fifa.world"
end
