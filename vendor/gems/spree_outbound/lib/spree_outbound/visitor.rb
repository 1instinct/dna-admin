require 'digest'
require 'date'

module SpreeOutbound
  # Counts people without storing who they are: the hash is salted and changes every day, and
  # the raw IP and user agent are never stored.
  module Visitor
    BOT = /bot\b|bot\/|crawl|spider|slurp|preview|facebookexternalhit|embedly|whatsapp|curl|wget|python-requests|headless/i.freeze
    SOURCE = /\A[a-z0-9_-]{1,32}\z/.freeze

    module_function

    def digest(ip:, user_agent:, salt:, date:)
      Digest::SHA256.hexdigest([salt, date.iso8601, ip.to_s, user_agent.to_s].join("\n"))
    end

    def bot?(user_agent)
      user_agent.to_s.strip.empty? || user_agent.to_s.match?(BOT)
    end

    # The campaign label from ?src=, or nil when it isn't a plain label.
    def source(value)
      value if value.is_a?(String) && value.match?(SOURCE)
    end
  end
end
