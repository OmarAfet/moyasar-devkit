# A public webhook URL that one developer registers in their Moyasar sandbox account.
#
# Three secrets, three jobs:
# - token: the public part of the URL (/hooks/:token). It only routes requests.
# - shared_secret: what Moyasar sends back as secret_token in every webhook. It proves a request
#   came from Moyasar. Encrypted at rest because the relay must read it to compare and to forward.
# - CLI token: lets the CLI connect. Only its SHA-256 digest is stored; the token is shown once.
class Endpoint < ApplicationRecord
  CLI_TOKEN_PREFIX = "mdk_".freeze

  encrypts :shared_secret
  encrypts :moyasar_secret_key, :moyasar_publishable_key

  has_many :events, dependent: :destroy

  validates :name, presence: true, length: { maximum: 80 }
  validates :token, presence: true, uniqueness: true
  validates :cli_token_digest, presence: true, uniqueness: true
  validates :shared_secret, presence: true
  # Sandbox only: a live key would let the dashboard touch real payments.
  validates :moyasar_secret_key, format: { with: /\Ask_test_[A-Za-z0-9]+\z/, message: "must be a sandbox key (sk_test_...)" }, allow_blank: true
  validates :moyasar_publishable_key, format: { with: /\Apk_test_[A-Za-z0-9]+\z/, message: "must be a sandbox key (pk_test_...)" }, allow_blank: true

  # Creates an endpoint and returns [endpoint, cli_token]. The plain CLI token exists only here.
  def self.provision!(name:)
    cli_token = CLI_TOKEN_PREFIX + SecureRandom.base58(32)
    endpoint = create!(
      name: name,
      token: SecureRandom.base58(24),
      shared_secret: SecureRandom.base58(32),
      cli_token_digest: digest(cli_token)
    )
    [ endpoint, cli_token ]
  end

  # The token has 32 random base58 characters (about 187 bits), so a fast hash is enough.
  def self.digest(cli_token)
    OpenSSL::Digest::SHA256.hexdigest(cli_token)
  end

  def self.find_by_cli_token(cli_token)
    return if cli_token.blank?

    find_by(cli_token_digest: digest(cli_token))
  end

  # Constant-time comparison, so response timing does not leak the secret.
  def secret_matches?(candidate)
    ActiveSupport::SecurityUtils.secure_compare(candidate.to_s, shared_secret)
  end

  def webhook_path
    "/hooks/#{token}"
  end

  def moyasar_client
    Moyasar::Client.new(secret_key: moyasar_secret_key, publishable_key: moyasar_publishable_key)
  end

  def moyasar_keys?
    moyasar_secret_key.present? && moyasar_publishable_key.present?
  end
end
