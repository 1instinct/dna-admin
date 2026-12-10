require 'uri'

module SpreeOutbound
  # Which URLs buyers may be sent to. https with a real host and no embedded credentials, so a
  # link can't be javascript:, a relative path, or https://trusted.com@evil.com.
  module Url
    MAX_LENGTH = 2048

    module_function

    def valid?(value)
      return false unless value.is_a?(String) && value.length <= MAX_LENGTH && value !~ /[[:space:][:cntrl:]]/

      uri = URI.parse(value)
      uri.is_a?(URI::HTTPS) && uri.userinfo.nil? && uri.host.to_s.include?('.')
    rescue URI::InvalidURIError
      false
    end

    def host(value)
      URI.parse(value.to_s.strip).host&.downcase&.slice(0, 255)
    rescue URI::InvalidURIError
      nil
    end
  end
end
