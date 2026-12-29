namespace :relay do
  desc "Create an endpoint. Usage: bin/rails relay:endpoint NAME=laptop BASE_URL=https://relay.example.com"
  task endpoint: :environment do
    base_url = ENV.fetch("BASE_URL", "http://localhost:3000").chomp("/")
    endpoint, cli_token = Endpoint.provision!(name: ENV.fetch("NAME", "default"))

    puts "Endpoint:      #{endpoint.name} (id #{endpoint.id})"
    puts "Webhook URL:   #{base_url}#{endpoint.webhook_path}"
    puts "Shared secret: #{endpoint.shared_secret}"
    puts "CLI token:     #{cli_token}"
    puts "The CLI token is shown only now. Store it, e.g.: mdk login --relay #{base_url} --token <CLI token>"
  end
end
