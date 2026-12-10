module Spree
  class OutboundClick < Spree::Base
    DEDUPE_WINDOW = 30.minutes

    belongs_to :outbound_link, class_name: 'Spree::OutboundLink', inverse_of: :clicks

    # Counts a click unless it's a bot or the same visitor clicked this link moments ago.
    def self.record(link:, ip:, user_agent:, source: nil, referrer: nil)
      return if SpreeOutbound::Visitor.bot?(user_agent)

      visitor_hash = SpreeOutbound::Visitor.digest(
        ip: ip, user_agent: user_agent, salt: Rails.application.secret_key_base, date: Date.current
      )
      return if link.clicks.where(visitor_hash: visitor_hash).where('created_at > ?', DEDUPE_WINDOW.ago).exists?

      link.clicks.create!(
        visitor_hash: visitor_hash,
        source: SpreeOutbound::Visitor.source(source),
        referrer_host: SpreeOutbound::Url.host(referrer)
      )
    end
  end
end
