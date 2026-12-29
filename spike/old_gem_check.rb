# Does Moyasar's archived Ruby gem (moyasar 0.9.0, 2021-11-13) still work on current Ruby?
#
# Run (from the repo root):
#   gem install moyasar -v 0.9.0 --install-dir spike/out/gems --no-document
#   GEM_HOME=spike/out/gems GEM_PATH=spike/out/gems ruby spike/old_gem_check.rb
#
# Why (2026-12-30): a research agent read the gem's code and reported likely bugs. We only say
# so in public after we see them happen. Test key only; the key is never printed.

key = File.readlines(File.expand_path("../.env", __dir__))
          .map { |l| l[/\AMOYASAR_SECRET_KEY=(.*)\z/, 1] }.compact.first.to_s.strip
abort "STOP: need a sk_test_ key in .env" unless key.start_with?("sk_test_")

def check(name)
  result = yield
  puts "#{name}: OK -> #{result}"
rescue Exception => e # rubocop:disable Lint/RescueException -- we want to see every failure
  puts "#{name}: #{e.class}: #{e.message.to_s[0, 160]}"
end

puts "ruby #{RUBY_VERSION}"
check("require 'moyasar'") { require "moyasar"; "moyasar #{Gem.loaded_specs['moyasar']&.version}" }
Moyasar.api_key = key

check("Payment.list") do
  list = Moyasar::Payment.list
  items = list.respond_to?(:payments) ? list.payments : list
  "#{items.size} payments; source types: #{items.map { |p| p.source.class.name.split('::').last }.uniq.join(', ')}"
end

check("Payment.find(unknown id)") { Moyasar::Payment.find("00000000-0000-0000-0000-000000000000") }

check("Payment.create(missing source)") do
  Moyasar::Payment.create(amount: 100, currency: "SAR", description: "old gem check")
end
