# Resolves the private micharisma_seeders library across checkout layouts so
# scripts in athlete_ace_data can run both from the AthleteAce submodule and
# from a standalone checkout.
module SeedersLoader
  ROOT = File.expand_path("../..", __dir__)

  module_function

  def load!
    return true if defined?(MICharismaSeeders)

    if (override = ENV["MICHARISMA_SEEDERS_PATH"]) && !override.empty?
      candidates = [
        override,
        File.join(override, "micharisma_seeders.rb"),
        File.join(override, "lib/micharisma_seeders.rb")
      ]
      hit = candidates.find { |path| File.file?(path) }
      raise LoadError, "MICHARISMA_SEEDERS_PATH=#{override.inspect} does not point to micharisma_seeders" unless hit

      return require(File.expand_path(hit))
    end

    begin
      require "micharisma_seeders"
      return true
    rescue LoadError
      # Fall through to workspace layouts.
    end

    candidates = [
      File.expand_path("../../../lib/micharisma_seeders/lib/micharisma_seeders.rb", ROOT),
      File.expand_path("../AthleteAce/lib/micharisma_seeders/lib/micharisma_seeders.rb", ROOT),
      File.expand_path("../micharisma_seeders/lib/micharisma_seeders.rb", ROOT)
    ]
    hit = candidates.find { |path| File.file?(path) }
    raise LoadError, "Cannot locate micharisma_seeders; set MICHARISMA_SEEDERS_PATH to its repo or lib directory" unless hit

    require(hit)
  end
end

SeedersLoader.load!
